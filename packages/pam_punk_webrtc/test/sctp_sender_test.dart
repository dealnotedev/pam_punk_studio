// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/data_channel/message.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:pam_punk_webrtc/src/sctp/send_window.dart';
import 'package:test/test.dart';

const _classic = SctpSenderOptions(rack: false);
const _short = SctpSenderOptions(
  rack: false,
  initialRto: Duration(milliseconds: 25),
  minRto: Duration(milliseconds: 25),
  maxRto: Duration(milliseconds: 250),
);
SctpPayload _bytes(int n, {int ppid = 53}) =>
    (ppid: ppid, bytes: Uint8List.fromList(List.generate(n, (i) => i & 255)));

Chunk _sack(
  int through, {
  int credit = 65536,
  List<(int, int)> gaps = const [],
  List<int> duplicates = const [],
}) {
  final chunk = Chunk(Chunk.sack, 12 + 4 * (gaps.length + duplicates.length));
  final fields = chunk.fields
    ..setUint32(0, through)
    ..setUint32(4, credit)
    ..setUint16(8, gaps.length)
    ..setUint16(10, duplicates.length);
  var offset = 12;
  for (final (start, end) in gaps) {
    fields
      ..setUint16(offset, start)
      ..setUint16(offset + 2, end);
    offset += 4;
  }
  for (final tsn in duplicates) {
    fields.setUint32(offset, tsn);
    offset += 4;
  }
  return chunk;
}

final class _Alarm implements Timer {
  _Alarm(this.at, this.callback);
  final int at;
  final void Function() callback;
  @override
  bool isActive = true;
  @override
  int tick = 0;
  @override
  void cancel() => isActive = false;
}

final class _Simulation {
  int now = 0;
  final _alarms = <_Alarm>[];
  Timer timer(Duration duration, void Function() callback) {
    final alarm = _Alarm(now + duration.inMicroseconds, callback);
    _alarms.add(alarm);
    return alarm;
  }

  void advance(int ms) {
    final limit = now + ms * 1000;
    var budget = 1000;
    while (true) {
      _alarms.removeWhere((a) => !a.isActive);
      if (_alarms.isEmpty) break;
      _alarms.sort((a, b) => a.at.compareTo(b.at));
      if (_alarms.first.at > limit) break;
      if (--budget <= 0) fail('SCTP timer storm');
      final next = _alarms.removeAt(0);
      now = next.at;
      next.isActive = false;
      next.tick++;
      next.callback();
    }
    now = limit;
  }
}

