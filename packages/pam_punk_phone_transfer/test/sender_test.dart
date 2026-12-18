import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart';
import 'package:pam_punk_phone_transfer/src/sender.dart' show routeFailure;
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

Matcher _fails(TransferFailure failure) => throwsA(
  isA<TransferException>()
      .having((e) => e.failure, 'failure', failure)
      .having((e) => e.message, 'message', isNot(contains('private'))),
);

void main() {
  late File file;
  late HttpServer server;
  late Completer<String> stop;
  late List<String> events;

  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('phone-sender-');
    addTearDown(() => temp.delete(recursive: true));
    file = await File('${temp.path}/private-source.mp4').writeAsBytes([42]);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    stop = Completer<String>();
    events = [];
  });

  Future<void> send({
    void Function()? onInvitation,
    bool relayOnly = false,
    bool directOnly = false,
    void Function(Map<String, Object> snapshot)? onDiagnostics,
  }) async {
    await sendClip(
      path: file.path,
      origin: parseOrigin('http://127.0.0.1:${server.port}'),
      stop: stop.future,
      relayOnly: relayOnly,
      directOnly: directOnly,
      onDiagnostics: onDiagnostics,
      beforeInvitation: () async => events.add('prepared'),
      onInvitation: (url, lifetime) {
        events.add('invitation');
        onInvitation?.call();
      },
      onConnecting: () => events.add('connecting'),
      onSending: (_) => events.add('sending'),
      onProgress: (_, _) => events.add('progress'),
      onVerifying: () => events.add('verifying'),
    );
  }

  Future<void> accept({
    Map<String, Object>? response,
    int lifetime = 120,
  }) async {
    final request = await server.first;
    final socket = await WebSocketTransformer.upgrade(request);
    await for (final raw in socket) {
      final frame = jsonDecode(raw as String);
      if (frame['type'] == 'create') {
        socket.add(
          jsonEncode({
            'type': 'created',
            'ticket': 'A' * 43,
            'expiresIn': lifetime,
          }),
        );
        if (response != null) socket.add(jsonEncode(response));
      } else {
        expect(frame, {'type': 'cancel'});
        events.add('cancel');
      }
    }
  }

  test('invalid file and early cancellation never start signaling', () async {
    server.listen((_) => fail('Unexpected signaling connection'));
    await file.delete();
    await expectLater(send(), _fails(TransferFailure.fileMissing));
    final oversized = await file.open(mode: FileMode.write);
    await oversized.truncate(48 * 1024 * 1024 + 1);
    await oversized.close();
    await expectLater(send(), _fails(TransferFailure.tooLarge));
    await file.writeAsBytes([42]);
    stop.complete('private reason');
    await expectLater(send(), _fails(TransferFailure.cancelled));
    expect(events, isEmpty);
  });

  test('cancel invalidates a live invitation and releases the file', () async {
    final served = accept();
    await expectLater(
      send(onInvitation: () => stop.complete('private reason')),
      _fails(TransferFailure.cancelled),
    );
    await served;
    expect(events, ['prepared', 'invitation', 'cancel']);
    expect(await file.readAsBytes(), [42]);
  });

  test('an unanswered invitation expires and sends cancel', () async {
    final served = accept(lifetime: 1);
    await expectLater(send(), _fails(TransferFailure.expired));
    await served;
    expect(events, ['prepared', 'invitation', 'cancel']);
  });

  test('a malformed offer produces a safe handshake error', () async {
    final served = accept(response: {'type': 'offer', 'sdp': 'v=0 private'});
    final snapshots = <Map<String, Object>>[];
    await expectLater(
      send(onDiagnostics: snapshots.add),
      _fails(TransferFailure.handshake),
    );
    await served;
    expect(events, ['prepared', 'invitation', 'connecting', 'cancel']);
    expect(snapshots.map((s) => s['event']), ['gathering', 'handshake']);
    expect(snapshots.last['pairs'], 0);
    expect(snapshots.last.containsKey('channel'), isFalse);
    final trace = jsonEncode(snapshots);
    expect(trace, isNot(contains('private')));
    expect(trace, isNot(contains('127.0.0.1')));
    expect(trace, isNot(contains('A' * 43)));
  });

  test('conflicting route requirements never start signaling', () async {
    server.listen((_) => fail('Unexpected signaling connection'));
    await expectLater(
      send(relayOnly: true, directOnly: true),
      throwsArgumentError,
    );
    expect(events, isEmpty);
  });

  test('relay-only mode rejects STUN without TURN before answering', () async {
    final served = accept(
      response: {
        'type': 'offer',
        'sdp': 'v=0 private',
        'iceServers': [
          {
            'urls': ['stun:private.example.org:3478'],
          },
        ],
      },
    );
    await expectLater(
      send(relayOnly: true),
      _fails(TransferFailure.relayFailed),
    );
    await served;
    expect(events, ['prepared', 'invitation', 'connecting', 'cancel']);
  });

  test('distinguishes direct ICE timeout and failed TURN allocation', () {
    final turn = IceServer(
      urls: ['turn:relay.example.org:3478'],
      username: 'test',
      credential: 'test',
    );
    const host = 'a=candidate:1 1 udp 100 192.0.2.1 4444 typ host\r\n';
    const relay = 'a=candidate:2 1 udp 50 192.0.2.2 5555 typ relay\r\n';
    expect(routeFailure([], host), TransferFailure.directBlocked);
    expect(routeFailure([turn], host), TransferFailure.relayFailed);
    expect(routeFailure([turn], host + relay), TransferFailure.handshake);
  });
}
