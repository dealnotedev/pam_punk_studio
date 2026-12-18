import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/sctp.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:test/test.dart';

const _short = Duration(milliseconds: 20);
const _limit = Duration(seconds: 3);

/// Advance one packet at a time. Wait for the actual T1/T2 callback when
/// dropping a flight, so these tests need no sleeps or polling.
final class _Peer {
  _Peer({
    bool quick = false,
    bool zero = false,
    bool interleaved = true,
    SctpAckMode ackMode = SctpAckMode.immediate,
    int retries = 8,
    int buffer = 65536,
  }) {
    final rto = quick ? _short : const Duration(seconds: 5);
    a = SctpAssociation(
      config: SctpConfig(
        ackMode: ackMode,
        enableInterleaving: interleaved,
        enableZeroChecksum: zero,
        maxControlRetransmissions: retries,
        sender: SctpSenderOptions(
          initialRto: rto,
          minRto: rto,
          maxBufferedBytes: buffer,
          rack: false,
        ),
      ),
      transmit: (packet) {
        if (transportClosed) throw StateError('Transport closed');
        out.add(packet);
        _sent?.complete();
        _sent = null;
      },
      onConnected: () => opens++,
      onClosed: () => closes++,
      onError: errors.add,
      onPeerError: reports.add,
    );
    addTearDown(a.close);
    final init = ByteData.sublistView(a.localInit);
    tag = init.getUint32(4);
    firstTsn = init.getUint32(16);
  }

  late final SctpAssociation a;
  late final int tag, firstTsn;
  final out = Queue<Uint8List>();
  final errors = <Object>[];
  final reports = <SctpError>[];
  int opens = 0, closes = 0;
  bool transportClosed = false;
  Completer<void>? _sent;

  Uint8List take(int type) {
    expect(out, isNotEmpty, reason: 'Expected SCTP chunk $type');
    final packet = out.removeFirst();
    expect(packet[12], type);
    return packet;
  }

  Future<Uint8List> retry(int type) async {
    if (out.isEmpty) await (_sent = Completer<void>()).future.timeout(_limit);
    return take(type);
  }

  void inject(Chunk c) => a.receive(c.packet(tag));

  Future<void> connect(_Peer server, {int? lost}) async {
    server.a.start(passive: true);
    a.start();
    for (final (request, response) in const [
      (Chunk.init, Chunk.initAck),
      (Chunk.cookieEcho, Chunk.cookieAck),
    ]) {
      var packet = take(request);
      if (lost == response) {
        server.a.receive(packet);
        server.take(response);
      }
      if (lost == request || lost == response) {
        final resent = await retry(request);
        expect(resent, packet);
        packet = resent;
      }
      server.a.receive(packet);
      a.receive(server.take(response));
    }
    await Future.wait([a.connected, server.a.connected]).timeout(_limit);
    for (final peer in [this, server]) {
      expect(peer.opens, 1);
      expect(peer.a.state, SctpState.established);
      expect(peer.errors, isEmpty);
      expect(peer.out, isEmpty);
    }
  }
}

Chunk _chunk(int type, List<int> bytes) =>
    Chunk(type, bytes.length)..bytes.setAll(0, bytes);

Chunk _cause(int type, int code, List<int> bytes) =>
    _chunk(type, SctpParameter(code, Uint8List.fromList(bytes)).encode());

