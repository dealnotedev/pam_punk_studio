import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/sctp.dart';
import 'package:pam_punk_webrtc/src/ice/transport.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:test/test.dart';

final _binary = Platform.environment['PION_INTEROP'];
const _limit = Duration(seconds: 8);

Uint8List _bytes(int n, int salt) =>
    Uint8List.fromList(List.generate(n, (i) => i * 193 + salt));

/// Impair first transmissions of DATA packets in both directions. Each test
/// starts with a multi-packet flight, so swapping the first two datagrams
/// needs no clock or timer. Control packets and retransmissions pass through.
final class _Impairments {
  final _seen = <int>{};
  final _lost = <int>{};
  Uint8List? _held;
  int lost = 0, reversed = 0, copied = 0;

  void forward(Uint8List packet, void Function(Uint8List) deliver) {
    if (packet[12] != Chunk.data && packet[12] != Chunk.iData) {
      deliver(packet);
      return;
    }
    final tsn = ByteData.sublistView(packet).getUint32(16);
    if (!_seen.add(tsn)) {
      _lost.remove(tsn);
      deliver(packet);
      return;
    }
    switch (_seen.length) {
      case 1:
        _held = packet;
      case 2:
        deliver(packet);
        deliver(_held!);
        _held = null;
        reversed++;
      case 7 || 73 || 157:
        _lost.add(tsn);
        lost++;
      case 15 || 125:
        deliver(packet);
        deliver(packet);
        copied++;
      default:
        deliver(packet);
    }
  }

  void verify() {
    expect(lost, 3);
    expect(_lost, isEmpty, reason: 'All three lost TSNs must be retransmitted');
    expect(reversed, 1);
    expect(copied, 2);
  }
}

/// Only the test process uses bare UDP. The WebRTC peer supplies DTLS.
final class _Pion {
  _Pion(this.process, this.socket)
    : input = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
      diagnostics = process.stderr.transform(utf8.decoder).join();
  final Process process;
  final UdpTransport socket;
  final StreamIterator<String> input;
  final Future<String> diagnostics;
  final ip = InternetAddress.loopbackIPv4;
  final errors = <Object>[];
  final types = <int>{};
  late SctpAssociation association;
  late int port;
  int? drop;
  int dropped = 0;
  bool Function(Uint8List)? dropWhen;
  _Impairments? outbound, inbound;
  void Function(int credit)? onSack;

  void _write(Uint8List packet) => socket.send(packet, ip, port);

  void _transmit(Uint8List packet) {
    types.add(packet[12]);
    if (drop == packet[12] || dropWhen?.call(packet) == true) {
      drop = null;
      dropped++;
      return;
    }
    if (packet[12] == Chunk.sack) {
      onSack?.call(ByteData.sublistView(packet).getUint32(20));
    }
    if (outbound != null) {
      outbound!.forward(packet, _write);
    } else {
      _write(packet);
    }
  }

  void _receive(Uint8List packet, InternetAddress address, int source) {
    if (address != ip || source != port) return;
    if (inbound != null) {
      inbound!.forward(packet, association.receive);
    } else {
      association.receive(packet);
    }
  }

  Future<Map<String, dynamic>> read(String type) async {
    if (!await input.moveNext().timeout(_limit)) {
      throw StateError(
        'Pion closed while waiting for $type. ${await diagnostics}',
      );
    }
    final data = jsonDecode(input.current) as Map<String, dynamic>;
    expect(data['type'], type);
    return data;
  }

  void send(Map<String, Object> command) =>
      process.stdin.writeln(jsonEncode(command));
  Future<void> command(
    String type, [
    Map<String, Object> fields = const {},
  ]) async {
    send({'type': type, ...fields});
    await read(type);
  }

  Future<void> negotiation({
    required bool interleaved,
    required bool zero,
  }) async {
    final report = await read('connected');
    final mode = association.metadata!;
    expect(report['interleaving'], interleaved);
    expect(mode.interleaving, interleaved);
    expect(report['partial'], interleaved ? 'i-forward-tsn' : 'forward-tsn');
    expect(
      mode.partialReliability,
      interleaved
          ? SctpPartialReliability.iForwardTsn
          : SctpPartialReliability.forwardTsn,
    );
    expect(report['zeroSend'], mode.zeroChecksumReceiving);
    expect(report['zeroReceive'], zero);
    expect(mode.zeroChecksumSending, zero);
    expect(mode.streamReset, isTrue);
  }

