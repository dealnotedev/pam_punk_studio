import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/sctp.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:test/test.dart';

const _messageSize = 16 * 1024;
const _streamSize = 32 * _messageSize;
const _t3Only = SctpSenderOptions(
  initialRto: Duration(milliseconds: 100),
  minRto: Duration(milliseconds: 40),
  maxRto: Duration(milliseconds: 400),
  rack: false,
);

Uint8List _payload(int stream) {
  final random = Random(42 + stream);
  final bytes = Uint8List(_streamSize);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = random.nextInt(256);
  }
  return bytes;
}

Future<void> _send(SctpStream stream, Uint8List bytes) async {
  for (var i = 0; i < bytes.length; i += _messageSize) {
    final message = Uint8List.sublistView(bytes, i, i + _messageSize);
    await stream.write(message, ppid: 53);
  }
}

Future<void> _receive(SctpStream stream, Uint8List expected) async {
  final received = BytesBuilder(copy: false);
  while (received.length < expected.length) {
    final message = (await stream.read())!;
    expect(message.ppid, 53);
    expect(message.unordered, isFalse);
    expect(message.bytes, hasLength(_messageSize));
    received.add(message.bytes);
  }
  expect(sha256.convert(received.takeBytes()), sha256.convert(expected));
}

/// Impair specific first transmissions, independent of the random initial
/// TSN. Leave control traffic intact and allow every retransmission through.
final class _Path {
  late final SctpAssociation sender, receiver;
  final errors = <Object>[];
  final firstSack = Completer<void>();
  final _seen = <int>{};
  final types = <int>{};
  int losses = 0, reordered = 0, copies = 0;
  int sacks = 0, lostSacks = 0, gapSacks = 0;
  Uint8List? _held;

  Future<void> connect(SctpConfig config) async {
    sender = SctpAssociation(
      transmit: forward,
      config: config,
      onError: errors.add,
    );
    receiver = SctpAssociation(
      transmit: reverse,
      config: config,
      onError: errors.add,
    );
    addTearDown(sender.close);
    addTearDown(receiver.close);
    sender.start();
    receiver.start();
    await Future.wait([sender.connected, receiver.connected]);
  }

  void forward(Uint8List packet) {
    final type = packet[12];
    if (type == Chunk.data || type == Chunk.iData) {
      types.add(type);
      final tsn = ByteData.sublistView(packet).getUint32(16);
      if (_seen.add(tsn)) {
        final n = _seen.length;
        if (n % 79 == 7) {
          losses++;
          return;
        }
        if (n % 19 == 0 && _held == null) {
          _held = packet;
          // Avoid stalling if this is the final packet in a flight.
          Timer.run(() {
            if (identical(_held, packet)) _release();
          });
          return;
        }
        if (n % 31 == 0) {
          copies++;
          scheduleMicrotask(() => receiver.receive(packet));
        }
      }
    }
    scheduleMicrotask(() => receiver.receive(packet));
    if (_held != null) {
      reordered++;
      _release();
    }
  }

  void _release() {
    final packet = _held!;
    _held = null;
    scheduleMicrotask(() => receiver.receive(packet));
  }

  void reverse(Uint8List packet) {
    if (packet[12] == Chunk.sack) {
      sacks++;
      if (ByteData.sublistView(packet).getUint16(24) > 0) gapSacks++;
      if (sacks % 41 == 0) {
        lostSacks++;
        return;
      }
      if (!firstSack.isCompleted) firstSack.complete();
    }
    scheduleMicrotask(() => sender.receive(packet));
  }
}