void main() {
  group('SCTP T1', () {
    for (final (type, flight) in const [
      (Chunk.init, 'INIT'),
      (Chunk.initAck, 'INIT ACK'),
      (Chunk.cookieEcho, 'COOKIE ECHO'),
      (Chunk.cookieAck, 'COOKIE ACK'),
    ]) {
      test('recovers a lost $flight without opening twice', () async {
        final client = _Peer(quick: true), server = _Peer();
        await client.connect(server, lost: type);
        expect(client.a.stats.controlRetransmissions, 1);
        expect(server.a.stats.controlRetransmissions, 0);
      });
    }

    for (final cookie in [false, true]) {
      test('bounds retries for ${cookie ? "COOKIE ECHO" : "INIT"}', () async {
        final client = _Peer(quick: true, retries: 1), server = _Peer();
        server.a.start(passive: true);
        client.a.start();
        if (cookie) {
          server.a.receive(client.take(Chunk.init));
          client.a.receive(server.take(Chunk.initAck));
        }
        final type = cookie ? Chunk.cookieEcho : Chunk.init;
        final original = client.take(type);
        await expectLater(client.a.connected, throwsA(isA<TimeoutException>()));
        expect(client.take(type), original);
        expect(client.a.stats.controlRetransmissions, 1);
        expect(client.out, isEmpty);
        expect(client.errors.single, isA<TimeoutException>());
        await expectLater(client.a.done, throwsA(same(client.errors.single)));
        expect(client.closes, 1);
        expect(client.opens, 0);
      });
    }

    test('stale cookie error restarts INIT after a malformed ACK', () async {
      final client = _Peer(), server = _Peer();
      server.a.start(passive: true);
      client.a.start();
      final original = client.take(Chunk.init);
      server.a.receive(original);
      client.a.receive(server.take(Chunk.initAck));
      client.take(Chunk.cookieEcho);
      client.inject(Chunk(Chunk.cookieAck, 1));
      expect(client.a.state, SctpState.cookieEchoed);
      client.inject(_cause(Chunk.error, 3, [0, 0, 1, 2]));
      expect(client.a.state, SctpState.cookieWait);
      expect(client.reports.single.code, 3);
      expect(client.reports.single.data, [0, 0, 1, 2]);
      final retry = client.take(Chunk.init);
      expect(retry, original);
      server.a.receive(retry);
      client.a.receive(server.take(Chunk.initAck));
      server.a.receive(client.take(Chunk.cookieEcho));
      client.a.receive(server.take(Chunk.cookieAck));
      await client.a.connected;
      expect(client.opens, 1);
    });
  });

  group('SCTP shutdown', () {
    for (final (lost, name) in const [
      (Chunk.shutdown, 'SHUTDOWN'),
      (Chunk.shutdownAck, 'SHUTDOWN ACK'),
      (Chunk.shutdownComplete, 'SHUTDOWN COMPLETE'),
    ]) {
      test('T2 recovers a lost $name', () async {
        final x = _Peer(quick: lost == Chunk.shutdown, zero: true);
        final y = _Peer(quick: lost != Chunk.shutdown, zero: true);
        await x.connect(y);
        final done = x.a.shutdown();
        var request = x.take(Chunk.shutdown);
        if (lost == Chunk.shutdown) {
          final retransmission = await x.retry(Chunk.shutdown);
          expect(retransmission, request);
          request = retransmission;
        }
        y.a.receive(request);
        var ack = y.take(Chunk.shutdownAck);
        if (lost == Chunk.shutdownAck) {
          final retransmission = await y.retry(Chunk.shutdownAck);
          expect(retransmission, ack);
          ack = retransmission;
        }
        x.a.receive(ack);
        var complete = x.take(Chunk.shutdownComplete);
        await done;
        if (lost == Chunk.shutdownComplete) {
          // The original sender has closed. Only a matching ACK can
          // elicit a reflected COMPLETE with the peer's verification tag.
          x.a.receive(Chunk(Chunk.shutdownAck).packet(x.tag ^ 1));
          expect(x.out, isEmpty);
          x.a.receive(await y.retry(Chunk.shutdownAck));
          complete = x.take(Chunk.shutdownComplete);
          expect(complete[13] & 1, 1);
          expect(ByteData.sublistView(complete).getUint32(4), x.tag);
          expect(Chunk.parse(complete, y.tag, peerTag: x.tag), hasLength(1));
        }
        y.a.receive(complete);
        await y.a.done.timeout(_limit);
        if (lost == Chunk.shutdownComplete) {
          x.transportClosed = true;
          expect(() => x.a.receive(ack), returnsNormally);
        }
        expect(
          x.a.stats.controlRetransmissions + y.a.stats.controlRetransmissions,
          1,
        );
        for (final peer in [x, y]) {
          expect(peer.closes, 1);
          expect(peer.errors, isEmpty);
          expect(peer.out, isEmpty);
        }
      });
    }

    test('crossed shutdowns each send one ACK and COMPLETE', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      final done = Future.wait([x.a.shutdown(), y.a.shutdown()]);
      x.a.receive(y.take(Chunk.shutdown));
      y.a.receive(x.take(Chunk.shutdown));
      expect(x.a.state, SctpState.shutdownAckSent);
      expect(y.a.state, SctpState.shutdownAckSent);
      x.a.receive(y.take(Chunk.shutdownAck));
      y.a.receive(x.take(Chunk.shutdownAck));
      x.a.receive(y.take(Chunk.shutdownComplete));
      y.a.receive(x.take(Chunk.shutdownComplete));
      await done.timeout(_limit);
      for (final peer in [x, y]) {
        expect(peer.closes, 1);
        expect(peer.out, isEmpty);
        expect(peer.errors, isEmpty);
      }
    });

    test(
      'a crossed SHUTDOWN ignores a bogus cumulative TSN but still ACKs',
      () async {
        // Match Pion TestAssociationShutdownSentRespondsToInvalidCumulativeTSNAck.
        final x = _Peer(), y = _Peer();
        await x.connect(y);
        final done = x.a.shutdown();
        x.take(Chunk.shutdown);
        final future = Chunk(Chunk.shutdown, 4)
          ..fields.setUint32(0, x.firstTsn);
        x.inject(future);
        expect(x.a.state, SctpState.shutdownAckSent);
        final ack = x.take(Chunk.shutdownAck);
        x.inject(future);
        expect(x.take(Chunk.shutdownAck), ack);
        x.inject(Chunk(Chunk.shutdownComplete));
        await done.timeout(_limit);
        expect(x.errors, isEmpty);
      },
    );

    test('drains admitted writes and rejects blocked and new writes', () async {
      final x = _Peer(buffer: 1), y = _Peer();
      await x.connect(y);
      final stream = x.a.openStream(12);
      final data = Uint8List.fromList([8, 0, 255]);
      final admitted = stream.write(data, ppid: 53);
      final blocked = expectLater(stream.write(data), throwsStateError);
      final done = x.a.shutdown();
      expect(x.a.shutdown(), same(done));
      x.inject(Chunk(Chunk.shutdown, 4)..fields.setUint32(0, x.firstTsn + 1));
      expect(x.a.state, SctpState.shutdownPending);
      await blocked;
      await expectLater(stream.write(data), throwsStateError);
      await expectLater(x.a.send((bytes: data, ppid: 53)), throwsStateError);
      expect(() => x.a.openStream(9), throwsStateError);
      y.a.receive(x.take(Chunk.iData));
      expect(x.out, isEmpty);
      expect(x.a.bufferedAmount, data.length);
      final message = await (await y.a.acceptStream()).read();
      expect(message!.bytes, data);
      x.a.receive(y.take(Chunk.sack));
      await admitted;
      expect(x.a.bufferedAmount, 0);
      expect(x.a.state, SctpState.shutdownSent);
      y.a.receive(x.take(Chunk.shutdown));
      x.a.receive(y.take(Chunk.shutdownAck));
      y.a.receive(x.take(Chunk.shutdownComplete));
      await Future.wait([done, y.a.done]).timeout(_limit);
      expect(x.a.stats.sender!.outstandingBytes, 0);
    });

    test('SHUTDOWN cumulatively acknowledges data after a lost SACK', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      await y.a.openStream(1).write(Uint8List(5));
      x.a.receive(y.take(Chunk.iData));
      x.take(Chunk.sack);
      expect(y.a.bufferedAmount, 5);
      final done = x.a.shutdown();
      final request = x.take(Chunk.shutdown);
      expect(ByteData.sublistView(request).getUint32(16), y.firstTsn);
      y.a.receive(request);
      expect(y.a.bufferedAmount, 0);
      expect(y.a.state, SctpState.shutdownAckSent);
      x.a.receive(y.take(Chunk.shutdownAck));
      y.a.receive(x.take(Chunk.shutdownComplete));
      await Future.wait([done, y.a.done]).timeout(_limit);
    });

    test(
      'SHUTDOWN receiver drains in-flight DATA before sending ACK',
      () async {
        final x = _Peer(ackMode: SctpAckMode.normal), y = _Peer();
        await x.connect(y);
        final stream = y.a.openStream(3);
        final data = Uint8List.fromList([1, 2, 3]);
        await stream.write(data, ppid: 53);
        final flight = y.take(Chunk.iData);
        final done = x.a.shutdown();
        y.a.receive(x.take(Chunk.shutdown));
        expect(y.a.state, SctpState.shutdownReceived);
        expect(y.out, isEmpty);
        await expectLater(stream.write(data), throwsStateError);
        x.a.receive(flight);
        // Pion immediately sends both a SACK and an updated SHUTDOWN.
        final sack = x.take(Chunk.sack);
        final request = x.take(Chunk.shutdown);
        for (final packet in [sack, request]) {
          expect(ByteData.sublistView(packet).getUint32(16), y.firstTsn);
        }
        expect((await (await x.a.acceptStream()).read())!.bytes, data);
        y.a.receive(sack);
        expect(y.a.bufferedAmount, 0);
        expect(y.a.state, SctpState.shutdownAckSent);
        x.a.receive(y.take(Chunk.shutdownAck));
        y.a.receive(x.take(Chunk.shutdownComplete));
        await Future.wait([done, y.a.done]).timeout(_limit);
      },
    );

    test('a silent peer cannot leave shutdown pending forever', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      await x.a.openStream(1).write(Uint8List(2));
      final done = x.a.shutdown(timeout: _short);
      await expectLater(done, throwsA(isA<TimeoutException>()));
      expect(x.a.isClosed, isTrue);
      expect(x.a.bufferedAmount, 0);
      expect(x.errors.single, isA<TimeoutException>());
      expect(x.closes, 1);
    });
  });

  group('SCTP heartbeat and error processing', () {
    test('echoes opaque Heartbeat Info and matches probes by token', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      final info = _cause(Chunk.heartbeat, 1, [1, 0, 255, 7, 9]);
      y.inject(info);
      final ack = Chunk.parse(y.take(Chunk.heartbeatAck), x.tag).single;
      expect(ack.bytes, info.bytes);

      final first = x.a.heartbeat(), second = x.a.heartbeat();
      y.a.receive(x.take(Chunk.heartbeat));
      y.a.receive(x.take(Chunk.heartbeat));
      final ack1 = y.take(Chunk.heartbeatAck),
          ack2 = y.take(Chunk.heartbeatAck);
      expect(ack1, isNot(equals(ack2)));
      x.a.receive(ack2);
      expect(await second.timeout(_limit), greaterThanOrEqualTo(Duration.zero));
      expect(x.a.stats.sender!.srtt, greaterThan(Duration.zero));
      x.a.receive(ack2);
      x.a.receive(ack1);
      expect(await first.timeout(_limit), greaterThanOrEqualTo(Duration.zero));
      expect(x.errors, isEmpty);
    });

    test('a forged or expired ACK cannot update the RTT', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      await expectLater(
        x.a.heartbeat(timeout: Duration.zero),
        throwsArgumentError,
      );
      final pending = x.a.heartbeat(timeout: _short);
      y.a.receive(x.take(Chunk.heartbeat));
      final lateAck = y.take(Chunk.heartbeatAck);
      final fake = Chunk.parse(Uint8List.fromList(lateAck), x.tag).single;
      fake.bytes[4] ^= 1;
      x.inject(fake);
      await expectLater(pending, throwsA(isA<TimeoutException>()));
      x.a.receive(lateAck);
      expect(x.a.stats.sender!.srtt, Duration.zero);
      expect(x.a.isEstablished, isTrue);
      expect(x.errors, isEmpty);
    });

    test(
      'user ABORT propagates its cause to every pending operation',
      () async {
        final x = _Peer(), y = _Peer(buffer: 1);
        await x.connect(y);
        const reason = 'abort transfer #42';
        final abort = throwsA(
          isA<SctpError>()
              .having((e) => e.code, 'code', 12)
              .having((e) => e.data, 'cause', utf8.encode(reason)),
        );
        final stream = y.a.openStream(22);
        final pending = [
          expectLater(y.a.done, abort),
          expectLater(y.a.heartbeat(), abort),
          expectLater(y.a.acceptStream(), abort),
          expectLater(stream.read(), abort),
          expectLater(stream.write(Uint8List(4)), abort),
        ];
        y.take(Chunk.heartbeat);
        y.take(Chunk.iData);
        x.a.abort(reason);
        y.a.receive(x.take(Chunk.abort));
        await Future.wait(pending).timeout(_limit);
        await x.a.done;
        expect(y.a.bufferedAmount, 0);
        expect(y.errors.single.toString(), contains(reason));
        expect(y.out, isEmpty);
        for (final peer in [x, y]) {
          peer.inject(Chunk(Chunk.shutdownAck));
          expect(peer.out, isEmpty);
          expect(peer.closes, 1);
        }
      },
    );

    test('nonfatal ERROR delivers every aligned cause in wire order', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      final body = SctpParameter.pack([
        SctpParameter(0xffff, Uint8List.fromList([1, 2, 3])),
        SctpParameter(1, Uint8List.fromList([0, 4, 0, 0])),
      ]);
      x.inject(_chunk(Chunk.error, body));
      expect(x.reports.map((e) => e.code), [0xffff, 1]);
      expect(x.reports.first.data, [1, 2, 3]);
      expect(x.reports.last.data, [0, 4, 0, 0]);
      expect(x.errors, isEmpty);
      expect(x.a.isEstablished, isTrue);
    });
  });

  group('SCTP control validation', () {
    for (final interleaved in [false, true]) {
      final type = interleaved ? Chunk.iData : Chunk.data;
      final name = interleaved ? 'I-DATA' : 'DATA';
      test('empty $name returns No User Data with the offending TSN', () async {
        // Verify the cause on the wire independently of parameter decoding.
        final x = _Peer(interleaved: interleaved),
            y = _Peer(interleaved: interleaved);
        await x.connect(y);
        final empty = Chunk(type, interleaved ? 16 : 12, 3)
          ..fields.setUint32(0, 0x01020304);
        x.inject(empty);
        final abort = Chunk.parse(x.take(Chunk.abort), y.tag).single;
        expect(abort.bytes, [0, 9, 0, 8, 1, 2, 3, 4]);
        await expectLater(
          x.a.done,
          throwsA(isA<SctpError>().having((e) => e.code, 'code', 9)),
        );
      });
    }

    test('bundled ABORT takes precedence over empty user data', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      x.a.receive(
        Chunk.bundle([
          Chunk(Chunk.iData, 16, 3),
          _cause(Chunk.abort, 12, [1, 2, 3]),
        ], x.tag),
      );
      await expectLater(
        x.a.done,
        throwsA(isA<SctpError>().having((e) => e.code, 'code', 12)),
      );
      expect(x.out, isEmpty);
    });

    test('validates the full packet before applying its first chunk', () async {
      final x = _Peer(zero: true), y = _Peer(zero: true);
      await x.connect(y);
      final truncated = Chunk.bundle(
        [Chunk(Chunk.abort), Chunk(Chunk.heartbeat)],
        x.tag,
        zeroChecksum: true,
      );
      truncated[19] = 8;
      x.a.receive(truncated);
      x.a.receive(
        Chunk.bundle([
          Chunk(Chunk.abort),
          Chunk(Chunk.shutdownComplete),
        ], x.tag),
      );
      expect(x.a.stats.invalidPackets, 2);
      expect(x.a.isEstablished, isTrue);
      expect(x.out, isEmpty);
    });

    test(
      'rejects wrong ports, forged tags and invalid CRCs before ABORT',
      () async {
        final x = _Peer(), y = _Peer();
        await x.connect(y);
        final abort = Chunk(Chunk.abort);
        final reflected = Chunk(Chunk.abort, 0, 1);
        final badCrc = abort.packet(x.tag);
        badCrc[8] ^= 1;
        final invalid = [
          abort.packet(x.tag ^ 1),
          reflected.packet(y.tag ^ 1),
          abort.packet(x.tag, sourcePort: 4999),
          abort.packet(x.tag, destinationPort: 4999),
          badCrc,
          abort.packet(x.tag, zeroChecksum: true),
        ];
        for (final packet in invalid) {
          x.a.receive(packet);
        }
        expect(x.a.stats.invalidPackets, invalid.length);
        expect(x.out, isEmpty);
        expect(x.a.isEstablished, isTrue);
        x.a.receive(reflected.packet(y.tag));
        await expectLater(
          x.a.done,
          throwsA(isA<SctpError>().having((e) => e.code, 'code', 0)),
        );
        expect(x.closes, 1);
      },
    );

    test('negotiated zero checksum still verifies nonzero CRCs', () async {
      final x = _Peer(zero: true), y = _Peer();
      await x.connect(y);
      final ping = _cause(Chunk.heartbeat, 1, [0, 1, 2]);
      final packet = ping.packet(x.tag);
      final f = ByteData.sublistView(packet);
      f.setUint32(8, f.getUint32(8) == 1 ? 2 : 1);
      x.a.receive(packet);
      expect(x.a.stats.invalidPackets, 1);
      expect(x.out, isEmpty);
      x.a.receive(ping.packet(x.tag, zeroChecksum: true));
      final ack = Chunk.parse(x.take(Chunk.heartbeatAck), y.tag).single;
      expect(ack.bytes, ping.bytes);
    });

    test('malformed controls never close an established association', () async {
      final x = _Peer(), y = _Peer();
      await x.connect(y);
      for (final c in [
        Chunk(Chunk.heartbeat),
        _chunk(Chunk.heartbeat, [0, 1, 0]),
        _chunk(Chunk.heartbeat, [0, 2, 0, 4]),
        _chunk(Chunk.heartbeat, [0, 1, 0, 8, 0]),
        _cause(Chunk.heartbeat, 1, Uint8List(x.a.mtu)),
        _chunk(Chunk.abort, [0, 12, 0, 3]),
        _chunk(Chunk.error, [0, 1, 0, 4, 0, 2, 0, 9]),
        Chunk(Chunk.shutdown, 3),
        Chunk(Chunk.shutdown, 4)..fields.setUint32(0, x.firstTsn),
        Chunk(Chunk.shutdown, 4)
          ..fields.setUint32(0, (x.firstTsn - 2).toUnsigned(32)),
        Chunk(Chunk.shutdownAck),
        Chunk(Chunk.shutdownComplete),
      ]) {
        x.inject(c);
      }
      expect(x.a.isEstablished, isTrue);
      expect(x.errors, isEmpty);
      expect(x.reports, isEmpty);
      expect(x.out, isEmpty);
      final done = x.a.shutdown();
      x.inject(Chunk(Chunk.shutdownAck, 1));
      expect(x.a.state, SctpState.shutdownSent);
      y.a.receive(x.take(Chunk.shutdown));
      y.inject(Chunk(Chunk.shutdownComplete, 1));
      expect(y.a.state, SctpState.shutdownAckSent);
      x.a.receive(y.take(Chunk.shutdownAck));
      y.a.receive(x.take(Chunk.shutdownComplete));
      await Future.wait([done, y.a.done]).timeout(_limit);
    });

    for (final (type, skip, report) in const [
      (0x3f, false, false),
      (0x7f, false, true),
      (0xbf, true, false),
      (0xff, true, true),
    ]) {
      test(
        'unknown chunk $type follows skip=$skip and report=$report',
        () async {
          final x = _Peer(), y = _Peer();
          await x.connect(y);
          final unknown = _chunk(type, [8, 0, 255]);
          final probe = _cause(Chunk.heartbeat, 1, [0, 99, 255]);
          x.a.receive(Chunk.bundle([unknown, probe], x.tag));
          if (report) {
            y.a.receive(x.take(Chunk.error));
            expect(y.reports.single.code, 6);
            expect(y.reports.single.data, unknown.encode());
          }
          if (skip) {
            final ack = Chunk.parse(x.take(Chunk.heartbeatAck), y.tag).single;
            expect(ack.bytes, probe.bytes);
          }
          expect(x.out, isEmpty);
          expect(x.a.isEstablished, isTrue);
          expect(y.a.isEstablished, isTrue);
        },
      );
    }
  });
}