  static Future<_Pion> open({
    required bool client,
    bool interleaved = false,
    bool zero = false,
    bool snap = false,
    bool simultaneous = false,
    bool unordered = false,
    int mtu = 1152,
    int receiveBufferSize = 1024 * 1024,
    int? drop,
  }) async {
    final process = await Process.start(_binary!, [
      '-sctp',
      client ? 'server' : 'client',
      '-sctp-mtu',
      '$mtu',
      if (interleaved) '-interleaving',
      if (zero) '-zero-checksum',
      if (snap) '-snap',
      if (unordered) '-unordered',
    ]);
    final socket = await UdpTransport.bind(InternetAddress.loopbackIPv4);
    final peer = _Pion(process, socket);
    addTearDown(() async {
      process.kill();
      await socket.close();
      await peer.input.cancel();
      final log = await peer.diagnostics;
      if (log.isNotEmpty) printOnFailure(log);
    });
    final ready = await peer.read('ready');
    peer.port = ready['port'] as int;
    peer.drop = drop;
    final a = peer.association = SctpAssociation(
      config: SctpConfig(
        mtu: mtu,
        maxMessageSize: 1024 * 1024,
        maxReceiveBufferSize: receiveBufferSize,
        enableInterleaving: interleaved,
        enableZeroChecksum: zero,
        sender: const SctpSenderOptions(
          initialRto: Duration(milliseconds: 350),
          minRto: Duration(milliseconds: 250),
        ),
      ),
      transmit: peer._transmit,
      onError: peer.errors.add,
    );
    addTearDown(a.close);
    socket.listen(peer._receive, peer.errors.add);
    peer.send({
      'port': socket.port,
      if (snap) 'token': base64.encode(a.localInit),
    });
    a.start(
      passive: !client && !simultaneous,
      remoteInit: snap ? base64.decode(ready['token'] as String) : null,
    );
    await a.connected.timeout(_limit);
    await peer.negotiation(interleaved: interleaved, zero: zero);
    if (snap) expect(peer.types, isEmpty);
    return peer;
  }

  Future<Map<String, dynamic>> finish({bool fromPion = false}) async {
    if (fromPion) {
      send({'type': 'shutdown'});
      await association.done.timeout(_limit);
    } else {
      await association.shutdown(timeout: _limit);
    }
    final report = await read('closed');
    expect(await process.exitCode.timeout(_limit), 0);
    expect(errors, isEmpty);
    expect(report['shutdown'], true);
    expect(association.isClosed, isTrue);
    return report;
  }

  Future<void> echo(
    SctpStream stream,
    Uint8List bytes, {
    int ppid = 53,
    bool unordered = false,
  }) async {
    await stream.write(bytes, ppid: ppid).timeout(_limit);
    final reply = await stream.read().timeout(_limit);
    expect(reply?.ppid, ppid);
    expect(reply?.unordered, unordered);
    expect(reply?.bytes, bytes);
  }
}

