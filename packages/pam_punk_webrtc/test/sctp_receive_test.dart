// Ported from pion/sctp v1.12.3, receive_payload_queue_test.go, reassembly_queue_test.go and association_test.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:pam_punk_webrtc/src/sctp/receive_window.dart';
import 'package:test/test.dart';

const _begin = 2, _end = 1, _whole = 3, _unordered = 4, _immediate = 8;

Chunk _chunk(
  int tsn,
  int sequence,
  String body, {
  int id = 0,
  int ppid = 53,
  int flags = _whole,
  bool interleaved = false,
  int fsn = 0,
}) {
  final header = interleaved ? 16 : 12;
  final chunk = Chunk(
    interleaved ? Chunk.iData : Chunk.data,
    header + body.length,
    flags,
  );
  chunk.fields
    ..setUint32(0, tsn)
    ..setUint16(4, id);
  if (interleaved) {
    chunk.fields
      ..setUint32(8, sequence)
      ..setUint32(12, flags & _begin != 0 ? ppid : fsn);
  } else {
    chunk.fields
      ..setUint16(6, sequence)
      ..setUint32(8, ppid);
  }
  chunk.bytes.setAll(header, body.codeUnits);
  return chunk;
}

Chunk _skip(
  int target,
  List<(int, int, bool)> entries, {
  bool interleaved = false,
}) {
  final length = interleaved ? 8 : 4;
  final result = Chunk(
    interleaved ? Chunk.iForwardTsn : Chunk.forwardTsn,
    4 + entries.length * length,
  );
  result.fields.setUint32(0, target);
  var index = 4;
  for (final (id, seq, unordered) in entries) {
    result.fields.setUint16(index, id);
    if (interleaved) {
      result.fields
        ..setUint16(index + 2, unordered ? 1 : 0)
        ..setUint32(index + 4, seq);
    } else {
      result.fields.setUint16(index + 2, seq);
    }
    index += length;
  }
  return result;
}

final class _Fixture {
  _Fixture({
    int first = 1,
    int mtu = sctpMtu,
    int streams = 4,
    int memory = ReceiveWindow.capacity,
    int messageLimit = sctpMessageLimit,
    int descriptors = 0,
    bool interleaved = false,
  }) {
    window = ReceiveWindow(
      0,
      first,
      (_) => fail('Unexpected legacy delivery'),
      onMessage: (id, payload, unordered) {
        messages.add((
          id,
          String.fromCharCodes(payload.bytes),
          payload.ppid,
          unordered,
        ));
      },
      inboundStreams: streams,
      maxBufferSize: memory,
      maxMessageSize: messageLimit,
      onInvalidStream: invalid.add,
      applicationBufferedBytes: () => unread,
      interleaving: interleaved,
      maxReassemblyQueueEntries: descriptors,
      mtu: mtu,
    );
  }
  late final ReceiveWindow window;
  final messages = <(int, String, int, bool)>[];
  final invalid = <int>[];
  int unread = 0;
}

List<(int, int)> _gaps(Chunk sack) => [
  for (var i = 0; i < sack.fields.getUint16(8); i++)
    (sack.fields.getUint16(12 + i * 4), sack.fields.getUint16(14 + i * 4)),
];

List<int> _duplicates(Chunk sack) => [
  for (var i = 0; i < sack.fields.getUint16(10); i++)
    sack.fields.getUint32(12 + (sack.fields.getUint16(8) + i) * 4),
];

