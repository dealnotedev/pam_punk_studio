import 'dart:async';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/sctp.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:test/test.dart';

const _fast = SctpSenderOptions(
  minRto: Duration(milliseconds: 40),
  initialRto: Duration(milliseconds: 40),
  maxRto: Duration(milliseconds: 400),
  rack: false,
);
SctpConfig _options() =>
    SctpConfig(sender: _fast, ackMode: SctpAckMode.immediate);
Uint8List _bytes(int n, [int value = 1]) =>
    Uint8List(n)..fillRange(0, n, value);
int _tag(Uint8List packet) => ByteData.sublistView(packet).getUint32(4);
int _crc(Uint8List packet) => ByteData.sublistView(packet).getUint32(8);

/// Two synchronous datagram endpoints. Interceptors can save, reorder or
/// withhold individual packets without mocking association internals.
final class _Link {
  _Link({
    SctpConfig? aConfig,
    SctpConfig? bConfig,
    void Function(SctpStream)? onStream,
    void Function(int)? onReset,
  }) {
    a = SctpAssociation(
      config: aConfig ?? _options(),
      transmit: (p) {
        if (fromA?.call(p) ?? true) b.receive(p);
      },
    );
    b = SctpAssociation(
      config: bConfig ?? _options(),
      onStream: onStream,
      onStreamReset: onReset,
      transmit: (p) {
        if (fromB?.call(p) ?? true) a.receive(p);
      },
    );
    addTearDown(() {
      a.close();
      b.close();
    });
  }
  late final SctpAssociation a, b;
  bool Function(Uint8List)? fromA, fromB;
  Future<void> start({bool snap = false}) async {
    if (snap) {
      final token = a.localInit;
      a.start(remoteInit: b.localInit);
      b.start(remoteInit: token);
    } else {
      b.start(passive: true);
      a.start();
    }
    await Future.wait([a.connected, b.connected])
        .timeout(const Duration(seconds: 2));
  }
}