void main() {
  group('Dart SCTP with upstream Pion', () {
    for (final interleaved in [false, true]) {
      final data = interleaved ? 'I-DATA' : 'DATA';
      for (final client in [true, false]) {
        final role = client ? 'client' : 'server';
        for (final zero in [false, true]) {
          test(
            '$role $data CRC mode zero=$zero across three streams',
            () async {
              final p = await _Pion.open(
                client: client,
                interleaved: interleaved,
                zero: zero,
                unordered: zero,
              );
              final a = p.association;
              final streams = [
                for (final id in [0, 37, 65534])
                  a.openStream(id)..setReliabilityParams(unordered: zero),
              ];
              await Future.wait([
                for (var i = 0; i < 3; i++)
                  p.echo(
                    streams[i],
                    _bytes(25009 + 127 * i, i),
                    ppid: [51, 53, 0xdeadbeef][i],
                    unordered: zero,
                  ),
              ]);
              expect(p.types, contains(interleaved ? 64 : 0));
              final elapsed = await a.heartbeat().timeout(_limit);
              expect(elapsed.isNegative, isFalse);
              await p.command('heartbeat');
              final report = await p.finish(fromPion: client);
              expect(report['messages'], 3);
              expect(report['bytes'], 3 * (25009 + 127));
              expect(report['heartbeats'], greaterThan(0));
              expect(report['heartbeatAcksSent'], greaterThan(0));
            },
          );
        }
      }
      test(
        'Reliable $data over two streams with bidirectional impairment',
        () async {
          final p = await _Pion.open(client: true, interleaved: interleaved);
          final outbound = p.outbound = _Impairments();
          final inbound = p.inbound = _Impairments();
          final a = p.association;
          const count = 8, size = 16 * 1024;
          Future<void> exercise(int id, int ppid) async {
            final stream = a.openStream(id);
            final random = Random(0x5c70 + id);
            final expected = List.generate(
              count,
              (_) => Uint8List.fromList(
                List.generate(size, (_) => random.nextInt(256)),
              ),
            );
            for (final bytes in expected) {
              await stream.write(bytes, ppid: ppid).timeout(_limit);
            }
            for (final bytes in expected) {
              final message = (await stream.read().timeout(_limit))!;
              expect(message.ppid, ppid);
              expect(message.unordered, isFalse);
              expect(message.bytes, bytes);
            }
          }

          await Future.wait([
            exercise(2, 53),
            exercise(31, 0xdeadbeef),
          ], eagerError: true);
          final report = await p.finish();
          outbound.verify();
          inbound.verify();
          expect(report['messages'], 2 * count);
          expect(report['bytes'], 2 * count * size);
          expect(
            a.stats.sender!.retransmissions,
            greaterThanOrEqualTo(outbound.lost),
          );
          expect(a.stats.sender!.abandonedMessages, 0);
          expect(a.stats.duplicateTsns, greaterThanOrEqualTo(inbound.copied));
          expect(a.stats.invalidPackets, 0);
          expect(a.stats.bufferedBytes, 0);
        },
      );

      test(
        'A slow Dart reader reopens a full $data window after a Pion probe',
        () async {
          const size = 4096;
          final p = await _Pion.open(
            client: true,
            interleaved: interleaved,
            receiveBufferSize: size,
          );
          final a = p.association;
          final full = Completer<void>(),
              probe = Completer<void>(),
              reopened = Completer<void>();
          p.onSack = (credit) {
            if (credit == 0 && !full.isCompleted) full.complete();
            if (credit == 0 &&
                a.stats.droppedChunks > 0 &&
                !probe.isCompleted) {
              probe.complete();
            }
            if (credit == size && probe.isCompleted && !reopened.isCompleted) {
              reopened.complete();
            }
          };
          Future<void> push(Uint8List bytes) => p.command('send', {
            'stream': 12,
            'ppid': 53,
            'data': base64.encode(bytes),
          });
          final first = _bytes(size, 7), second = _bytes(192, 18);
          await push(first);
          final stream = await a.acceptStream().timeout(_limit);
          await full.future.timeout(_limit);
          expect(a.stats.receiverWindow, 0);
          expect(a.stats.bufferedBytes, size);
          await push(second);
          await probe.future.timeout(_limit);
          expect(a.stats.bufferedBytes, size);
          expect((await stream.read().timeout(_limit))!.bytes, first);
          await reopened.future.timeout(_limit);
          expect((await stream.read().timeout(_limit))!.bytes, second);
          expect(a.stats.receiverWindow, size);
          expect(a.stats.bufferedBytes, 0);
          await p.finish();
        },
      );

      test(
        'Timed $data abandons a fragmented Dart message and delivers its successor',
        () async {
          final p = await _Pion.open(client: true, interleaved: interleaved);
          final a = p.association;
          final stream = a.openStream(13);
          final expired = Completer<void>();
          stream.onBufferedAmountLow = expired.complete;
          stream.setReliabilityParams(
            maxLifetime: const Duration(milliseconds: 12),
          );
          // A tail loss probe can repair the gap before expiry on loopback.
          // Keep the first fragment missing until the whole message expires.
          final type = interleaved ? Chunk.iData : Chunk.data;
          p.dropWhen = (packet) => packet[12] == type && packet[13] & 2 != 0;
          await stream.write(_bytes(2500, 3), ppid: 53);
          await expired.future.timeout(_limit);
          stream.onBufferedAmountLow = null;
          p.dropWhen = null;
          expect(p.dropped, greaterThanOrEqualTo(1));
          expect(a.stats.sender!.abandonedMessages, 1);
          stream.setReliabilityParams();
          await p.echo(stream, _bytes(104, 4));
          final report = await p.finish();
          expect(report['messages'], 1);
          expect(report['bytes'], 104);
          expect(
            report[interleaved ? 'iForwardTsn' : 'forwardTsn'],
            greaterThan(0),
          );
        },
      );

      test(
        'Timed $data sent by Pion skips a lost message before reliable data',
        () async {
          final p = await _Pion.open(client: true, interleaved: interleaved);
          await p.command('send', {
            'stream': 14,
            'ppid': 53,
            'data': base64.encode(_bytes(2500, 4)),
            'reliability': 'timed',
            'value': 0,
            'dropFirst': true,
          });
          // Waiting for the remaining fragments guarantees Pion assigned
          // the timed message before we change the stream back to reliable.
          final stream = await p.association.acceptStream().timeout(_limit);
          expect(stream.id, 14);
          final successor = _bytes(2400, 5);
          await p.command('send', {
            'stream': 14,
            'ppid': 53,
            'data': base64.encode(successor),
            'reliability': 'reliable',
          });
          expect((await stream.read().timeout(_limit))!.bytes, successor);
          expect(p.association.stats.bufferedBytes, 0);
          final report = await p.finish();
          expect(report['dropped'], 1);
          expect(
            report[interleaved ? 'iForwardTsnSent' : 'forwardTsnSent'],
            greaterThan(0),
          );
        },
      );
      test('SNAP $data uses no handshake packets', () async {
        final p = await _Pion.open(
          client: false,
          interleaved: interleaved,
          snap: true,
          zero: true,
        );
        await p.echo(p.association.openStream(23), _bytes(33753, 23));
        await p.finish();
      });
      test('Rexmit-limited $data advances past a lost Dart message', () async {
        final p = await _Pion.open(client: true, interleaved: interleaved);
        final stream = p.association.openStream(17);
        stream.setReliabilityParams(maxRetransmits: 0);
        p.drop = interleaved ? 64 : 0;
        await stream.write(_bytes(41, 0), ppid: 53);
        stream.setReliabilityParams();
        await p.echo(stream, _bytes(123, 1));
        expect(p.dropped, 1);
        final report = await p.finish();
        expect(report['messages'], 1);
        expect(
          report[interleaved ? 'iForwardTsn' : 'forwardTsn'],
          greaterThan(0),
        );
      });
      test('Lost Pion $data message is skipped by forward TSN', () async {
        final p = await _Pion.open(client: true, interleaved: interleaved);
        for (var i = 0; i < 2; i++) {
          await p.command('send', {
            'stream': 18,
            'ppid': 53,
            'data': base64.encode(_bytes(112, i)),
            'reliability': 'rexmit',
            'value': 0,
            'dropFirst': i == 0,
          });
        }
        final stream = await p.association.acceptStream().timeout(_limit);
        expect(stream.id, 18);
        expect((await stream.read().timeout(_limit))!.bytes, _bytes(112, 1));
        final report = await p.finish();
        expect(report['dropped'], 1);
        expect(
          report[interleaved ? 'iForwardTsnSent' : 'forwardTsnSent'],
          greaterThan(0),
        );
      });
      test('Reset and reopen $data stream at sequence zero', () async {
        final p = await _Pion.open(client: true, interleaved: interleaved);
        final a = p.association;
        final old = a.openStream(42);
        await p.echo(old, _bytes(1200, 1));
        await old.close().timeout(_limit);
        expect(await old.read().timeout(_limit), isNull);
        expect(old.state, SctpStreamState.closed);
        final next = a.openStream(42);
        expect(next, isNot(same(old)));
        await p.echo(next, _bytes(600, 2));
        await p.command('reset', {'stream': 42});
        expect(await next.read().timeout(_limit), isNull);
        await next.close().timeout(_limit);
        final report = await p.finish();
        expect(report['resets'], greaterThanOrEqualTo(1));
      });
    }
    test('Pion restart renegotiates extensions on the same ports', () async {
      final p = await _Pion.open(client: false, interleaved: true, zero: true);
      final stream = p.association.openStream(0);
      for (var i = 0; i < 3; i++) {
        await p.echo(stream, _bytes(3900, i));
        final enabled = i.isOdd;
        p.send({
          'type': 'restart',
          'interleaving': enabled,
          'zeroChecksum': enabled,
        });
        await p.negotiation(interleaved: enabled, zero: enabled);
        expect(p.association.stats.restarts, i + 1);
      }
      await p.echo(stream, _bytes(32768, 4));
      final report = await p.finish();
      expect(report['restarts'], 3);
      expect(report['messages'], 4);
    });
    test(
      'Simultaneous open and retransmission after a lost COOKIE ECHO',
      () async {
        final p = await _Pion.open(client: false, simultaneous: true, drop: 10);
        await p.echo(p.association.openStream(7), _bytes(1000, 78));
        await p.finish();
      },
    );
    for (final type in [1, 10]) {
      test('Active open recovers lost chunk $type', () async {
        final p = await _Pion.open(client: true, drop: type);
        expect(p.dropped, 1);
        expect(p.association.stats.controlRetransmissions, greaterThan(0));
        await p.echo(p.association.openStream(0), _bytes(16384, 5));
        await p.finish();
      });
    }
    test('Remote ABORT interrupts reads and preserves the cause', () async {
      final p = await _Pion.open(client: true);
      final reason = isA<SctpError>().having((e) => e.code, 'code', 12);
      final pending = expectLater(
        p.association.openStream(9).read(),
        throwsA(reason),
      );
      p.send({'type': 'abort', 'reason': 'interop abort'});
      await expectLater(p.association.done.timeout(_limit), throwsA(reason));
      await pending;
      final report = await p.read('closed');
      expect(report['aborted'], true);
      expect(report['shutdown'], false);
      expect(await p.process.exitCode.timeout(_limit), 0);
    });
  }, skip: _binary == null ? 'Set PION_INTEROP to the Pion binary' : false);
}
