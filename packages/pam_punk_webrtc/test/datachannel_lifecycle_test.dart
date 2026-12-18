import 'dart:async';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/datachannel.dart';
import 'package:pam_punk_webrtc/sctp.dart';
import 'package:test/test.dart';

const _negotiated = DataChannelConfig(negotiated: true);
const _limit = Duration(seconds: 2);

Uint8List _bytes(int value) => Uint8List.fromList([value]);

/// SNAP removes the association handshake so each test can drive one DCEP
/// transition or SCTP reset against a raw peer independently of the other.
final class _Pair {
  _Pair({SctpSenderOptions sender = const SctpSenderOptions()}) {
    a = SctpAssociation(
      config: SctpConfig(ackMode: SctpAckMode.immediate, sender: sender),
      transmit: (packet) {
        if (sendFailure case final error?) throw error;
        b.receive(packet);
      },
    );
    b = SctpAssociation(
      config: SctpConfig(ackMode: SctpAckMode.immediate),
      transmit: (packet) {
        if (holdReplies) {
          replies.add(packet);
        } else {
          a.receive(packet);
        }
      },
    );
    addTearDown(() {
      a.close();
      b.close();
    });
    final token = a.localInit;
    a.start(remoteInit: b.localInit);
    b.start(remoteInit: token);
    remote = b.openStream(0, defaultPayloadType: 53);
  }
  late final SctpAssociation a, b;
  late final SctpStream remote;
  final replies = <Uint8List>[];
  bool holdReplies = false;
  Object? sendFailure;

  Future<RtcDataChannel> channel({int? queueLimit, int? receiveLimit}) =>
      RtcDataChannel.dial(
        a,
        0,
        _negotiated,
        queueLimit: queueLimit,
        receiveLimit: receiveLimit,
        strict: true,
      );

  Future<void> checkOtherStream() async {
    final second = await RtcDataChannel.dial(a, 1, _negotiated);
    await second.sendText('ok');
    final reader = await b.acceptStream().timeout(_limit);
    expect(reader.id, 1);
    expect((await reader.read())?.bytes, 'ok'.codeUnits);
  }
}