void main() {
  for (final interleaving in [false, true]) {
    final mode = interleaving ? 'I-DATA' : 'DATA';
    test(
      '$mode reads queued unordered messages before ordered messages',
      () async {
        final path = _Path();
        await path.connect(
          SctpConfig(
            enableInterleaving: interleaving,
            maxReassemblyQueueEntries: 2,
            ackMode: SctpAckMode.immediate,
          ),
        );
        final a = path.sender, b = path.receiver;
        final outgoing = a.openStream(0);
        final incoming = b.acceptStream();
        for (var i = 0; i < 4; i++) {
          outgoing.setReliabilityParams(unordered: i.isOdd);
          await outgoing.write(Uint8List.fromList([i]), ppid: 53);
        }
        await Future<void>.delayed(Duration.zero);
        expect(b.stats.bufferedBytes, 4);
        final stream = await incoming;
        for (final i in [1, 3, 0, 2]) {
          final message = (await stream.read())!;
          expect(message.unordered, i.isOdd);
          expect(message.bytes, [i]);
        }
        expect(b.stats.bufferedBytes, 0);
        await a.shutdown();
        await b.done;
        expect(path.errors, isEmpty);
      },
    );

    test(
      'A full accept backlog defers $mode stream creation until retry',
      () async {
        final path = _Path();
        await path.connect(
          SctpConfig(
            enableInterleaving: interleaving,
            acceptBacklog: 1,
            ackMode: SctpAckMode.immediate,
            sender: _t3Only,
          ),
        );
        final a = path.sender, b = path.receiver;
        await a.openStream(0).write(Uint8List.fromList([1]), ppid: 53);
        await a.openStream(1).write(Uint8List.fromList([2]), ppid: 53);
        await Future<void>.delayed(Duration.zero);
        expect(b.stats.droppedChunks, greaterThan(0));
        expect(b.stats.bufferedBytes, 1);
        for (final id in [0, 1]) {
          final stream = await b.acceptStream();
          expect(stream.id, id);
          expect((await stream.read())!.bytes, [id + 1]);
        }
        await a.shutdown();
        await b.done;
        expect(a.stats.sender!.t3Timeouts, greaterThan(0));
        expect(b.stats.bufferedBytes, 0);
        expect(path.errors, isEmpty);
      },
    );

    test(
      'Reading reopens a full $mode window and recovers a lost probe',
      () async {
        final path = _Path();
        final config = SctpConfig(
          enableInterleaving: interleaving,
          maxReceiveBufferSize: 2048,
          maxReassemblyQueueEntries: interleaving ? 1 : 2,
          ackMode: SctpAckMode.immediate,
          sender: _t3Only,
        );
        await path.connect(config);
        final a = path.sender, b = path.receiver;
        final outgoing = a.openStream(0);
        await outgoing.write(Uint8List(2048), ppid: 53);
        final incoming = await b.acceptStream();
        // Flush in-flight microtasks, keeping the whole message unread.
        await Future<void>.delayed(Duration.zero);
        expect(b.stats.receiverWindow, 0);
        expect(b.stats.bufferedBytes, 2048);
        expect(a.stats.sender!.rwnd, 0);
        await outgoing.write(Uint8List.fromList([99]), ppid: 53);
        await Future<void>.delayed(Duration.zero);
        expect(b.stats.droppedChunks, greaterThan(0));
        expect((await incoming.read())!.bytes, hasLength(2048));
        expect(b.stats.receiverWindow, 2048);
        expect((await incoming.read())!.bytes, [99]);
        await a.shutdown();
        await b.done;
        expect(a.stats.sender!.retransmissions, greaterThan(0));
        expect(b.stats.bufferedBytes, 0);
        expect(path.errors, isEmpty);
      },
    );

    test('1 MiB across two streams over a lossy $mode path', () async {
      final path = _Path();
      final config = SctpConfig(
        enableInterleaving: interleaving,
        maxReceiveBufferSize: 128 * 1024,
        ackDelay: const Duration(milliseconds: 5),
        sender: const SctpSenderOptions(
          initialRto: Duration(milliseconds: 100),
          minRto: Duration(milliseconds: 40),
          maxRto: Duration(milliseconds: 400),
          rackDelayedAck: Duration(milliseconds: 5),
          maxBufferedBytes: 128 * 1024,
        ),
      );
      await path.connect(config);
      final a = path.sender, b = path.receiver;
      expect(a.metadata!.interleaving, interleaving);
      expect(b.metadata!.interleaving, interleaving);

      // One isolated packet exercises the delayed ACK timer deterministically.
      final left = a.openStream(0);
      await left.write(Uint8List.fromList([42]), ppid: 53);
      final incoming = await b.acceptStream();
      expect(incoming.id, 0);
      expect((await incoming.read())!.bytes, [42]);
      await path.firstSack.future;
      expect(b.stats.ackTimeouts, 1);

      final right = a.openStream(2);
      final first = _payload(left.id), second = _payload(right.id);
      await Future.wait([
        _receive(incoming, first),
        b.acceptStream().then((stream) {
          expect(stream.id, 2);
          return _receive(stream, second);
        }),
        _send(left, first),
        _send(right, second),
      ], eagerError: true);

      await a.shutdown();
      await b.done;
      expect(path.errors, isEmpty);
      expect(a.isClosed && b.isClosed, isTrue);
      expect(path.types, {interleaving ? Chunk.iData : Chunk.data});
      expect(path.losses, greaterThan(0));
      expect(path.lostSacks, greaterThan(0));
      expect(path.reordered, greaterThan(0));
      expect(path.copies, greaterThan(0));
      expect(path.gapSacks, greaterThan(0));
      final tx = a.stats.sender!;
      expect(tx.retransmissions, greaterThanOrEqualTo(path.losses));
      expect(tx.abandonedMessages, 0);
      expect(tx.outstandingBytes, 0);
      expect(tx.bufferedAmount, 0);
      expect(a.stats.sacksReceived, path.sacks - path.lostSacks);
      final rx = b.stats;
      expect(rx.sacksSent, path.sacks);
      expect(rx.duplicateTsns, greaterThanOrEqualTo(path.copies));
      expect(rx.bufferedBytes, 0, reason: 'No duplicate or partial messages');
      expect(rx.receiverWindow, config.maxReceiveBufferSize);
      expect(rx.invalidPackets, 0);
      expect(
        rx.packetsReceived,
        a.stats.packetsSent - path.losses + path.copies,
      );
    });
  }
}