void main() {
  late _Simulation sim;
  late List<Chunk> packets;
  late List<Object> errors;
  setUp(() {
    sim = _Simulation();
    packets = [];
    errors = [];
  });

  SendWindow sender({
    SctpSenderOptions options = _classic,
    bool interleaving = false,
    bool forwardTsn = false,
    int mtu = 128,
    int first = 1,
    int credit = 65536,
    void Function(List<Chunk>)? emitBatch,
    void Function()? onProgress,
  }) {
    final tx = SendWindow(
      0,
      first,
      credit,
      packets.add,
      errors.add,
      options: options,
      interleaving: interleaving,
      forwardTsn: forwardTsn,
      mtu: mtu,
      emitBatch: emitBatch,
      onProgress: onProgress,
      monotonicMicros: () => sim.now,
      createTimer: sim.timer,
    );
    addTearDown(tx.close);
    return tx;
  }

  test(
    'A packet-limited transport caps a burst even with a large cwnd',
    () async {
      final tx = sender(
        options: const SctpSenderOptions(
          minCwnd: 1048576,
          maxBufferedChunks: 64,
        ),
        mtu: 1152,
        interleaving: true,
        credit: 1048576,
      );
      for (var i = 0; i < 4; i++) {
        await tx.send(_bytes(16384));
      }
      final ready = tx.send(_bytes(16384));
      expect(packets, hasLength(64));
      expect(tx.isWritable, isFalse);
      tx.acknowledge(_sack(12, credit: 1048576));
      expect(packets, hasLength(75));
      expect(tx.isWritable, isFalse);
      tx.acknowledge(_sack(43, credit: 1048576));
      await ready;
      expect(tx.isWritable, isTrue);
      tx.acknowledge(_sack(75));
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'A smaller transport window drains an existing flight before refill',
    () async {
      var limit = 256;
      final tx = sender(
        options: SctpSenderOptions(
          minCwnd: 1048576,
          maxBufferedChunks: 256,
          transportChunkLimit: () => limit,
        ),
        mtu: 1152,
        interleaving: true,
        credit: 1048576,
      );
      for (var i = 0; i < 17; i++) {
        await tx.send(_bytes(16384));
      }
      final ready = tx.send(_bytes(16384));
      expect(packets, hasLength(256));
      expect(tx.isWritable, isFalse);
      limit = 64;
      tx.acknowledge(_sack(160, credit: 1048576));
      expect(packets, hasLength(256));
      expect(tx.isWritable, isFalse);
      tx.acknowledge(_sack(200, credit: 1048576));
      expect(packets, hasLength(264));
      tx.acknowledge(_sack(240, credit: 1048576));
      await ready;
      expect(packets, hasLength(270));
      tx.acknowledge(_sack(270));
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'Tiny writes stop at the fragment limit and resume after SACK',
    () async {
      final tx = sender(options: const SctpSenderOptions(maxBufferedChunks: 2));
      await tx.send(_bytes(1));
      final ready = tx.send(_bytes(1));
      expect(tx.isWritable, isFalse);
      tx.acknowledge(_sack(1));
      await ready;
      expect(tx.isWritable, isTrue);
      expect(
        () => sender(options: const SctpSenderOptions(maxBufferedChunks: 0)),
        throwsArgumentError,
      );
    },
  );

  test(
    'Pion initial cwnd and byte-counted slow start for a backlogged stream',
    () async {
      final tx = sender(mtu: 1191);
      expect(tx.cwnd, 4380);
      await tx.send(_bytes(16384));
      expect(packets, hasLength(3));
      expect(packets.first.bytes.length, 12 + 1160);
      expect(tx.stats.outstandingBytes, 3480);
      expect(tx.rwnd, 65536 - 3480);
      tx.acknowledge(_sack(3));
      expect(tx.cwnd, 4380 + 3480);
      expect(tx.stats.outstandingBytes, 6 * 1160);
      tx.acknowledge(_sack(9));
      expect(tx.cwnd, 4380 + 9 * 1160);
      final cwnd = tx.cwnd;
      tx.acknowledge(_sack(15));
      expect(tx.cwnd, cwnd);
      expect(tx.isDrained, isTrue);
      expect(tx.bufferedAmount, 0);
    },
  );

  test(
    'Congestion avoidance grows one configured step per acknowledged window',
    () async {
      final tx = sender(
        credit: 500,
        options: const SctpSenderOptions(rack: false, cwndCAStep: 250),
      );
      await tx.send(_bytes(1600));
      expect(tx.stats.ssthresh, 500);
      expect(tx.cwnd, 512);
      tx.acknowledge(_sack(5));
      expect(tx.cwnd, 512);
      tx.acknowledge(_sack(6));
      expect(tx.cwnd, 762);
      expect(tx.lastTsn, 13);
    },
  );

  test('RTO follows SRTT and RTTVAR and clamps both bounds', () {
    final tx = sender(
      options: const SctpSenderOptions(
        minRto: Duration(milliseconds: 50),
        maxRto: Duration(seconds: 5),
      ),
    );
    tx.updateRtt(const Duration(milliseconds: 100));
    expect(tx.rto, const Duration(milliseconds: 300));
    expect(tx.srtt, const Duration(milliseconds: 100));
    tx.updateRtt(const Duration(milliseconds: 200));
    expect(tx.stats.srtt, const Duration(microseconds: 112500));
    expect(tx.stats.rto, const Duration(microseconds: 362500));
    tx.updateRtt(const Duration(seconds: 15));
    expect(tx.rto, const Duration(seconds: 5));
    final other = sender();
    other.updateRtt(const Duration(milliseconds: 1));
    expect(other.rto, const Duration(seconds: 1));
  });

  test(
    'T3 collapses cwnd and backs off until a non-retransmitted RTT sample',
    () async {
      final tx = sender(options: _short);
      await tx.send(_bytes(100));
      sim.advance(25);
      expect(packets[1].bytes, packets.first.bytes);
      expect(tx.cwnd, 128);
      expect(tx.stats.t3Timeouts, 1);
      expect(tx.rto, const Duration(milliseconds: 50));
      tx.acknowledge(_sack(1));
      expect(tx.srtt, Duration.zero);
      expect(tx.rto, const Duration(milliseconds: 50));
      await tx.send(_bytes(20));
      tx.acknowledge(_sack(2));
      expect(tx.srtt, greaterThan(Duration.zero));
      expect(tx.rto, const Duration(milliseconds: 25));
    },
  );

  test(
    'A zero receiver window allows one probe and blocks subsequent fragments',
    () async {
      final tx = sender(options: _short, credit: 0);
      await tx.send(_bytes(350));
      expect(packets, hasLength(1));
      expect(tx.rwnd, 0);
      sim.advance(25);
      expect(tx.lastTsn, 1);
      expect(packets[1].fields.getUint32(0), 1);
      tx.acknowledge(_sack(1));
      expect(tx.cwnd, 228);
      expect(tx.lastTsn, 3);
      tx.acknowledge(_sack(2));
      expect(tx.lastTsn, 4);
      tx.acknowledge(_sack(4));
      expect(tx.isDrained, isTrue);
    },
  );

  test('Repeated identical gaps do not count as new loss evidence', () async {
    final tx = sender();
    await tx.send(_bytes(400));
    for (var i = 0; i < 4; i++) {
      tx.acknowledge(_sack(0, gaps: [(2, 2)]));
    }
    expect(packets, hasLength(4));
    tx.acknowledge(_sack(0, gaps: [(2, 3)]));
    expect(tx.stats.inFastRecovery, isFalse);
    tx.acknowledge(_sack(0, gaps: [(2, 4)]));
    expect(tx.stats.inFastRecovery, isTrue);
    expect(tx.stats.fastRetransmissions, 1);
    expect(packets.last.bytes, packets.first.bytes);
    expect(tx.stats.outstandingBytes, 100);
    tx.acknowledge(_sack(4));
    expect(tx.stats.inFastRecovery, isFalse);
    expect(tx.isDrained, isTrue);
  });

  test('Payload ACK counters distinguish gaps, reneging and retries', () async {
    final tx = sender(options: _short, first: 0xfffffffe);
    await tx.send(_bytes(340));
    expect(tx.stats.cumulativeAckedBytes, 0);
    expect(tx.stats.gapAckedBytes, 0);

    // Four fragments cross the TSN wrap. The last contains only 40 bytes.
    final gaps = _sack(0xfffffffe, gaps: [(2, 3)]);
    tx.acknowledge(gaps);
    tx.acknowledge(gaps);
    expect(tx.stats.cumulativeAckedBytes, 100);
    expect(tx.stats.gapAckedBytes, 140);
    tx.acknowledge(_sack(0xfffffffe, gaps: [(3, 3)]));
    expect(tx.stats.gapAckedBytes, 40);
    sim.advance(25);
    expect(tx.stats.retransmissions, greaterThan(0));
    expect(tx.stats.cumulativeAckedBytes, 100);
    tx.acknowledge(_sack(1));
    tx.acknowledge(_sack(1));
    expect(tx.stats.cumulativeAckedBytes, 340);
    expect(tx.stats.gapAckedBytes, 0);
  });

  test('Skipping abandoned fragments never credits their payload', () async {
    final tx = sender(options: _short, forwardTsn: true);
    await tx.send(_bytes(150), maxRetransmits: 0);
    await tx.send(_bytes(31));
    tx.acknowledge(_sack(0, gaps: [(2, 3)]));
    expect(tx.stats.gapAckedBytes, 81);
    sim.advance(25);
    expect(tx.stats.abandonedMessages, 1);
    expect(tx.stats.gapAckedBytes, 31);
    tx.acknowledgeShutdown(3);
    expect(tx.stats.cumulativeAckedBytes, 31);
    expect(tx.stats.gapAckedBytes, 0);
  });

  test(
    'SACK ranges are atomic, including a late invalid range and reneging',
    () async {
      final tx = sender(first: 0xfffffffe);
      await tx.send(_bytes(400));
      tx.acknowledge(_sack(0xfffffffd, gaps: [(2, 2), (4, 6)], credit: 0));
      expect(tx.rwnd, 65536 - 400);
      expect(tx.bufferedAmount, 400);
      tx.acknowledge(_sack(0xfffffffd, gaps: [(2, 3)]));
      expect(tx.bufferedAmount, 200);
      tx.acknowledge(_sack(0xfffffffd, gaps: [(2, 2)]));
      expect(tx.bufferedAmount, 300);
      tx.acknowledgeShutdown(0xfffffffe);
      expect(tx.bufferedAmount, 200);
      tx.acknowledgeShutdown(2);
      expect(tx.bufferedAmount, 200);
      tx.acknowledgeShutdown(1);
      expect(tx.isDrained, isTrue);
      expect(tx.bufferedAmount, 0);
    },
  );

  test('RACK retransmits an older send after one later transmission is acknowledged', () async {
    final tx = sender(options: const SctpSenderOptions());
    await tx.send(_bytes(32));
    sim.advance(4);
    await tx.send(_bytes(16));
    tx.acknowledge(_sack(0, gaps: [(2, 2)]));
    expect(tx.stats.rackRetransmissions, 1);
    expect(tx.stats.fastRetransmissions, 0);
    expect(packets.last.fields.getUint32(0), 1);
    tx.acknowledge(_sack(2));
    expect(tx.isDrained, isTrue);
  });

  test(
    'The tail loss probe targets the latest outstanding fragment before T3',
    () async {
      final tx = sender(options: const SctpSenderOptions());
      tx.updateRtt(const Duration(milliseconds: 5));
      await tx.send(_bytes(280));
      sim.advance(11);
      expect(tx.stats.tailLossProbes, 0);
      sim.advance(1);
      expect(tx.stats.tailLossProbes, 1);
      expect(tx.stats.t3Timeouts, 0);
      expect(tx.stats.retransmissions, 1);
      expect(packets.last.fields.getUint32(0), 3);
      expect(tx.stats.inTailRecovery, isTrue);
      tx.acknowledge(_sack(3));
      expect(tx.stats.inTailRecovery, isFalse);
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'A configured timeout limit closes blocked writers and reports one failure',
    () async {
      final tx = sender(
        options: const SctpSenderOptions(
          rack: false,
          maxBufferedBytes: 10,
          maxRetransmissions: 1,
          minRto: Duration(milliseconds: 5),
          initialRto: Duration(milliseconds: 10),
          maxRto: Duration(milliseconds: 20),
        ),
      );
      final completion = expectLater(
        tx.send(_bytes(11)),
        throwsA(isA<TimeoutException>()),
      );
      sim.advance(30);
      await completion;
      expect(errors.single, isA<TimeoutException>());
      expect(tx.stats.t3Timeouts, 2);
      expect(tx.isWritable, isFalse);
    },
  );

  test('Classic DATA keeps a fragmented message contiguous, then prioritizes unordered data', () async {
    final tx = sender(credit: 100);
    await tx.send(_bytes(250), streamId: 2);
    await tx.send(_bytes(11), streamId: 4);
    await tx.send(_bytes(12), streamId: 5, unordered: true);
    tx.acknowledge(_sack(1));
    expect(packets.map((p) => p.fields.getUint16(4)), [2, 2, 2, 5, 4]);
    expect(packets.map((p) => p.flags), [2, 0, 1, 7, 3]);
    expect(packets.map((p) => p.fields.getUint32(0)), [1, 2, 3, 4, 5]);
  });

  test(
    'I-DATA round robin preserves fragment sequence and payload protocol',
    () async {
      final tx = sender(
        credit: 96,
        interleaving: true,
        options: const SctpSenderOptions(
          rack: false,
          scheduler: SctpScheduler.roundRobin,
        ),
      );
      await tx.send(_bytes(280), streamId: 2);
      await tx.send(_bytes(140), streamId: 5);
      tx.acknowledge(_sack(1));
      expect(packets.every((p) => p.type == Chunk.iData), isTrue);
      expect(packets.map((p) => p.fields.getUint16(4)), [2, 2, 5, 2, 5]);
      expect(packets.map((p) => p.fields.getUint32(12)), [53, 1, 53, 2, 1]);
      expect(packets.map((p) => p.flags), [2, 0, 2, 1, 1]);
      expect(packets.map((p) => p.fields.getUint32(0)), [1, 2, 3, 4, 5]);
    },
  );

  test('Weighted fair scheduling selects earliest virtual finish and stable stream tie-breaks', () async {
    final tx = sender(credit: 96, interleaving: true);
    await tx.send(_bytes(288), streamId: 5);
    await tx.send(_bytes(192), streamId: 2, priority: 2);
    tx.acknowledge(_sack(1));
    // The first blocked head is already selected. Remaining finishes are
    // 144 and 192 for stream 2, followed by 288 for stream 5.
    expect(packets.map((p) => p.fields.getUint16(4)), [5, 5, 2, 2, 5]);
    expect(packets.map((p) => p.fields.getUint32(0)), [1, 2, 3, 4, 5]);
    tx.acknowledge(_sack(5, credit: 1));
    await tx.send(_bytes(1), streamId: 7);
    await tx.send(_bytes(50), streamId: 4);
    await tx.send(_bytes(50), streamId: 3);
    await tx.send(_bytes(50), streamId: 2);
    tx.acknowledge(_sack(6));
    expect(packets.skip(6).map((p) => p.fields.getUint16(4)), [4, 2, 3]);
  });

  test('I-DATA keeps separate ordered and unordered MIDs and resets only after a drain', () async {
    final tx = sender(interleaving: true);
    for (final unordered in [false, true, true, false]) {
      await tx.send(_bytes(5), streamId: 7, unordered: unordered);
    }
    expect(packets.map((p) => p.fields.getUint32(8)), [0, 0, 1, 1]);
    expect(tx.bufferedAmountFor(7), 20);
    expect(tx.isStreamDrained(7), isFalse);
    expect(() => tx.resetStream(7), throwsStateError);
    tx.acknowledge(_sack(4));
    expect(tx.isStreamDrained(7), isTrue);
    tx.resetStream(7);
    await tx.send(_bytes(1), streamId: 7);
    await tx.send(_bytes(1), streamId: 7, unordered: true);
    expect(packets.skip(4).map((p) => p.fields.getUint32(8)), [0, 0]);
  });

  test(
    'Rexmit=0 abandons one complete message and retransmits a lost FORWARD TSN',
    () async {
      final tx = sender(options: _short, forwardTsn: true, credit: 100);
      await tx.send(_bytes(600), streamId: 8, maxRetransmits: 0);
      expect(packets, hasLength(1));
      sim.advance(25);
      final skip = packets[1];
      expect(skip.type, Chunk.forwardTsn);
      // TSN 2 reserves the unsent tail even if the peer already has TSN 1.
      expect(skip.fields.getUint32(0), 2);
      expect(skip.fields.getUint16(4), 8);
      expect(skip.fields.getUint16(6), 0);
      expect(tx.stats.abandonedMessages, 1);
      expect(tx.bufferedAmountFor(8), 0);
      expect(tx.isStreamDrained(8), isFalse);
      sim.advance(50);
      expect(packets.last.type, Chunk.forwardTsn);
      expect(packets.last.bytes, skip.bytes);
      tx.acknowledge(_sack(1));
      expect(tx.isStreamDrained(8), isFalse);
      expect(packets.last.fields.getUint32(0), 2);
      tx.acknowledge(_sack(2));
      expect(tx.isStreamDrained(8), isTrue);
      await tx.send(_bytes(20), streamId: 8);
      expect(packets.last.fields.getUint16(6), 1);
      expect(packets.last.fields.getUint32(0), 3);
    },
  );

  test(
    'FORWARD TSN skips unordered DATA without creating an SSN entry',
    () async {
      final tx = sender(options: _short, forwardTsn: true);
      await tx.send(_bytes(40), unordered: true, maxRetransmits: 1);
      sim.advance(25);
      expect(packets.last.type, Chunk.data);
      expect(tx.stats.retransmissions, 1);
      sim.advance(50);
      expect(packets.last.type, Chunk.forwardTsn);
      expect(packets.last.bytes, hasLength(4));
      tx.acknowledge(_sack(1));
      await tx.send(_bytes(33));
      expect(packets.last.fields.getUint16(6), 0);
    },
  );

  test(
    'I-FORWARD-TSN reports the latest MID per stream and ordering class',
    () async {
      final tx = sender(
        interleaving: true,
        forwardTsn: true,
        first: 0xfffffffe,
      );
      for (final unordered in [false, true, true, false]) {
        await tx.send(
          _bytes(10),
          streamId: 2,
          unordered: unordered,
          maxLifetime: const Duration(milliseconds: 5),
        );
      }
      expect(packets, hasLength(4));
      sim.advance(5);
      final skip = packets.last;
      expect(skip.type, Chunk.iForwardTsn);
      expect(skip.fields.getUint32(0), 1);
      expect(skip.bytes, hasLength(20));
      for (final offset in [4, 12]) {
        expect(skip.fields.getUint16(offset), 2);
        expect(skip.fields.getUint32(offset + 4), 1);
      }
      expect(skip.fields.getUint16(6), 0);
      expect(skip.fields.getUint16(14), 1);
      tx.acknowledge(_sack(1));
      expect(tx.stats.abandonedMessages, 4);
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'Partial reliability cannot skip a preceding live TSN or DCEP',
    () async {
      final tx = sender(forwardTsn: true, options: _short);
      await tx.send(
        _bytes(10, ppid: 50),
        streamId: 8,
        unordered: true,
        maxRetransmits: 0,
      );
      await tx.send(
        _bytes(15),
        streamId: 3,
        maxLifetime: const Duration(milliseconds: 4),
      );
      expect(packets.first.flags, 3);
      sim.advance(4);
      expect(packets, hasLength(2));
      expect(tx.bufferedAmount, 10);
      sim.advance(21);
      expect(packets.last.bytes, packets.first.bytes);
      tx.acknowledge(_sack(1));
      expect(packets.last.type, Chunk.forwardTsn);
      expect(packets.last.fields.getUint32(0), 2);
      expect(packets.last.fields.getUint16(4), 3);
      tx.acknowledge(_sack(2));
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'Partial reliability falls back to reliable delivery without negotiation',
    () async {
      final tx = sender(options: _short);
      await tx.send(_bytes(30), maxRetransmits: 0);
      sim.advance(25);
      expect(packets[1].bytes, packets.first.bytes);
      expect(tx.stats.abandonedMessages, 0);
    },
  );

  test(
    'A blocked admission waits for pending data, not a delivery receipt',
    () async {
      final tx = sender(
        credit: 100,
        options: const SctpSenderOptions(blockWrite: true, rack: false),
      );
      final ready = tx.send(_bytes(200));
      expect(tx.isWritable, isFalse);
      expect(tx.bufferedAmount, 200);
      await expectLater(tx.send(_bytes(2)), throwsStateError);
      tx.acknowledge(_sack(1));
      await ready;
      expect(tx.isWritable, isTrue);
      expect(tx.bufferedAmount, 100);
      expect(tx.isDrained, isFalse);
      await tx.writable;
      tx.acknowledge(_sack(2));
    },
  );

  test('Changing max message size affects only subsequent writes', () async {
    final tx = sender();
    await tx.send(_bytes(200));
    tx.setMaxMessageSize(3);
    await expectLater(tx.send(_bytes(4)), throwsArgumentError);
    await tx.send(_bytes(3));
    expect(tx.lastTsn, 3);
    expect(tx.bufferedAmount, 203);
    expect(() => tx.setMaxMessageSize(0), throwsRangeError);
  });

  test(
    'Retained gap acknowledgements cannot bypass queue backpressure',
    () async {
      final tx = sender(
        options: const SctpSenderOptions(maxBufferedBytes: 400, rack: false),
      );
      final ready = tx.send(_bytes(400));
      tx.acknowledge(_sack(0, gaps: [(2, 4)]));
      expect(tx.bufferedAmount, 100);
      expect(tx.isWritable, isFalse);
      tx.acknowledge(_sack(4));
      await ready;
      expect(tx.isWritable, isTrue);
    },
  );

  test('Reentrant batch acknowledgement does not reassign TSNs', () async {
    final delivered = <int>[];
    late final SendWindow tx;
    tx = sender(
      emitBatch: (chunks) {
        for (final c in chunks) {
          delivered.add(c.fields.getUint32(0));
        }
        tx.acknowledge(_sack(delivered.last));
      },
    );
    await tx.send(_bytes(16384));
    expect(delivered, List.generate(164, (i) => i + 1));
    expect(tx.isDrained, isTrue);
    expect(errors, isEmpty);
  });

  test(
    'Rejects malformed sender settings and conflicting partial reliability',
    () async {
      expect(
        () => sender(options: const SctpSenderOptions(minRto: Duration.zero)),
        throwsArgumentError,
      );
      expect(
        () => sender(options: const SctpSenderOptions(maxBufferedBytes: 0)),
        throwsArgumentError,
      );
      final tx = sender();
      await expectLater(
        tx.send(_bytes(1), maxLifetime: Duration.zero, maxRetransmits: 1),
        throwsArgumentError,
      );
      await expectLater(
        tx.send(_bytes(1), streamId: 65535),
        throwsArgumentError,
      );
      expect(tx.bufferedAmount, 0);
    },
  );
  test(
    'A custom scheduler sees immutable I-DATA heads and selects each fragment',
    () async {
      final snapshots = <List<SctpScheduleHead>>[];
      final tx = sender(
        interleaving: true,
        credit: 1,
        options: SctpSenderOptions(
          rack: false,
          selectStream: (heads) {
            snapshots.add(heads);
            return heads.last.streamId;
          },
        ),
      );
      await tx.send(_bytes(1));
      await tx.send(_bytes(100), streamId: 7, priority: 25);
      await tx.send(_bytes(30), streamId: 9, unordered: true);
      tx.acknowledge(_sack(1));
      final active = snapshots.singleWhere((heads) => heads.length == 2);
      expect(() => active.clear(), throwsUnsupportedError);
      expect(active.first, (
        streamId: 9,
        priority: 1,
        messageId: 0,
        fragmentSequence: 0,
        userDataLength: 30,
        beginning: true,
        ending: true,
        unordered: true,
      ));
      expect(active.last, (
        streamId: 7,
        priority: 25,
        messageId: 0,
        fragmentSequence: 1,
        userDataLength: 4,
        beginning: false,
        ending: true,
        unordered: false,
      ));
      expect(packets.map((p) => p.fields.getUint16(4)), [0, 7, 7, 9]);
      tx.acknowledge(_sack(4));
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'A custom scheduler cannot select a stream outside its snapshot',
    () async {
      final tx = sender(
        interleaving: true,
        options: SctpSenderOptions(selectStream: (_) => 65535),
      );
      await expectLater(tx.send(_bytes(3)), throwsStateError);
      expect(errors.single, isA<StateError>());
      expect(packets, isEmpty);
      expect(tx.isDrained, isTrue);
    },
  );

  test(
    'A synchronous transport exception rolls back timers and capacity',
    () async {
      final failure = StateError('transport write failed');
      final tx = sender(
        emitBatch: (_) => throw failure,
        options: const SctpSenderOptions(maxBufferedBytes: 1),
      );
      await expectLater(tx.send(_bytes(160)), throwsA(same(failure)));
      expect(tx.isDrained, isTrue);
      expect(tx.bufferedAmount, 0);
      expect(tx.isWritable, isFalse);
      await expectLater(tx.writable, throwsA(same(failure)));
      sim.advance(5000);
      expect(tx.stats.t3Timeouts, 0);
      expect(errors, [failure]);
    },
  );

  test(
    'A later synchronous write failure rejects the blocked writer once',
    () async {
      final failure = StateError('transport lost');
      final tx = sender(
        credit: 100,
        emitBatch: (batch) {
          if (packets.isNotEmpty) throw failure;
          packets.addAll(batch);
        },
        options: const SctpSenderOptions(maxBufferedBytes: 128),
      );
      final ready = expectLater(tx.send(_bytes(160)), throwsA(same(failure)));
      tx.acknowledge(_sack(1));
      await ready;
      expect(tx.isDrained, isTrue);
      expect(tx.bufferedAmount, 0);
      expect(tx.isWritable, isFalse);
      sim.advance(5000);
      expect(tx.stats.t3Timeouts, 0);
      expect(errors, [failure]);
    },
  );

  test('A pending fragment on another stream does not hide expiry of an ACKed prefix', () async {
    final tx = sender(
      interleaving: true,
      forwardTsn: true,
      credit: 96,
      options: const SctpSenderOptions(
        rack: false,
        scheduler: SctpScheduler.roundRobin,
      ),
    );
    await tx.send(
      _bytes(288),
      streamId: 7,
      maxLifetime: const Duration(milliseconds: 5),
    );
    await tx.send(_bytes(96), streamId: 8);
    tx.acknowledge(_sack(1, credit: 192));
    expect(packets.map((p) => p.fields.getUint16(4)), [7, 7, 8]);
    tx.acknowledge(_sack(2, credit: 0));
    sim.advance(5);
    expect(tx.stats.abandonedMessages, 1);
    expect(tx.bufferedAmountFor(7), 0);
    expect(tx.isStreamDrained(7), isFalse);
    tx.acknowledge(_sack(3));
    final skip = packets.last;
    expect(skip.type, Chunk.iForwardTsn);
    expect(skip.fields.getUint32(0), 4);
    expect(skip.fields.getUint16(4), 7);
    expect(skip.fields.getUint32(8), 0);
    tx.acknowledge(_sack(4));
    expect(tx.isDrained, isTrue);
    expect(tx.isStreamDrained(7), isTrue);
  });

  test('A pending queue suppresses the tail retransmission until T3', () async {
    final tx = sender(options: const SctpSenderOptions(), credit: 0);
    tx.updateRtt(const Duration(milliseconds: 5));
    await tx.send(_bytes(130));
    sim.advance(210);
    expect(tx.stats.tailLossProbes, 1);
    expect(tx.stats.retransmissions, 0);
    expect(packets, hasLength(1));
    sim.advance(790);
    expect(tx.stats.t3Timeouts, 1);
    expect(tx.stats.retransmissions, 1);
  });
  test(
    'Duplicate TSNs inflate RACK reordering tolerance and decay over 16 passes',
    () async {
      final tx = sender(options: const SctpSenderOptions());
      await tx.send(_bytes(10));
      sim.advance(100);
      tx.acknowledge(_sack(1));
      expect(tx.stats.rackReorderingWindow, const Duration(milliseconds: 25));
      tx.acknowledge(_sack(1, duplicates: [1]));
      expect(tx.stats.rackReorderingWindow, const Duration(milliseconds: 50));
      for (var i = 0; i < 14; i++) {
        tx.acknowledge(_sack(1));
      }
      expect(tx.stats.rackReorderingWindow, const Duration(milliseconds: 50));
      tx.acknowledge(_sack(1));
      expect(tx.stats.rackReorderingWindow, const Duration(milliseconds: 25));
      for (var i = 0; i < 10; i++) {
        tx.acknowledge(_sack(1, duplicates: [1]));
      }
      expect(tx.stats.rackReorderingWindow, tx.srtt);
      expect(packets, hasLength(1));
    },
  );

  test(
    'RACK holds a plausible reordering for its configured lower bound',
    () async {
      final tx = sender(
        options: const SctpSenderOptions(
          rackReorderingFloor: Duration(milliseconds: 10),
        ),
      );
      await tx.send(_bytes(10));
      sim.advance(3);
      await tx.send(_bytes(10));
      sim.advance(30);
      tx.acknowledge(_sack(0, gaps: [(2, 2)], duplicates: [2]));
      expect(tx.stats.rackReorderingWindow, const Duration(milliseconds: 10));
      expect(tx.stats.rackRetransmissions, 0);
      sim.advance(6);
      expect(tx.stats.rackRetransmissions, 0);
      sim.advance(1);
      expect(tx.stats.rackRetransmissions, 1);
      expect(packets.last.fields.getUint32(0), 1);
      tx.acknowledgeShutdown(2);
      expect(tx.isDrained, isTrue);
    },
  );

  test('The fast retransmission window counts complete chunk sizes across multiple packets', () async {
    for (final cap in [128, 256]) {
      final tx = sender(
        options: SctpSenderOptions(rack: false, fastRetransmitWindow: cap),
      );
      await tx.send(_bytes(500));
      for (var end = 3; end <= 5; end++) {
        tx.acknowledge(_sack(0, gaps: [(3, end)]));
      }
      expect(tx.stats.fastRetransmissions, cap ~/ 128);
      tx.acknowledge(_sack(5));
      expect(tx.isDrained, isTrue);
    }
  });

  test(
    'Rejects invalid reordering timers and out-of-range reliability settings',
    () async {
      for (final options in const [
        SctpSenderOptions(rackDelayedAck: Duration.zero),
        SctpSenderOptions(rackMinRttWindow: Duration.zero),
        SctpSenderOptions(rackReorderingFloor: Duration(microseconds: -1)),
      ]) {
        expect(() => sender(options: options), throwsArgumentError);
      }
      final tx = sender();
      await expectLater(
        tx.send(_bytes(1), maxRetransmits: 0x100000000),
        throwsArgumentError,
      );
      await expectLater(
        tx.send(
          _bytes(1),
          maxLifetime: const Duration(milliseconds: 0x100000000),
        ),
        throwsArgumentError,
      );
    },
  );
  test('An unsent classic message yields to unordered DATA while credit is blocked', () async {
    final tx = sender(credit: 1);
    await tx.send(_bytes(1));
    await tx.send(_bytes(150), streamId: 2);
    await tx.send(_bytes(25), streamId: 4, unordered: true);
    tx.acknowledge(_sack(1));
    expect(packets.map((p) => p.fields.getUint16(4)), [0, 4, 2, 2]);
    expect(packets.map((p) => p.flags), [3, 7, 2, 1]);
    tx.acknowledge(_sack(4));
    expect(tx.isDrained, isTrue);
  });
  test('I-FORWARD-TSN splits skipped stream entries across MTU-sized acknowledgements', () async {
    final tx = sender(interleaving: true, forwardTsn: true, mtu: 36);
    for (var id = 0; id < 5; id++) {
      await tx.send(
        _bytes(1),
        streamId: id,
        maxLifetime: const Duration(milliseconds: 10),
      );
    }
    sim.advance(10);
    expect(tx.bufferedAmount, 0);
    expect(tx.stats.abandonedMessages, 5);
    final through = <int>[];
    final streams = <int>[];
    for (var i = 0; i < 3; i++) {
      final skip = packets.last;
      expect(skip.type, Chunk.iForwardTsn);
      expect(skip.packet(1).length, lessThanOrEqualTo(tx.mtu));
      through.add(skip.fields.getUint32(0));
      for (var offset = 4; offset < skip.bytes.length; offset += 8) {
        streams.add(skip.fields.getUint16(offset));
      }
      tx.acknowledge(_sack(through.last));
    }
    expect(through, [2, 4, 5]);
    expect(streams, [0, 1, 2, 3, 4]);
    expect(tx.isDrained, isTrue);
    expect(packets, hasLength(8));
  });
}