void main() {
  group('DataChannel opening', () {
    test('Control packets never satisfy a pending application read', () async {
      final p = _Pair();
      const config = DataChannelConfig(
        label: 'control',
        channelType: DataChannelType.partialReliableRexmitUnordered,
        reliabilityParameter: 7,
      );
      final channel = await RtcDataChannel.dial(p.a, 0, config);
      expect(channel.state, DataChannelState.connecting);
      final open = (await p.remote.read())!;
      expect(open.ppid, 50);
      expect(open.unordered, isFalse);
      final stream = p.a.openStream(0);
      final errors = <FormatException>[];
      var opens = 0;
      channel.onControlError = errors.add;
      channel.onOpen = () => opens++;
      final pending = channel.readDataChannel();
      await channel.write(_bytes(1));
      expect((await p.remote.read())!.unordered, isFalse);
      expect(stream.maxRetransmits, isNull);
      await p.remote.write(_bytes(0xff), ppid: 50);
      await p.remote.write(open.bytes, ppid: 50);
      expect(channel.state, DataChannelState.connecting);
      await p.remote.write(_bytes(2), ppid: 50);
      await channel.opened.timeout(_limit);
      await p.remote.write(const DcepAck().encode(), ppid: 50);
      await p.remote.write(_bytes(42));
      expect((await pending)!.bytes, [42]);
      expect(errors, hasLength(2));
      expect(opens, 1);
      expect(channel.state, DataChannelState.open);
      expect(stream.maxRetransmits, 7);
      await channel.write(_bytes(2));
      expect((await p.remote.read())!.unordered, isTrue);
      expect(channel.messagesSent, 2);
      expect(channel.messagesReceived, 1);
    });

    test(
      'Closing before ACK rejects opened and awaits the reverse reset',
      () async {
        final p = _Pair();
        final channel = await RtcDataChannel.dial(
          p.a,
          0,
          const DataChannelConfig(),
        );
        expect((await p.remote.read())!.ppid, 50);
        final opened = expectLater(channel.opened, throwsStateError);
        final close = channel.close();
        expect(channel.close(), same(close));
        await close.timeout(_limit);
        await opened;
        expect(await p.remote.read(), isNull);
        expect(channel.state, DataChannelState.closing);
        await expectLater(channel.sendText('late'), throwsStateError);
        await p.remote.close();
        await channel.done.timeout(_limit);
        expect(channel.state, DataChannelState.closed);
        await channel.close();
      },
    );

    test(
      'Aborting during OPEN fails pending operations with the SCTP cause',
      () async {
        final p = _Pair();
        final channel = await RtcDataChannel.dial(
          p.a,
          0,
          const DataChannelConfig(),
        );
        final cause = throwsA(
          isA<SctpError>().having((e) => e.code, 'code', 12),
        );
        final pending = [
          expectLater(channel.opened, cause),
          expectLater(channel.read(), cause),
          expectLater(channel.done, cause),
        ];
        p.b.abort('gone');
        await Future.wait(pending).timeout(_limit);
        expect(channel.state, DataChannelState.closed);
      },
    );

    test('Late negotiated open adopts a queued inbound stream once', () async {
      final p = _Pair();
      final unrelated = await _Pair().channel();
      // A remote negotiated channel can send before the local application
      // has opened its matching stream. No DCEP packet is expected here.
      await p.remote.write(_bytes(17));
      final channel = await p.channel();
      final adopted = await RtcDataChannel.accept(
        p.a,
        existingChannels: [unrelated, channel],
      ).timeout(_limit);
      expect(adopted, same(channel));
      expect(await adopted.read(), [17]);
      expect(unrelated.messagesReceived, 0);
      expect(p.remote.pendingMessages, 0);

      // The next acceptance must see a new stream, not another notification
      // for the negotiated one.
      final other = p.b.openStream(2);
      await other.write(
        const DcepOpen(DataChannelConfig(label: 'second')).encode(),
        ppid: 50,
      );
      final incoming = await RtcDataChannel.accept(
        p.a,
        existingChannels: [channel],
      ).timeout(_limit);
      expect(incoming.id, 2);
      expect(incoming.config.label, 'second');
      expect((await other.read())!.ppid, 50);
    });

    test('A closed channel cannot claim its former ID on reuse', () async {
      final p = _Pair();
      final old = await p.channel();
      await p.remote.close();
      await old.done.timeout(_limit);
      final fresh = p.b.openStream(0);
      await fresh.write(
        const DcepOpen(DataChannelConfig(label: 'new')).encode(),
        ppid: 50,
      );
      final next = await RtcDataChannel.accept(
        p.a,
        existingChannels: [old],
      ).timeout(_limit);
      expect(next.id, old.id);
      expect(next, isNot(same(old)));
      expect(next.config.label, 'new');
      expect((await fresh.read())!.ppid, 50);
    });

    test('A missing OPEN expires without closing the association', () async {
      final p = _Pair();
      final stream = p.a.openStream(0);
      await expectLater(
        RtcDataChannel.server(
          stream,
          openTimeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(await p.remote.read().timeout(_limit), isNull);
      await p.checkOtherStream();
    });

    for (final ppid in [53, 50]) {
      test('The server rejects PPID $ppid without a valid OPEN', () async {
        final p = _Pair();
        await p.remote.write(_bytes(2), ppid: ppid);
        await expectLater(RtcDataChannel.accept(p.a), throwsFormatException);
        expect(await p.remote.read().timeout(_limit), isNull);
        await p.checkOtherStream();
      });
    }

    test(
      'The initiating DCEP write reports synchronous transport failure',
      () async {
        final p = _Pair();
        final reason = StateError('Transport unavailable');
        p.sendFailure = reason;
        await expectLater(
          RtcDataChannel.client(p.a.openStream(0), const DataChannelConfig()),
          throwsA(same(reason)),
        );
        expect(p.a.isClosed, isTrue);
      },
    );
  });

  group('DataChannel flow control', () {
    test('Moving a deadline interrupts one read and allows a retry', () async {
      final p = _Pair();
      final channel = await p.channel();
      channel.setDeadline(DateTime.now().add(const Duration(minutes: 1)));
      final pending = channel.read();
      await expectLater(channel.readDataChannel(), throwsStateError);
      channel.setReadDeadline(DateTime.now());
      await expectLater(pending, throwsA(isA<TimeoutException>()));
      channel.setDeadline(null);
      final message = channel.read();
      await p.remote.write(_bytes(3));
      expect(await message, [3]);
      expect(channel.messagesReceived, 1);
    });

    test('A write deadline cancels only a waiting write and preserves buffer events', () async {
      final p = _Pair(
        sender: const SctpSenderOptions(maxBufferedBytes: 4, rack: false),
      );
      final channel = await p.channel();
      var lows = 0;
      channel.bufferedAmountLowThreshold = 2;
      channel.onBufferedAmountLow = () => lows++;
      p.holdReplies = true;
      final first = channel.write(Uint8List(8));
      expect((await p.remote.read())!.bytes.length, 8);
      expect(channel.bufferedAmount, 8);
      final blocked = channel.write(_bytes(42));
      channel.setWriteDeadline(DateTime.now());
      await expectLater(blocked, throwsA(isA<TimeoutException>()));
      expect(lows, 0);
      expect(p.replies, hasLength(1));
      p.holdReplies = false;
      p.a.receive(p.replies.single);
      expect(await first, 8);
      expect(channel.bufferedAmount, 0);
      expect(lows, 1);
      p.a.receive(p.replies.single);
      channel.setWriteDeadline(null);
      await channel.write(_bytes(6));
      expect((await p.remote.read())!.bytes, [6]);
      expect(lows, 1);
    });

    test(
      'Closing interrupts a blocked write and drains admitted bytes',
      () async {
        final p = _Pair(
          sender: const SctpSenderOptions(maxBufferedBytes: 4, rack: false),
        );
        final channel = await p.channel();
        p.holdReplies = true;
        final admitted = channel.write(Uint8List(8));
        expect((await p.remote.read())!.bytes, Uint8List(8));
        final blocked = expectLater(channel.write(_bytes(9)), throwsStateError);
        final closing = channel.close();
        await blocked.timeout(_limit);
        p.holdReplies = false;
        p.a.receive(p.replies.single);
        expect(await admitted, 8);
        await closing.timeout(_limit);
        expect(await p.remote.read(), isNull);
        await p.remote.close();
        await channel.done.timeout(_limit);
      },
    );

    for (final (name, ppid, bytes) in [
      ('oversized message', 53, Uint8List(5)),
      ('unknown PPID', 999, _bytes(1)),
      ('unexpected ACK', 50, _bytes(2)),
    ]) {
      test('$name releases a waiting reader before reciprocal reset', () async {
        final p = _Pair();
        final channel = await p.channel(receiveLimit: 4);
        final pending = expectLater(
          channel.readDataChannel(),
          throwsFormatException,
        );
        await p.remote.write(bytes, ppid: ppid);
        await expectLater(channel.done, throwsFormatException);
        // The raw remote does not reciprocate the reset. Rejecting a payload
        // must not leave the application blocked on a subsequent EOF.
        await pending.timeout(_limit);
        expect(channel.messagesReceived, 0);
        expect(await p.remote.read().timeout(_limit), isNull);
        await p.checkOtherStream();
      });
    }

    test(
      'A payload queued behind OPEN still obeys the receive limit',
      () async {
        final p = _Pair();
        await p.remote.write(
          const DcepOpen(DataChannelConfig()).encode(),
          ppid: 50,
        );
        await p.remote.write(Uint8List(33));
        final channel = await RtcDataChannel.server(
          await p.a.acceptStream(),
          receiveLimit: 32,
        );
        expect((await p.remote.read())!.ppid, 50);
        await expectLater(channel.read(), throwsFormatException);
        await expectLater(channel.done, throwsFormatException);
        expect(await p.remote.read().timeout(_limit), isNull);
        await p.checkOtherStream();
      },
    );

    test(
      'Application reads release queue slots and overflow rejects one stream',
      () async {
        final p = _Pair();
        final channel = await p.channel(queueLimit: 2);
        await p.remote.write(_bytes(1));
        await p.remote.write(_bytes(2));
        expect(await channel.read(), [1]);
        await p.remote.write(_bytes(3));
        expect(channel.state, DataChannelState.open);
        await p.remote.write(_bytes(4));
        await expectLater(channel.done, throwsStateError);
        await expectLater(channel.read(), throwsStateError);
        await p.checkOtherStream();
      },
    );

    test(
      'Preloaded user messages count toward the server queue limit',
      () async {
        final p = _Pair();
        await p.remote.write(
          const DcepOpen(DataChannelConfig()).encode(),
          ppid: 50,
        );
        await p.remote.write(_bytes(1));
        await p.remote.write(_bytes(2));
        final stream = await p.a.acceptStream();
        await expectLater(
          RtcDataChannel.server(stream, queueLimit: 1),
          throwsStateError,
        );
        expect(await p.remote.read().timeout(_limit), isNull);
        await p.checkOtherStream();
      },
    );
  });

  group('DataChannel completion', () {
    test(
      'A late reader drains preloaded payloads after the two-sided reset',
      () async {
        final p = _Pair();
        await p.remote.write(
          const DcepOpen(DataChannelConfig()).encode(),
          ppid: 50,
        );
        await p.remote.write(_bytes(7));
        await p.remote.write(_bytes(9));
        final channel = await RtcDataChannel.server(
          await p.a.acceptStream(),
          queueLimit: 2,
        );
        expect((await p.remote.read())!.ppid, 50);
        await p.remote.close();
        await channel.done.timeout(_limit);
        expect(channel.state, DataChannelState.closed);
        expect(channel.messagesReceived, 0);
        expect(await channel.read(), [7]);
        expect(await channel.read(), [9]);
        expect(await channel.read(), isNull);
        expect(channel.messagesReceived, 2);
      },
    );

    test(
      'Cancellation before the first message stops the pending read',
      () async {
        final p = _Pair();
        final channel = await p.channel();
        final subscription = channel.messages.listen(
          (_) => fail('Message after cancellation'),
        );
        await subscription.cancel().timeout(_limit);
        await p.remote.write(_bytes(8));
        await p.remote.close();
        await channel.done.timeout(_limit);
        expect(channel.messagesReceived, 0);
        expect(channel.bytesReceived, 0);
        await p.checkOtherStream();
      },
    );

    test(
      'Cancelling a paused subscription never blocks remote closure',
      () async {
        final p = _Pair();
        final channel = await p.channel();
        final seen = <DataChannelMessage>[];
        final first = Completer<void>();
        final subscription = channel.messages.listen((message) {
          seen.add(message);
          if (!first.isCompleted) first.complete();
        });
        await p.remote.write(_bytes(4));
        await first.future.timeout(_limit);
        subscription.pause();
        await p.remote.write(_bytes(5));
        await subscription.cancel().timeout(_limit);
        await p.remote.close();
        await channel.done.timeout(_limit);
        expect(seen, hasLength(1));
        expect(await p.remote.read().timeout(_limit), isNull);
        await p.checkOtherStream();
      },
    );

    test(
      'A graceful association shutdown preserves unread user messages',
      () async {
        final p = _Pair();
        final channel = await p.channel();
        await p.remote.write(_bytes(8));
        await p.b.shutdown(timeout: _limit);
        await channel.done.timeout(_limit);
        expect(await channel.read(), [8]);
        expect(await channel.read(), isNull);
        await expectLater(channel.write(_bytes(10)), throwsStateError);
      },
    );
  });
}
