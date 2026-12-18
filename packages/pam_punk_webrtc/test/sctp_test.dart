// INIT vector from pion/sctp packet_test.go, TestPacketUnmarshal.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:pam_punk_webrtc/src/sctp/association.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:pam_punk_webrtc/src/sctp/receive_window.dart';
import 'package:pam_punk_webrtc/src/sctp/send_window.dart';
import 'package:test/test.dart';

final class _Peer {
  final outbound = Queue<Uint8List>();
  final messages = <SctpPayload>[];
  final errors = <Object>[];
  int opens = 0;
  Object? transmitError;
  late final sctp = SctpAssociation(
    transmit: (packet) {
      if (transmitError case final error?) throw error;
      outbound.add(packet);
    },
    onConnected: () => opens++,
    onMessage: messages.add,
    onError: errors.add,
    streamId: 0,
  );

  void deliverTo(_Peer other) => other.sctp.receive(outbound.removeFirst());
}

void main() {
  late _Peer a, b;
  setUp(() {
    a = _Peer();
    b = _Peer();
  });
  tearDown(() {
    a.sctp.close();
    b.sctp.close();
  });

  void pump() {
    var budget = 1000;
    while (a.outbound.isNotEmpty || b.outbound.isNotEmpty) {
      if (--budget == 0) fail('SCTP packets did not settle');
      if (a.outbound.isNotEmpty) a.deliverTo(b);
      if (b.outbound.isNotEmpty) b.deliverTo(a);
    }
    expect(a.errors, isEmpty);
    expect(b.errors, isEmpty);
  }

  void open() {
    a.sctp.start();
    b.sctp.start();
    pump();
    expect(a.opens, 1);
    expect(b.opens, 1);
  }

  test('parses and reproduces a padded Pion INIT with CRC-32C', () {
    // The fixture exercises non-aligned parameter lengths and chunk padding.
    const hex =
        '138813880000000081469dfc0100005655b964a500020000'
        '04000800e86d1030c000000480080009c00fc18082000000'
        '800200249febbb5c50c9bf759cb12c574fa45a51ba601778'
        '27945c31e65d5b0947e2220680040006000100008003000680c10000';
    final bytes = Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
    final init = Chunk.parse(bytes, 1).single;
    expect(init.type, Chunk.init);
    expect(init.packet(0), bytes);
    bytes[30] ^= 1;
    expect(Chunk.parse(bytes, 1), isEmpty);
    expect(Chunk.parse(bytes.sublist(0, 15), 1), isEmpty);
  });

  test(
    'validates the state cookie and handles a lost INIT and a duplicate ECHO',
    () {
      a.sctp.start();
      b.sctp.start();
      a.outbound.clear();
      b.deliverTo(a);
      a.deliverTo(b);
      final echo = b.outbound.single;
      final tag = ByteData.sublistView(echo).getUint32(4);
      final corrupt = Chunk.parse(Uint8List.fromList(echo), tag).single;
      corrupt.bytes[0] ^= 1;
      a.sctp.receive(corrupt.packet(tag));
      expect(a.opens, 0);
      expect(a.outbound, isEmpty);
      b.outbound.add(echo);
      pump();
      expect(a.opens, 1);
      expect(b.opens, 1);
    },
  );

  test(
    'simultaneous open sends both ways and rejects stale tags and duplicates',
    () async {
      open();
      await a.sctp.send(const TextMessage('hello').toSctp());
      await b.sctp.send(BinaryMessage(Uint8List(0)).toSctp());
      final packet = a.outbound.single;
      final tag = ByteData.sublistView(packet).getUint32(4);
      b.sctp.receive(Chunk.parse(packet, tag).single.packet(tag ^ 1));
      expect(b.outbound, hasLength(1));
      expect(b.messages, isEmpty);
      a.outbound.add(packet);
      pump();
      expect(
        (DataChannelMessage.fromSctp(b.messages.single) as TextMessage).text,
        'hello',
      );
      expect(
        (DataChannelMessage.fromSctp(a.messages.single) as BinaryMessage).bytes,
        isEmpty,
      );
    },
  );

  test(
    'reassembles 16 KiB after loss, fast retransmit and reordering',
    () async {
      open();
      final bytes = Uint8List.fromList(List.generate(16384, (i) => i));
      await a.sctp.send((ppid: 53, bytes: bytes));
      expect(a.outbound, hasLength(4));
      final lost = a.outbound.removeFirst();
      expect(lost.length, sctpMtu);
      b.sctp.receive(a.outbound.removeLast());
      a.deliverTo(b);
      a.deliverTo(b);
      expect(b.messages, isEmpty);
      for (var i = 0; i < 3; i++) {
        b.deliverTo(a);
      }
      expect(a.outbound.single, lost);
      pump();
      expect(b.messages.single.bytes, bytes);
      expect(b.messages.single.ppid, 53);
    },
  );

  test('a lost final SACK triggers a timer and delivers only once', () async {
    open();
    await a.sctp.send(const TextMessage('last').toSctp());
    final first = a.outbound.single;
    a.deliverTo(b);
    b.outbound.clear();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(a.outbound.first, first);
    pump();
    expect(b.messages, hasLength(1));
  });

  test('queue backpressure clears on ACK and fails on close', () async {
    open();
    final payload = (
      ppid: 53,
      bytes: Uint8List(SctpAssociation.maxMessageSize),
    );
    await expectLater(
      a.sctp.send((ppid: 53, bytes: Uint8List(16385))),
      throwsArgumentError,
    );
    for (var i = 0; i < 7; i++) {
      await a.sctp.send(payload);
    }
    final ready = a.sctp.send(payload);
    await expectLater(a.sctp.send(payload), throwsStateError);
    pump();
    await ready;
    expect(b.messages, hasLength(8));
    for (var i = 0; i < 7; i++) {
      await a.sctp.send(payload);
    }
    final closed = expectLater(a.sctp.send(payload), throwsStateError);
    a.sctp.close();
    await closed;
    await expectLater(a.sctp.send(payload), throwsStateError);
  });

  test('a synchronous transport failure fails the initiating send', () async {
    open();
    final failure = StateError('DTLS transport closed');
    a.transmitError = failure;
    final payload = const TextMessage('failed write').toSctp();
    await expectLater(a.sctp.send(payload), throwsA(same(failure)));
    expect(a.errors.single, same(failure));
    expect(a.outbound, isEmpty);
    await expectLater(a.sctp.send(payload), throwsStateError);
  });

  test(
    'ignores impossible SACKs and honors zero credit across TSN wraparound',
    () async {
      final sent = <Chunk>[];
      final sender = SendWindow(
        0,
        0xffffffff,
        4096,
        sent.add,
        (e) => fail('$e'),
      );
      addTearDown(sender.close);
      final payload = const TextMessage('a').toSctp();
      await sender.send(payload);
      expect(sent.single.fields.getUint32(0), 0xffffffff);
      final sack = Chunk(Chunk.sack, 12);
      sack.fields.setUint32(0, 0xffffffff);
      sender.acknowledge(sack);
      await sender.send(payload);
      expect(sent, hasLength(1));
      sack.fields
        ..setUint32(0, 0)
        ..setUint32(4, 4096);
      sender.acknowledge(sack);
      expect(sent, hasLength(1));
      sack.fields.setUint32(0, 0xffffffff);
      sender.acknowledge(sack);
      expect(sent.last.fields.getUint32(0), 0);
      expect(sent.last.fields.getUint16(6), 1);
    },
  );

  test('receives across both TSN and stream sequence wraparound', () {
    var delivered = 0;
    final window = ReceiveWindow(0, 0xffffffff, (_) => delivered++);
    final chunk = Chunk(Chunk.data, 13, 3);
    for (var i = 0; i <= 65536; i++) {
      chunk.fields
        ..setUint32(0, (i - 1).toUnsigned(32))
        ..setUint16(6, i.toUnsigned(16))
        ..setUint32(8, 53);
      window.add(chunk);
    }
    expect(delivered, 65537);
    expect(window.acknowledgement().fields.getUint32(0), 65535);
  });

  test('rejects invalid fragments and oversized reassembly', () {
    final window = ReceiveWindow(0, 1, (_) => fail('unexpected delivery'));
    final missingStart = Chunk(Chunk.data, 13, 1)..fields.setUint32(0, 1);
    expect(() => window.add(missingStart), throwsFormatException);
    window.add(Chunk(Chunk.data, 12 + 8192, 2)..fields.setUint32(0, 1));
    final tooLong = Chunk(Chunk.data, 12 + 8193, 1)..fields.setUint32(0, 2);
    expect(() => window.add(tooLong), throwsFormatException);
  });
}