void main() {
  test(
    'Random gap blocks exactly describe retained TSNs across wraparound',
    () {
      const first = 0xffffff37;
      final w = _Fixture(first: first, mtu: 4096).window;
      final positions = List.generate(600, (i) => i)..shuffle(Random(434));
      final seen = <int>{};
      var next = 0;
      for (final offset in positions) {
        w.add(_chunk(first + offset, offset, 'x'));
        seen.add(offset);
        while (seen.remove(next)) {
          next++;
        }
        final sack = w.acknowledgement();
        expect(sack.fields.getUint32(0), (first + next - 1).toUnsigned(32));
        final acked = <int>{};
        for (final (start, end) in _gaps(sack)) {
          expect(start, greaterThan(1));
          for (var gap = start; gap <= end; gap++) {
            acked.add(next + gap - 1);
          }
        }
        expect(acked, seen);
      }
      expect(w.bufferedBytes, 0);
    },
  );

  test('Gap blocks merge and duplicates are reported once across TSN wrap', () {
    final t = _Fixture(first: 0xfffffffe);
    final w = t.window;
    expect(w.add(_chunk(1, 3, 'd')), isTrue);
    w.add(_chunk(0xffffffff, 1, 'b'));
    expect(_gaps(w.acknowledgement()), [(2, 2), (4, 4)]);
    w.add(_chunk(0, 2, 'c'));
    w.add(_chunk(0, 2, 'duplicate'));
    w.add(_chunk(0xfffffffd, 0, 'before first'));
    final sack = w.acknowledgement();
    expect(sack.fields.getUint32(0), 0xfffffffd);
    expect(_gaps(sack), [(2, 4)]);
    expect(_duplicates(sack), [0, 0xfffffffd]);
    expect(_duplicates(w.acknowledgement()), isEmpty);
    expect(w.duplicateTsns, 2);
    expect(w.bufferedBytes, 3);
    expect(w.add(_chunk(0xfffffffe, 0, 'a')), isTrue);
    expect(w.cumulativeTsn, 1);
    expect(w.hasGaps, isFalse);
    expect(t.messages.map((m) => m.$2), ['a', 'b', 'c', 'd']);
    expect(w.bufferedBytes, 0);
  });

  test('SACK prioritizes gap blocks over duplicates within the packet MTU', () {
    final w = _Fixture(mtu: 40).window;
    for (final tsn in [2, 4, 6, 8, 8, 8]) {
      w.add(_chunk(tsn, tsn - 1, 'x'));
    }
    final first = w.acknowledgement();
    expect(first.packet(1).length, 40);
    expect(_gaps(first), [(2, 2), (4, 4), (6, 6)]);
    expect(_duplicates(first), isEmpty);
    w.add(_chunk(1, 0, 'x'));
    w.add(_chunk(3, 2, 'x'));
    w.add(_chunk(2, 1, 'x'));
    w.add(_chunk(4, 3, 'x'));
    final second = w.acknowledgement();
    expect(_gaps(second), [(2, 2), (4, 4)]);
    expect(_duplicates(second), [2]);
    expect(second.packet(1).length, 40);
    expect(w.duplicateTsns, 4);
  });

  test(
    'Receive distance follows Pion limits and large skips preserve later gaps',
    () {
      final w = _Fixture(memory: 1024).window;
      w.add(_chunk(2048, 2, 'x'));
      w.add(_chunk(2049, 3, 'ignored'));
      expect(_gaps(w.acknowledgement()), [(2048, 2048)]);
      expect(w.droppedChunks, 1);
      w.forward(_skip(2047, [(0, 1, false)]));
      expect(w.cumulativeTsn, 2048);
      w.add(_chunk(2050, 4, 'y'));
      w.add(_chunk(2052, 6, 'z'));
      w.forward(_skip(2049, [(0, 3, false)]));
      expect(w.cumulativeTsn, 2050);
      expect(_gaps(w.acknowledgement()), [(2, 2)]);
      w.forward(_skip(0x70000000, [(0, 6, false)]));
      expect(w.cumulativeTsn, 0x70000000);
      expect(w.hasGaps, isFalse);
      expect(w.bufferedBytes, 0);
    },
  );

  test(
    'Application-held bytes close the window while holes can still be filled',
    () {
      final t = _Fixture(memory: 6, messageLimit: 6);
      final w = t.window;
      t.unread = 2;
      expect(w.add(_chunk(2, 1, 'abcd')), isTrue);
      expect(w.acknowledgement().fields.getUint32(4), 0);
      expect(w.add(_chunk(3, 2, 'tail')), isTrue);
      expect(w.droppedChunks, 1);
      expect(w.add(_chunk(1, 0, 'head')), isTrue);
      expect(w.cumulativeTsn, 2);
      expect(t.messages.map((m) => m.$2), ['head', 'abcd']);
      expect(w.receiverWindow, 4);
      t.unread = 6;
      w.add(_chunk(3, 2, 'probe'));
      expect(w.cumulativeTsn, 2);
      t.unread = 0;
      expect(w.add(_chunk(3, 2, 'probe')), isFalse);
      expect(w.add(_chunk(4, 3, 'ack', flags: _whole | _immediate)), isTrue);
      expect(w.receiverWindow, 6);
    },
  );

  test(
    'An invalid inbound stream is reported and acknowledged without delivery',
    () {
      final t = _Fixture(streams: 2);
      final w = t.window;
      expect(w.add(_chunk(1, 0, 'bad', id: 2)), isTrue);
      w.add(_chunk(1, 0, 'dup', id: 2));
      w.add(_chunk(2, 0, 'good', id: 1));
      expect(w.cumulativeTsn, 2);
      expect(w.duplicateTsns, 1);
      expect(t.invalid, [2]);
      expect(t.messages, [(1, 'good', 53, false)]);
    },
  );

  test('Stream delivery is independent of association TSN order', () {
    final t = _Fixture();
    t.window.add(_chunk(2, 1, 'wait'));
    t.window.add(_chunk(3, 0, 'other', id: 1));
    t.window.add(_chunk(4, 42, 'urgent', flags: _whole | _unordered));
    expect(t.window.cumulativeTsn, 0);
    expect(t.messages, [(1, 'other', 53, false), (0, 'urgent', 53, true)]);
    t.window.add(_chunk(1, 0, 'first'));
    expect(t.messages.map((m) => m.$2), ['other', 'urgent', 'first', 'wait']);
  });

  for (final unordered in [false, true]) {
    final u = unordered ? _unordered : 0;
    test(
      'DATA takes PPID from beginning across TSN wrap, unordered=$unordered',
      () {
        final t = _Fixture(first: 0xffffffff);
        final last = _chunk(0, 0, 'world', ppid: 51, flags: _end | u);
        t.window.add(last);
        t.window.add(last);
        expect(t.window.bufferedBytes, 5);
        last.bytes.fillRange(0, last.bytes.length, 0);
        t.window.add(_chunk(0xffffffff, 0, 'hello ', flags: _begin | u));
        expect(t.messages, [(0, 'hello world', 53, unordered)]);
        expect(t.window.receiverWindow, t.window.maxBufferSize);
      },
    );

    test(
      'I-DATA orders by FSN and ignores duplicate FSNs on new TSNs, unordered=$unordered',
      () {
        final t = _Fixture(interleaved: true);
        t.window.add(
          _chunk(4, 0, 'c', flags: _end | u, fsn: 2, interleaved: true),
        );
        t.window.add(
          _chunk(3, 0, 'dup', flags: _end | u, fsn: 2, interleaved: true),
        );
        t.window.add(
          _chunk(1, 0, 'a', flags: _begin | u, ppid: 51, interleaved: true),
        );
        expect(t.window.bufferedBytes, 2);
        t.window.add(_chunk(2, 0, 'b', flags: u, fsn: 1, interleaved: true));
        expect(t.window.cumulativeTsn, 4);
        expect(t.messages, [(0, 'abc', 51, unordered)]);
        expect(t.window.bufferedBytes, 0);
      },
    );

    test(
      'Entry limits count DATA fragments and I-DATA messages, unordered=$unordered',
      () {
        final data = _Fixture(descriptors: 1);
        data.window.add(_chunk(1, 0, 'a', flags: _begin | u));
        expect(
          () => data.window.add(_chunk(2, 0, 'b', flags: _end | u)),
          throwsFormatException,
        );
        expect(data.window.cumulativeTsn, 1);
        final inter = _Fixture(interleaved: true, descriptors: 1);
        inter.window.add(
          _chunk(1, 0, 'a', flags: _begin | u, interleaved: true),
        );
        expect(
          () => inter.window.add(
            _chunk(2, 1, 'b', flags: _begin | u, interleaved: true),
          ),
          throwsFormatException,
        );
        inter.window.add(
          _chunk(2, 0, 'c', flags: _end | u, fsn: 1, interleaved: true),
        );
        expect(inter.messages.single.$2, 'ac');
        expect(inter.window.bufferedBytes, 0);
      },
    );
  }

  test(
    'Unordered DATA joining a missing middle keeps adjacent messages distinct',
    () {
      final t = _Fixture();
      for (final tsn in [5, 4, 1, 2, 6, 3]) {
        final flags =
            _unordered |
            (tsn == 1 || tsn == 4
                ? _begin
                : tsn == 3 || tsn == 6
                ? _end
                : 0);
        t.window.add(_chunk(tsn, 0, '$tsn', flags: flags));
      }
      expect(t.messages.map((m) => m.$2), ['456', '123']);
      expect(t.window.bufferedBytes, 0);
    },
  );

  test('Repeated unordered I-DATA MID stays unique while unread', () {
    late final ReceiveWindow w;
    final queued = <Uint8List>[];
    w = ReceiveWindow(0, 1, (message) {
      w.retainMessage();
      queued.add(message.bytes);
    }, interleaving: true);
    for (var tsn = 1; tsn <= 3; tsn++) {
      w.add(
        _chunk(
          tsn,
          7,
          'message',
          flags: _whole | _unordered,
          interleaved: true,
        ),
      );
    }
    expect(queued, hasLength(1));
    expect(w.cumulativeTsn, 3);
    w.consumeMessage(0, queued.single);
    w.add(_chunk(4, 8, 'next', flags: _whole | _unordered, interleaved: true));
    expect(queued.map(String.fromCharCodes), ['message', 'next']);
  });

  test('Ordered and unordered I-DATA have independent MID spaces', () {
    final t = _Fixture(interleaved: true);
    t.window.add(_chunk(1, 0, 'a', flags: _begin, interleaved: true));
    t.window.add(
      _chunk(2, 0, 'x', flags: _begin | _unordered, interleaved: true),
    );
    t.window.add(_chunk(3, 1, 'c', interleaved: true));
    t.window.add(
      _chunk(4, 0, 'y', flags: _end | _unordered, fsn: 1, interleaved: true),
    );
    expect(t.messages, [(0, 'xy', 53, true)]);
    t.window.add(_chunk(5, 0, 'b', flags: _end, fsn: 1, interleaved: true));
    expect(t.messages, [
      (0, 'xy', 53, true),
      (0, 'ab', 53, false),
      (0, 'c', 53, false),
    ]);
    t.window.add(_chunk(6, 0, 'stale', interleaved: true));
    expect(t.messages, hasLength(3));
    expect(t.window.bufferedBytes, 0);
  });

  for (final interleaved in [false, true]) {
    test(
      'Accept backlog gates the first fragment and permits T3 retry, interleaved=$interleaved',
      () {
        final attempts = <int>[], messages = <String>[];
        var available = false;
        final w = ReceiveWindow(
          0,
          1,
          (message) => messages.add(String.fromCharCodes(message.bytes)),
          inboundStreams: 3,
          interleaving: interleaved,
          onNewStream: (id) {
            attempts.add(id);
            return available;
          },
        );
        w.openStream(2);
        w.forward(_skip(1, [(0, 0, false)], interleaved: interleaved));
        w.add(_chunk(2, 0, 'local', id: 2, interleaved: interleaved));
        expect(attempts, isEmpty);
        final last = _chunk(
          4,
          0,
          'b',
          id: 1,
          flags: _end,
          fsn: 1,
          interleaved: interleaved,
        );
        w.add(last);
        expect(attempts, [1]);
        expect(w.droppedChunks, 1);
        expect(w.bufferedBytes, 0);
        expect(w.cumulativeTsn, 2);
        expect(w.hasGaps, isFalse);
        available = true;
        w.add(last);
        expect(attempts, [1, 1]);
        expect(w.hasGaps, isTrue);
        expect(w.bufferedBytes, 1);
        w.add(
          _chunk(3, 0, 'a', id: 1, flags: _begin, interleaved: interleaved),
        );
        w.add(last);
        expect(messages, ['local', 'ab']);
        expect(attempts, [1, 1]);
        expect(w.cumulativeTsn, 4);
        w.resetStreams([1]);
        w.add(_chunk(5, 0, 'new', id: 1, interleaved: interleaved));
        expect(attempts, [1, 1, 1]);
        expect(messages.last, 'new');
      },
    );

    test(
      'Unread message descriptors are released only on consumption, interleaved=$interleaved',
      () {
        final unread = <Uint8List>[];
        late final ReceiveWindow w;
        w = ReceiveWindow(
          0,
          1,
          (message) {
            w.retainMessage();
            unread.add(message.bytes);
          },
          interleaving: interleaved,
          maxReassemblyQueueEntries: interleaved ? 1 : 2,
        );
        w.add(_chunk(1, 0, 'a', flags: _begin, interleaved: interleaved));
        w.add(_chunk(2, 0, 'b', flags: _end, fsn: 1, interleaved: interleaved));
        // Unordered messages use an independent queue.
        w.add(
          _chunk(
            3,
            0,
            'c',
            flags: _unordered | _whole,
            interleaved: interleaved,
          ),
        );
        final next = _chunk(4, 1, 'd', interleaved: interleaved);
        w.consumeMessage(0, unread[1]);
        expect(() => w.add(next), throwsFormatException);
        w.consumeMessage(0, unread[0]);
        w.add(next);
        expect(unread.map(String.fromCharCodes), ['ab', 'c', 'd']);

        w.resetStreams([0]);
        w.add(
          _chunk(
            5,
            0,
            'e',
            flags: _begin | _unordered,
            interleaved: interleaved,
          ),
        );
        w.add(
          _chunk(
            6,
            0,
            'f',
            flags: _end | _unordered,
            fsn: 1,
            interleaved: interleaved,
          ),
        );
        final last = _chunk(
          7,
          1,
          'g',
          flags: _unordered | _whole,
          interleaved: interleaved,
        );
        w.consumeMessage(0, unread[2]);
        expect(() => w.add(last), throwsFormatException);
        w.consumeMessage(0, unread[3]);
        w.add(last);
        expect(unread.map(String.fromCharCodes), ['ab', 'c', 'd', 'ef', 'g']);
      },
    );

    test(
      'Forwarding before DATA and repeating after reset, interleaved=$interleaved',
      () {
        final t = _Fixture(interleaved: interleaved);
        final w = t.window;
        w.forward(_skip(5, [(1, 1, false)], interleaved: interleaved));
        expect(t.messages, isEmpty);
        w.add(_chunk(6, 2, 'created', id: 1, interleaved: interleaved));
        w.resetStreams([1]);
        w.forward(
          _skip(7, [(1, 1, false), (2, 1, false)], interleaved: interleaved),
        );
        w.add(_chunk(8, 0, 'reset', id: 1, interleaved: interleaved));
        w.add(_chunk(9, 2, 'new', id: 2, interleaved: interleaved));
        w.forward(_skip(10, [(1, 1, false)], interleaved: interleaved));
        w.add(_chunk(11, 2, 'reopened', id: 1, interleaved: interleaved));
        expect(t.messages.map((m) => m.$2), [
          'created',
          'reset',
          'new',
          'reopened',
        ]);
        w.add(
          _chunk(
            12,
            3,
            'partial',
            id: 1,
            flags: _begin,
            interleaved: interleaved,
          ),
        );
        w.add(
          _chunk(
            13,
            3,
            'partial',
            id: 2,
            flags: _begin,
            interleaved: interleaved,
          ),
        );
        expect(w.bufferedBytes, 14);
        w.resetStreams([]);
        expect(w.bufferedBytes, 0);
        w.add(_chunk(14, 0, 'fresh', id: 2, interleaved: interleaved));
        expect(t.messages.last.$2, 'fresh');
      },
    );

    test(
      'Forwarding releases complete messages and discards abandoned fragments, interleaved=$interleaved',
      () {
        final t = _Fixture(interleaved: interleaved);
        final w = t.window;
        w.add(_chunk(1, 0, 'a', flags: _begin, interleaved: interleaved));
        w.add(_chunk(3, 1, 'b', interleaved: interleaved));
        w.add(_chunk(4, 2, 'c', flags: _begin, interleaved: interleaved));
        w.add(_chunk(6, 3, 'd', interleaved: interleaved));
        w.add(_chunk(7, 4, 'e', interleaved: interleaved));
        expect(t.messages, isEmpty);
        w.forward(
          _skip(5, [(0, 2, false), (0, 0, false)], interleaved: interleaved),
        );
        expect(t.messages.map((m) => m.$2), ['b', 'd', 'e']);
        expect(w.bufferedBytes, 0);
        expect(w.cumulativeTsn, 7);
        w.forward(_skip(7, [(0, 5, false)], interleaved: interleaved));
        w.forward(_skip(4, [(0, 6, false)], interleaved: interleaved));
        w.add(_chunk(8, 5, 'f', interleaved: interleaved));
        expect(t.messages.last.$2, 'f');
      },
    );

    test(
      'Forwarding handles ordered sequence wrap, interleaved=$interleaved',
      () {
        final t = _Fixture(interleaved: interleaved);
        final half = interleaved ? 0x80000000 : 0x8000;
        final last = 2 * half - 1;
        final w = t.window;
        w.forward(_skip(1, [(0, half - 1, false)], interleaved: interleaved));
        w.forward(_skip(2, [(0, last - 1, false)], interleaved: interleaved));
        w.add(_chunk(4, 0, 'after', interleaved: interleaved));
        expect(t.messages, isEmpty);
        w.add(_chunk(3, last, 'before', interleaved: interleaved));
        expect(t.messages.map((m) => m.$2), ['before', 'after']);
      },
    );

    test(
      'Seeded fragmented traffic across streams and TSN wrap, interleaved=$interleaved',
      () {
        final rng = Random(711);
        const first = 0xffffff00;
        final t = _Fixture(first: first, interleaved: interleaved);
        final packets = <Chunk>[];
        final expected = List.generate(4, (_) => <String>[]);
        final urgent = <String>{};
        final counters = List.filled(4, 0);
        for (var round = 0; round < 100; round++) {
          final jobs = <(int, int, bool, String)>[];
          for (var id = 0; id < 4; id++) {
            final unordered = rng.nextBool();
            final seq = unordered ? counters[id]++ : expected[id].length;
            final value = '$round$id!';
            if (unordered) {
              urgent.add(value);
            } else {
              expected[id].add(value);
            }
            jobs.add((id, seq, unordered, value));
          }
          for (var index = 0; index < 12; index++) {
            final fragment = interleaved ? index ~/ 4 : index % 3;
            final (id, seq, unordered, value) =
                jobs[interleaved ? index % 4 : index ~/ 3];
            final flags =
                (unordered ? _unordered : 0) |
                (fragment == 0
                    ? _begin
                    : fragment == 2
                    ? _end
                    : 0);
            final part = fragment == 2 ? value.substring(2) : value[fragment];
            packets.add(
              _chunk(
                first + packets.length,
                seq,
                part,
                id: id,
                fsn: fragment,
                flags: flags,
                interleaved: interleaved,
              ),
            );
          }
        }
        packets.shuffle(rng);
        for (final chunk in packets) {
          t.window.add(chunk);
          if (rng.nextInt(5) == 0) t.window.add(chunk);
        }
        expect(
          t.window.cumulativeTsn,
          (first + packets.length - 1).toUnsigned(32),
        );
        expect(t.window.bufferedBytes, 0);
        expect(t.window.hasGaps, isFalse);
        expect(t.messages, hasLength(400));
        for (var id = 0; id < 4; id++) {
          expect(
            t.messages.where((m) => m.$1 == id && !m.$4).map((m) => m.$2),
            expected[id],
          );
        }
        expect(t.messages.where((m) => m.$4).map((m) => m.$2).toSet(), urgent);
      },
    );
  }

  test(
    'Classic FORWARD-TSN releases skipped unordered fragments on every stream',
    () {
      final t = _Fixture();
      t.window.add(_chunk(1, 0, 'a', flags: _unordered | _begin));
      t.window.add(_chunk(3, 0, 'b', id: 1, flags: _unordered | _begin));
      t.window.add(_chunk(5, 0, 'c', id: 2, flags: _unordered | _begin));
      t.window.forward(_skip(4, []));
      expect(t.window.bufferedBytes, 1);
      t.window.add(_chunk(6, 0, 'd', id: 2, flags: _unordered | _end));
      expect(t.messages, [(2, 'cd', 53, true)]);
    },
  );

  test(
    'I-FORWARD-TSN applies each unordered skip only to its own stream and mode',
    () {
      final t = _Fixture(interleaved: true);
      final w = t.window;
      w.add(_chunk(1, 0, 'a', flags: _unordered | _begin, interleaved: true));
      w.add(_chunk(2, 0, 'b', flags: _begin, interleaved: true));
      w.add(
        _chunk(3, 0, 'c', id: 1, flags: _unordered | _begin, interleaved: true),
      );
      w.forward(_skip(4, [(0, 0, true)], interleaved: true));
      expect(w.bufferedBytes, 2);
      w.add(_chunk(5, 0, 'd', flags: _end, fsn: 1, interleaved: true));
      w.add(
        _chunk(
          6,
          0,
          'e',
          id: 1,
          flags: _unordered | _end,
          fsn: 1,
          interleaved: true,
        ),
      );
      expect(t.messages, [(0, 'bd', 53, false), (1, 'ce', 53, true)]);
      expect(w.bufferedBytes, 0);
    },
  );

  test('Invalid wire shapes and excessive fragments leave cumulative ACK unchanged', () {
    final t = _Fixture(interleaved: true, messageLimit: 3);
    final w = t.window;
    for (final packet in [
      _chunk(1, 0, 'a'),
      _chunk(1, 0, '', interleaved: true),
      _chunk(1, 0, 'too large', interleaved: true),
      _chunk(1, 0, 'a', flags: _end, fsn: 0, interleaved: true),
      _chunk(1, 0, 'a', flags: _end, fsn: 3, interleaved: true),
    ]) {
      expect(() => w.add(packet), throwsFormatException);
    }
    for (final packet in [
      _skip(2, []),
      Chunk(Chunk.iForwardTsn, 3),
      Chunk(Chunk.iForwardTsn, 8),
    ]) {
      expect(() => w.forward(packet), throwsFormatException);
    }
    expect(w.cumulativeTsn, 0);
    w.add(_chunk(1, 0, 'ab', flags: _begin, interleaved: true));
    expect(
      () => w.add(_chunk(2, 0, 'cd', flags: _end, fsn: 1, interleaved: true)),
      throwsFormatException,
    );
    expect(w.cumulativeTsn, 1);
    expect(w.bufferedBytes, 2);
    w.add(_chunk(2, 0, 'c', flags: _end, fsn: 1, interleaved: true));
    expect(t.messages.single.$2, 'abc');
    w.close();
    expect(w.add(_chunk(3, 1, 'd', interleaved: true)), isFalse);
    expect(w.bufferedBytes, 0);
  });

  test(
    'Reentrant delivery enqueues data after messages already made readable',
    () {
      late ReceiveWindow w;
      final messages = <String>[];
      w = ReceiveWindow(0, 1, (payload) {
        messages.add(String.fromCharCodes(payload.bytes));
        if (messages.length == 1) w.add(_chunk(3, 2, 'c'));
      });
      w.add(_chunk(2, 1, 'b'));
      w.add(_chunk(1, 0, 'a'));
      expect(messages, ['a', 'b', 'c']);
      expect(w.bufferedBytes, 0);
    },
  );
}
