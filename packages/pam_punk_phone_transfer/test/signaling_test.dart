import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_phone_transfer/src/failure.dart';
import 'package:pam_punk_phone_transfer/src/signaling.dart';
import 'package:test/test.dart';

final ticket = base64Url.encode(List.filled(32, 0)).replaceAll('=', '');
final created = {'type': 'created', 'ticket': ticket, 'expiresIn': 120};

Future<HttpServer> listen() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  return server;
}

Future<Signaling> fixture(
  void Function(WebSocket, Map) respond, {
  void Function(Map<String, int>)? onReceiverStats,
}) async {
  final server = await listen();
  server.listen((request) async {
    expect(request.uri.path, '/v1/transfers/connect');
    expect(request.headers['origin'], isNull);
    final socket = await WebSocketTransformer.upgrade(request);
    await for (final raw in socket) {
      respond(socket, jsonDecode(raw as String) as Map);
    }
  });
  final signal = Signaling(
    parseOrigin('http://127.0.0.1:${server.port}'),
    onReceiverStats: onReceiverStats,
  );
  addTearDown(signal.close);
  return signal;
}

Future<({Signaling signal, WebSocket socket})> statsPair(
  void Function(Map<String, int>) report, {
  bool enabled = true,
}) async {
  late WebSocket remote;
  final signal = await fixture((socket, frame) {
    if (frame['type'] == 'createStats') {
      expect(frame, {'type': 'createStats', 'version': 1});
      socket.add(jsonEncode(created));
      socket.add('{"type":"offer","sdp":"v=0"}');
    } else {
      expect(frame['type'], 'answer');
      remote = socket;
      socket.add(
        enabled ? '{"type":"paired","stats":true}' : '{"type":"paired"}',
      );
    }
  }, onReceiverStats: report);
  final invitation = await signal.create();
  expect(invitation.url, '${signal.origin}/receive/#$ticket.stats');
  await signal.offer();
  await signal.answer('v=0', channelReady: Completer<void>().future);
  return (signal: signal, socket: remote);
}