void main() {
  test('The data packet budget can only reduce the association MTU', () {
    expect(SctpConfig(mtu: 900).dataMtu, 900);
    expect(() => SctpConfig(mtu: 900, dataMtu: 901), throwsRangeError);
    expect(() => SctpConfig(dataMtu: 127), throwsRangeError);
  });

  for (final interleaving in [false, true]) {
    final mode = interleaving ? 'I-DATA' : 'DATA';
    test(
      'A smaller outbound $mode MTU still allows full-size replies',
      () async {
        final link = _Link(
          aConfig: SctpConfig(
            dataMtu: 900,
            mtu: sctpMtu,
            enableInterleaving: interleaving,
            ackMode: SctpAckMode.immediate,
          ),
          bConfig: SctpConfig(mtu: sctpMtu, ackMode: SctpAckMode.immediate),
        );
        await link.start();
        final sent = <int>[], received = <int>[];
        link.fromA = (p) {
          sent.add(p.length);
          return true;
        };
        link.fromB = (p) {
          received.add(p.length);
          return true;
        };
        final stream = link.a.openStream(0);
        final payload = _bytes(sctpMessageLimit);
        await stream.write(payload, ppid: 53);
        final remote = await link.b.acceptStream();
        expect((await remote.read())!.bytes, payload);
        await remote.write(payload, ppid: 53);
        expect((await stream.read())!.bytes, payload);
        expect(sent, contains(900));
        expect(sent, everyElement(lessThanOrEqualTo(900)));
        expect(received, contains(sctpMtu));
      },
    );
  }

  test(
    'Negotiates independent stream counts and fallback extensions',
    () async {
      final link = _Link(
        aConfig: SctpConfig(
          localPort: 1024,
          remotePort: 4567,
          inboundStreams: 24,
          outboundStreams: 10,
        ),
        bConfig: SctpConfig(
          localPort: 4567,
          remotePort: 1024,
          inboundStreams: 3,
          outboundStreams: 11,
          enableInterleaving: false,
          enablePartialReliability: false,
          enableStreamReset: false,
        ),
      );
      await link.start();
      final a = link.a.metadata!, b = link.b.metadata!;
      expect((a.inboundStreams, a.outboundStreams), (11, 3));
      expect((b.inboundStreams, b.outboundStreams), (3, 11));
      expect(a.interleaving, isFalse);
      expect(b.partialReliability, SctpPartialReliability.none);
      expect(a.streamReset, isFalse);
      expect(() => link.a.openStream(3), throwsRangeError);
      final stream = link.b.openStream(10);
      await stream.write(_bytes(3), ppid: 0xffffffff);
      final inbound = await link.a.acceptStream();
      expect((await inbound.read())!.ppid, 0xffffffff);
      await expectLater(inbound.write(_bytes(2)), throwsStateError);
      await expectLater(stream.close(), throwsStateError);
    },
  );

  for (final snap in [false, true]) {
    test('Unilateral zero checksum offer with SNAP=$snap', () async {
      final link = _Link(aConfig: SctpConfig(enableZeroChecksum: true));
      final left = <Uint8List>[], right = <Uint8List>[];
      link.fromA = (p) {
        left.add(p);
        return true;
      };
      link.fromB = (p) {
        right.add(p);
        return true;
      };
      await link.start(snap: snap);
      expect(link.a.metadata!.zeroChecksumSending, isFalse);
      expect(link.a.metadata!.zeroChecksumReceiving, isTrue);
      expect(link.b.metadata!.zeroChecksumSending, isTrue);
      expect(link.b.metadata!.zeroChecksumReceiving, isFalse);
      await link.a.heartbeat();
      await link.b.heartbeat();
      expect(left.map(_crc), everyElement(isNot(0)));
      expect(right.map(_crc), everyElement(0));
      expect(left.first[12], snap ? Chunk.heartbeat : Chunk.init);
    });
  }
  test('SNAP validates both tokens before committing any state', () async {
    final link = _Link();
    final a = link.a;
    final token = link.b.localInit;
    final bad = Uint8List.fromList(token)..fillRange(4, 8, 0);
    expect(() => a.start(remoteInit: bad), throwsFormatException);
    expect(() => a.start(localInit: a.localInit), throwsArgumentError);
    expect(
      () => a.start(remoteInit: token, localInit: a.localInit..[8] = 1),
      throwsArgumentError,
    );
    expect(a.state, SctpState.idle);
    await link.start(snap: true);
    expect(a.stats.packetsSent, 0);
    expect(() => a.localInit, throwsStateError);
    expect(() => a.start(), throwsStateError);
  });

  test(
    'A saturated accept queue leaves the first fragment available for retry',
    () async {
      final link = _Link(
        bConfig: SctpConfig(acceptBacklog: 1, ackMode: SctpAckMode.immediate),
      );
      await link.start();
      await link.a.openStream(3).write(_bytes(23));
      Uint8List? retry;
      link.fromA = (p) {
        retry = p;
        return true;
      };
      await link.a.openStream(9).write(_bytes(7));
      expect(link.b.stats.droppedChunks, 1);
      expect(link.b.isEstablished, isTrue);
      final first = await link.b.acceptStream();
      expect(first.id, 3);
      final next = link.b.acceptStream();
      link.b.receive(retry!);
      final second = await next;
      expect(second.id, 9);
      expect((await second.read())!.bytes, _bytes(7));
      expect(link.b.stats.bufferedBytes, 23);
      expect((await first.read())!.bytes, _bytes(23));
      expect(link.b.stats.bufferedBytes, 0);
    },
  );

  test(
    'The first fragment opens a stream before the message is complete',
    () async {
      SctpStream? inbound;
      final link = _Link(onStream: (s) => inbound = s);
      await link.start();
      final pending = <Uint8List>[];
      link.fromA = (p) {
        pending.add(p);
        return pending.length == 1;
      };
      await link.a.openStream(11).write(_bytes(2175), ppid: 32);
      expect(inbound!.id, 11);
      await expectLater(link.b.acceptStream(), throwsStateError);
      final read = inbound!.read();
      link.b.receive(pending.last);
      expect((await read)!.bytes, _bytes(2175));
      expect(link.b.stats.bufferedBytes, 0);
    },
  );

  test('Read deadline can be moved, cleared and retried', () async {
    final link = _Link();
    await link.start();
    final stream = link.b.openStream(0);
    final first = stream.read();
    await expectLater(stream.read(), throwsStateError);
    stream.setReadDeadline(DateTime.now().subtract(const Duration(seconds: 1)));
    await expectLater(first, throwsA(isA<TimeoutException>()));
    await expectLater(stream.read(), throwsA(isA<TimeoutException>()));
    stream.setDeadline(DateTime.now().add(const Duration(seconds: 1)));
    final second = stream.read();
    stream.setDeadline(null);
    await link.a.openStream(0, defaultPayloadType: 55).write(_bytes(12));
    expect((await second)!.ppid, 55);
    final third = stream.read();
    link.b.close();
    await expectLater(third, throwsStateError);
  });

  test(
    'Changing a blocked write deadline cancels only that admission',
    () async {
      final link = _Link(
        aConfig: SctpConfig(
          sender: const SctpSenderOptions(maxBufferedBytes: 40),
        ),
      );
      await link.start();
      final stream = link.a.openStream(0);
      Uint8List? ack;
      link.fromB = (p) {
        ack = p;
        return false;
      };
      var events = 0;
      stream.bufferedAmountLowThreshold = 30;
      stream.onBufferedAmountLow = () {
        events++;
      };
      final first = stream.write(_bytes(65));
      final second = stream.write(_bytes(10));
      stream.setWriteDeadline(DateTime.now());
      await expectLater(second, throwsA(isA<TimeoutException>()));
      expect(stream.bufferedAmount, 65);
      link.a.receive(ack!);
      await first;
      expect(events, 1);
      stream.setWriteDeadline(null);
      link.fromB = null;
      await stream.write(_bytes(21));
      expect(link.b.stats.bufferedBytes, 86);
      expect(events, 1);
    },
  );

  test(
    'Per-stream receive limits include unread messages until consumed',
    () async {
      final link = _Link(bConfig: SctpConfig(maxReassemblyQueueEntries: 1));
      await link.start();
      final s = link.a.openStream(1);
      await s.write(_bytes(100));
      s.setReliabilityParams(unordered: true);
      await s.write(_bytes(200));
      final inbound = await link.b.acceptStream();
      expect((await inbound.read())!.bytes, _bytes(200));
      expect((await inbound.read())!.bytes, _bytes(100));
      await s.write(_bytes(30));
      expect(link.b.stats.bufferedBytes, 30);
      final error = expectLater(link.b.done, throwsA(isA<SctpError>()));
      await s.write(_bytes(45));
      await error;
    },
  );

  test(
    'Message size changes and reliability policy affect future writes',
    () async {
      final link = _Link();
      await link.start();
      final s = link.a.openStream(7);
      expect(
        () => s.setReliabilityParams(
          maxRetransmits: 1,
          maxLifetime: Duration.zero,
        ),
        throwsArgumentError,
      );
      expect(() => s.priority = 0, throwsRangeError);
      link.a.setMaxMessageSize(128);
      await expectLater(s.write(_bytes(150)), throwsArgumentError);
      link.a.setMaxMessageSize(300);
      s.setReliabilityParams(unordered: true, maxRetransmits: 2);
      await s.write(_bytes(150), ppid: 50);
      await s.write(_bytes(200), ppid: 53);
      final incoming = await link.b.acceptStream();
      final first = await incoming.read();
      final second = await incoming.read();
      expect(first!.unordered, isTrue);
      expect(first.ppid, 53);
      expect(second!.unordered, isFalse);
      expect(second.ppid, 50);
    },
  );

  test('A dropped reset response is replayed without a second reset', () async {
    final resets = <int>[];
    final link = _Link(onReset: resets.add);
    await link.start();
    final s = link.a.openStream(4);
    await s.write(_bytes(55));
    final peer = await link.b.acceptStream();
    var drop = true;
    link.fromB = (p) {
      if (p[12] == Chunk.reconfig && drop) {
        drop = false;
        return false;
      }
      return true;
    };
    final first = s.close();
    expect(s.close(), same(first));
    await first.timeout(const Duration(seconds: 2));
    expect(resets, [4]);
    expect(link.a.stats.controlRetransmissions, greaterThan(0));
    await peer.close();
    expect(link.b.stats.bufferedBytes, 0);
    final next = link.a.openStream(4);
    expect(next, isNot(same(s)));
    await next.write(_bytes(66));
    final reopened = await link.b.acceptStream();
    expect((await peer.read())!.bytes, _bytes(55));
    expect(await peer.read(), isNull);
    expect(link.b.stats.bufferedBytes, 66);
    expect((await reopened.read())!.bytes, _bytes(66));
    expect(link.b.stats.bufferedBytes, 0);
  });

  test(
    'Inbound reset waits for missing DATA and processes duplicate RSNs once',
    () async {
      final notifications = <int>[];
      final link = _Link(onReset: notifications.add);
      final tsn = ByteData.sublistView(link.a.localInit).getUint32(16);
      await link.start();
      late Uint8List data;
      link.fromA = (p) {
        data = p;
        return false;
      };
      await link.a.openStream(3).write(_bytes(63));
      final request = Chunk(Chunk.reconfig, 18);
      request.fields
        ..setUint16(0, 13)
        ..setUint16(2, 18)
        ..setUint32(4, tsn)
        ..setUint32(12, tsn)
        ..setUint16(16, 3);
      final responses = <int>[];
      link.fromB = (p) {
        if (p[12] == Chunk.reconfig) {
          responses.add(ByteData.sublistView(p).getUint32(24));
        }
        return false;
      };
      final packet = request.packet(_tag(data));
      link.b.receive(packet);
      link.b.receive(packet);
      expect(responses, [6, 6]);
      link.b.receive(data);
      final s = await link.b.acceptStream();
      expect((await s.read())!.bytes, _bytes(63));
      expect(await s.read(), isNull);
      link.b.receive(packet);
      expect(responses, [6, 6, 1, 1]);
      expect(notifications, [3]);
    },
  );

  test(
    'Competing signed offers cannot roll back a committed restart',
    () async {
      final link = _Link();
      await link.start();
      final stream = link.b.openStream(1);
      final stalePackets = <Uint8List>[];
      link.fromA = (p) {
        stalePackets.add(p);
        return false;
      };
      await link.a.openStream(1).write(_bytes(15));
      final received = stream.read();
      final replies = <Uint8List>[];
      link.fromB = (p) {
        replies.add(p);
        return false;
      };
      final packets = <Uint8List>[];
      SctpAssociation offer() {
        final peer = SctpAssociation(
          transmit: packets.add,
          config: SctpConfig(enableInterleaving: false),
        );
        addTearDown(peer.close);
        peer.start();
        link.b.receive(packets.removeLast());
        peer.receive(replies.removeLast());
        return peer;
      }

      final winner = offer();
      final correct = packets.removeLast();
      offer();
      final competing = packets.removeLast();
      final tag = _tag(correct);
      final echo = Chunk.parse(correct, tag).single;
      echo.bytes[28] ^= 1;
      link.b.receive(Chunk.bundle([echo, Chunk(Chunk.abort)], tag));
      echo.bytes[28] ^= 1;
      link.b.receive(echo.packet(tag ^ 1));
      expect(link.b.stats.restarts, 0);
      expect(link.b.isEstablished, isTrue);
      expect(replies, isEmpty);
      link.b.receive(correct);
      winner.receive(replies.removeLast());
      await winner.connected;
      expect(link.b.metadata!.interleaving, isFalse);
      link.b.receive(correct);
      expect(replies.removeLast()[12], Chunk.cookieAck);
      link.b.receive(competing);
      link.b.receive(stalePackets.single);
      expect(link.b.stats.restarts, 1);
      expect(replies, isEmpty);
      expect(link.b.openStream(1), same(stream));
      await winner.openStream(1).write(_bytes(51));
      link.b.receive(packets.removeLast());
      expect((await received)!.bytes, _bytes(51));
    },
  );

  test(
    'Expired restart cookie returns a stale cause and preserves live streams',
    () async {
      final link = _Link(
        bConfig: SctpConfig(cookieLifetime: const Duration(milliseconds: 100)),
      );
      await link.start();
      final stream = link.b.openStream(12);
      final packets = <Uint8List>[], replies = <Uint8List>[];
      link.fromB = (p) {
        replies.add(p);
        return false;
      };
      final candidate = SctpAssociation(transmit: packets.add);
      addTearDown(candidate.close);
      candidate.start();
      link.b.receive(packets.removeLast());
      candidate.receive(replies.removeLast());
      await Future<void>.delayed(const Duration(milliseconds: 130));
      link.b.receive(packets.removeLast());
      final error = replies.single;
      expect(error[12], Chunk.error);
      expect(ByteData.sublistView(error).getUint16(16), 3);
      expect(link.b.stats.restarts, 0);
      link.fromB = null;
      await link.a.openStream(12).write(_bytes(16));
      expect((await stream.read())!.bytes, _bytes(16));
    },
  );
  test(
    'A peer can reuse its reset inbound ID before the reverse reset',
    () async {
      final link = _Link();
      await link.start();
      final stream = link.a.openStream(1);
      await stream.write(_bytes(42));
      final inbound = await link.b.acceptStream();
      await stream.close();
      expect(link.b.stats.bufferedBytes, 0);
      final reopened = link.b.openStream(1);
      expect(reopened, isNot(same(inbound)));
      expect((await inbound.read())!.bytes, _bytes(42));
      expect(await inbound.read(), isNull);
      await inbound.close();
      await expectLater(inbound.write(_bytes(1)), throwsStateError);
      await reopened.write(_bytes(13));
      expect((await stream.read())!.bytes, _bytes(13));
    },
  );
  test(
    'Shutdown preserves accepted and queued streams until read to EOF',
    () async {
      final link = _Link();
      await link.start();
      final first = link.a.openStream(3);
      await first.write(_bytes(87));
      final inbound = await link.b.acceptStream();
      await first.write(_bytes(44));
      await link.a.openStream(7).write(_bytes(91));
      final waiting = link.b.openStream(6).read();
      await Future.wait([link.a.shutdown(), link.b.done]);
      expect(await waiting, isNull);
      expect(inbound.state, SctpStreamState.closed);
      expect((await inbound.read())!.bytes, _bytes(87));
      expect((await inbound.read())!.bytes, _bytes(44));
      expect(await inbound.read(), isNull);
      final queued = await link.b.acceptStream();
      expect(queued.id, 7);
      expect((await queued.read())!.bytes, _bytes(91));
      expect(await queued.read(), isNull);
      await expectLater(queued.write(_bytes(13)), throwsStateError);
      await expectLater(link.b.acceptStream(), throwsStateError);
    },
  );

  test(
    'A read deadline only applies when the stream would have to wait',
    () async {
      final link = _Link();
      await link.start();
      final out = link.a.openStream(0);
      await out.write(_bytes(14));
      final stream = await link.b.acceptStream();
      stream.setReadDeadline(
        DateTime.now().subtract(const Duration(seconds: 1)),
      );
      expect((await stream.read())!.bytes, _bytes(14));
      await expectLater(stream.read(), throwsA(isA<TimeoutException>()));
      await out.close();
      expect(await stream.read(), isNull);
    },
  );
}