void main() {
  test('accepts only canonical HTTPS or explicit local test origins', () {
    expect(parseOrigin('https://dealnote.dev').host, 'dealnote.dev');
    expect(parseOrigin('http://127.0.0.1:18081').port, 18081);
    for (final origin in [
      '',
      'http://127.0.0.1',
      'http://localhost:8080',
      'http://dealnote.dev',
      'https://user:secret@dealnote.dev',
      'https://dealnote.dev/',
      'https://dealnote.dev/path',
      'https://dealnote.dev?query',
      'https://dealnote.dev#ticket',
      'https://example.org:65536',
    ]) {
      expect(() => parseOrigin(origin), throwsFormatException);
    }
  });

  test('does not follow a redirect on the upgrade request', () async {
    final server = await listen();
    var attempts = 0;
    server.listen((request) async {
      attempts++;
      await request.response.redirect(Uri.parse('/other'));
    });
    final signal = Signaling(parseOrigin('http://127.0.0.1:${server.port}'));
    addTearDown(signal.close);
    await expectLater(signal.create(), throwsA(isA<WebSocketException>()));
    expect(attempts, 1);
  });

  test(
    'uses one socket through paired, with ICE data from the offer',
    () async {
      final frames = <Map>[];
      final signal = await fixture((socket, frame) {
        frames.add(frame);
        if (frame['type'] == 'create') {
          socket.add(jsonEncode(created));
          socket.add(
            jsonEncode({
              'type': 'offer',
              'sdp': 'v=0',
              'iceServers': [
                {
                  'urls': ['stun:stun.example.org:3478'],
                },
                {
                  'urls': ['turn:relay.example.org:3478?transport=udp'],
                  'username': 'temporary',
                  'credential': 'test-only',
                },
              ],
            }),
          );
        } else {
          socket.add('{"type":"paired"}');
        }
      });
      final invitation = await signal.create();
      expect(invitation.url, '${signal.origin}/receive/#$ticket');
      expect(invitation.lifetime, const Duration(minutes: 2));
      final offer = await signal.offer();
      expect(offer.sdp, 'v=0');
      expect(offer.servers, hasLength(2));
      expect(offer.servers.last.credential, 'test-only');
      await signal.answer('v=0', channelReady: Completer<void>().future);
      await signal.close();
      expect(frames, [
        {'type': 'create', 'version': 1},
        {'type': 'answer', 'sdp': 'v=0'},
      ]);
    },
  );

  test('diagnostic pairing reads counters and closes a pending read', () async {
    final got = Completer<Map<String, int>>();
    final pair = await statsPair(got.complete);
    pair.socket.add('{"type":"stats","sample":{"ms":0,"dataIn":2147483647}}');
    expect(await got.future, {'ms': 0, 'dataIn': 2147483647});
    await pair.signal.close(cancel: true).timeout(const Duration(seconds: 1));
    await pair.socket.done.timeout(const Duration(seconds: 1));
  });

  test('receiver reports require an explicit pairing acknowledgment', () async {
    final reports = <Map<String, int>>[];
    final pair = await statsPair(reports.add, enabled: false);
    await pair.socket.done.timeout(const Duration(seconds: 1));
    expect(reports, isEmpty);
  });

  test('malformed or sensitive receiver samples are never forwarded', () async {
    for (final sample in [
      {},
      {'unknown': 0},
      {'ms': 1, 'pairIn': 'private'},
      {'ms': null},
      {'ms': 0.0},
      {'ms': false},
      {'ms': -1},
      {'ms': 2147483648},
      {
        'ms': {'nested': 1},
      },
    ]) {
      final reports = <Map<String, int>>[];
      final pair = await statsPair(reports.add);
      pair.socket.add(jsonEncode({'type': 'stats', 'sample': sample}));
      await pair.socket.done.timeout(const Duration(seconds: 1));
      expect(reports, isEmpty);
    }
  });

  test('stops at 48 reports even if more are queued', () async {
    final reports = <Map<String, int>>[];
    final pair = await statsPair(reports.add);
    for (var i = 0; i < 49; i++) {
      pair.socket.add('{"type":"stats","sample":{"ms":$i}}');
    }
    await pair.socket.done.timeout(const Duration(seconds: 1));
    expect(reports, hasLength(48));
    expect(reports.last, {'ms': 47});
  });

  test('losing a paired diagnostic socket allows ordinary cleanup', () async {
    final reports = <Map<String, int>>[];
    final pair = await statsPair(reports.add);
    await pair.socket.close();
    await pair.signal.close(cancel: true);
    expect(reports, isEmpty);
  });

  test(
    'rejects malformed tickets, deadlines, oversized and out-of-order frames',
    () async {
      for (final frame in [
        {...created, 'ticket': '${ticket.substring(0, 42)}B'},
        {...created, 'ticket': 'short'},
        {...created, 'expiresIn': 0},
        {...created, 'expiresIn': 121},
        {...created, 'expiresIn': 120.0},
        {...created, 'padding': 'x' * 32768},
        {'type': 'paired'},
      ]) {
        final signal = await fixture(
          (socket, _) => socket.add(jsonEncode(frame)),
        );
        await expectLater(signal.create(), throwsA(isA<TransferException>()));
        await signal.close();
      }
    },
  );

  test(
    'remote cancellation, expiry and invalid TURN data give safe errors',
    () async {
      for (final frame in [
        {'type': 'cancel'},
        {'type': 'error', 'code': 'expired'},
        {'type': 'error', 'code': 'secret'},
        {
          'type': 'offer',
          'sdp': 'v=0',
          'iceServers': [
            {
              'urls': ['secret'],
            },
          ],
        },
      ]) {
        final signal = await fixture((socket, _) {
          socket.add(jsonEncode(created));
          socket.add(jsonEncode(frame));
        });
        await signal.create();
        await expectLater(
          signal.offer(),
          throwsA(
            isA<TransferException>().having(
              (e) => e.message,
              'message',
              isNot(contains('secret')),
            ),
          ),
        );
        await signal.close();
      }
    },
  );

  test('only a connected channel survives loss of the paired frame', () async {
    for (final ready in [true, false]) {
      final signal = await fixture((socket, frame) {
        if (frame['type'] == 'create') {
          socket.add(jsonEncode(created));
          socket.add('{"type":"offer","sdp":"v=0"}');
        } else {
          unawaited(socket.close());
        }
      });
      await signal.create();
      await signal.offer();
      final channel = Completer<void>();
      if (ready) channel.complete();
      final answer = signal.answer('v=0', channelReady: channel.future);
      if (ready) {
        await answer;
      } else {
        await expectLater(answer, throwsA(isA<TransferException>()));
      }
      await signal.close();
    }
  });

  test(
    'explicit cancellation still ends a race with an open channel',
    () async {
      final signal = await fixture((socket, frame) {
        if (frame['type'] == 'create') {
          socket.add(jsonEncode(created));
          socket.add('{"type":"offer","sdp":"v=0"}');
        } else {
          socket.add('{"type":"cancel"}');
        }
      });
      await signal.create();
      await signal.offer();
      await expectLater(
        signal.answer('v=0', channelReady: Future<void>.value()),
        throwsA(isA<TransferException>()),
      );
    },
  );

  test('cancelling a waiting invitation sends cancel once', () async {
    final cancelled = Completer<void>();
    final signal = await fixture((socket, frame) {
      if (frame['type'] == 'create') {
        socket.add(jsonEncode(created));
      } else {
        expect(frame, {'type': 'cancel'});
        cancelled.complete();
      }
    });
    await signal.create();
    await signal.close(cancel: true);
    await signal.close(cancel: true);
    await cancelled.future.timeout(const Duration(seconds: 3));
  });
}
