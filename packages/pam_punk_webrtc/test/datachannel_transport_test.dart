import 'dart:async';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/datachannel.dart';
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart' show WebRtcPeer;
import 'package:pam_punk_webrtc/sctp.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:test/test.dart';

const _reliable = DataChannelConfig(label: 'clip', protocol: 'pam-punk/1');
const _unordered = DataChannelConfig(
  label: 'control',
  channelType: DataChannelType.partialReliableRexmitUnordered,
  reliabilityParameter: 3,
);

final class _Pair {
  _Pair({int streams = 16}) {
    final config = SctpConfig(
      outboundStreams: streams,
      inboundStreams: streams,
      ackMode: SctpAckMode.immediate,
    );
    a = SctpAssociation(
      config: config,
      transmit: (p) {
        left.add(p);
        if (dropTail && p[12] == Chunk.iData && (p[13] & 2) == 0) return;
        b.receive(p);
      },
    );
    b = SctpAssociation(
      config: config,
      transmit: (p) {
        right.add(p);
        a.receive(p);
      },
    );
    final token = a.localInit;
    bToken = b.localInit;
    a.start(remoteInit: bToken);
    b.start(remoteInit: token);
    addTearDown(() {
      a.close();
      b.close();
    });
  }
  late final SctpAssociation a, b;
  late final Uint8List bToken;
  bool dropTail = false;
  final left = <Uint8List>[], right = <Uint8List>[];
  final issues = <int>[];
  DataChannelTransport server({
    int? maxMessageSize,
    int? receiveLimit,
    int acceptBacklog = 16,
    Duration timeout = const Duration(seconds: 2),
  }) => DataChannelTransport(
    b,
    isDtlsClient: false,
    openTimeout: timeout,
    onChannelError: (id, _) => issues.add(id),
    maxMessageSize: maxMessageSize,
    receiveLimit: receiveLimit,
    acceptBacklog: acceptBacklog,
  );
  DataChannelTransport client() => DataChannelTransport(a, isDtlsClient: true);
}

void main() {
  test('WebRTC accepts only conservative SCTP send MTUs', () async {
    for (final mtu in [null, 576, 900, 1152]) {
      final peer = WebRtcPeer(sctpSendMtu: mtu);
      expect(peer.sctpSendMtu, mtu ?? 1152);
      await peer.close();
    }
    for (final mtu in [575, 1153]) {
      expect(() => WebRtcPeer(sctpSendMtu: mtu), throwsRangeError);
    }
  });

  test(
    'Independent channels open in both directions with DTLS stream parity',
    () async {
      final pair = _Pair();
      final a = pair.client(), b = pair.server();
      final channels = await Future.wait([
        a.open(_reliable),
        b.open(_unordered),
        a.accept(),
        b.accept(),
      ]);
      final [sender, probe, responder, receiver] = channels;
      expect([sender.id, probe.id, responder.id, receiver.id], [0, 1, 1, 0]);
      expect(receiver.config.protocol, 'pam-punk/1');
      expect(
        responder.config.channelType,
        DataChannelType.partialReliableRexmitUnordered,
      );
      expect(responder.config.reliabilityParameter, 3);
      expect((pair.b.openStream(1)).maxRetransmits, 3);
      expect(pair.a.openStream(1).unordered, isTrue);
      await sender.sendText('text');
      await probe.sendBytes(Uint8List.fromList([9]));
      expect((await receiver.readDataChannel())!.isString, isTrue);
      expect(await responder.read(), [9]);
      await Future.wait([probe.close(), probe.done, responder.done]);
      await receiver.sendText('receipt');
      expect(String.fromCharCodes((await sender.read())!), 'receipt');
      final reuse = await Future.wait([b.open(_reliable), a.accept()]);
      expect(reuse.first.id, 1);
      expect(reuse.last.config.label, 'clip');
      expect(pair.issues, isEmpty);
    },
  );

  test(
    'Concurrent local opens reserve unique IDs until resets finish',
    () async {
      final pair = _Pair(streams: 6);
      final a = pair.client(), b = pair.server();
      final opens = [for (var i = 0; i < 3; i++) a.open(_reliable)];
      await expectLater(a.open(_reliable), throwsStateError);
      final results = await Future.wait(opens);
      expect(results.map((c) => c.id), [0, 2, 4]);
      final accepted = await Future.wait([b.accept(), b.accept(), b.accept()]);
      expect(accepted.map((c) => c.id), unorderedEquals([0, 2, 4]));
      await expectLater(a.open(_reliable, id: 4), throwsStateError);
      await expectLater(a.open(_reliable, id: 3), throwsArgumentError);
      await expectLater(b.open(_reliable, id: 2), throwsArgumentError);
      await expectLater(b.open(_reliable, id: 6), throwsRangeError);
      await expectLater(b.open(_reliable, id: -1), throwsRangeError);
    },
  );

  test('Negotiated channels bypass parity and send no OPEN or ACK', () async {
    final pair = _Pair();
    final a = pair.client(), b = pair.server();
    const config = DataChannelConfig(
      negotiated: true,
      channelType: DataChannelType.partialReliableTimedUnordered,
      reliabilityParameter: 3200,
      priority: DataChannelPriority.high,
    );
    await expectLater(a.open(config), throwsArgumentError);
    final local = await a.open(config, id: 5);
    final remote = await b.open(config, id: 5);
    expect(pair.left, isEmpty);
    expect(pair.right, isEmpty);
    final stream = pair.a.openStream(5);
    expect(stream.unordered, isTrue);
    expect(stream.priority, 512);
    expect(stream.maxLifetime, const Duration(milliseconds: 3200));
    await local.sendText('hello');
    expect(String.fromCharCodes((await remote.read())!), 'hello');
    expect(local.messagesSent, 1);
    expect(remote.messagesReceived, 1);
  });

  test(
    'Chrome unordered ACK and duplicate ACK commit the policy exactly once',
    () async {
      final pair = _Pair();
      final local = await RtcDataChannel.dial(pair.a, 1, _unordered);
      final stream = pair.a.openStream(1);
      final remote = await pair.b.acceptStream();
      final open = await remote.read();
      expect(open!.ppid, DcepMessage.ppid);
      expect(open.unordered, isFalse);
      expect(local.state, DataChannelState.connecting);
      expect(stream.unordered, isFalse);
      expect(stream.maxRetransmits, isNull);
      await local.sendText('first');
      expect((await remote.read())!.unordered, isFalse);
      var events = 0;
      local.onOpen = () {
        events++;
      };

      // Chrome's first reverse I-DATA is unordered (U+B+E) even for ACK.
      final tag = ByteData.sublistView(pair.right.first).getUint32(4);
      final tsn = ByteData.sublistView(pair.bToken).getUint32(16);
      void ack(int i) {
        final chunk = Chunk(Chunk.iData, 17, 7);
        chunk.fields
          ..setUint32(0, (tsn + i).toUnsigned(32))
          ..setUint16(4, 1)
          ..setUint32(8, i)
          ..setUint32(12, 50)
          ..setUint8(16, 2);
        pair.a.receive(chunk.packet(tag));
      }

      ack(0);
      ack(1);
      await local.opened.timeout(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(events, 1);
      expect(stream.maxRetransmits, 3);
      expect(stream.unordered, isTrue);
      expect(local.messagesReceived, 0);
      expect(local.messagesSent, 1);
      expect(local.bytesSent, 5);
      await local.sendBytes(Uint8List(2));
      expect((await remote.read())!.unordered, isTrue);
    },
  );

  test(
    'Application stream preserves PPIDs, empty placeholders and leading BOM',
    () async {
      final pair = _Pair();
      final a = pair.client(), b = pair.server();
      final local = await a.open(_reliable);
      final remote = await b.accept();
      final received = remote.messages.toList();
      await local.sendBytes(Uint8List(0));
      await local.sendText('');
      await local.sendText('\uFEFFhi');
      final data = Uint8List.fromList([0, 1, 2]);
      await local.sendBytes(data);
      data[1] = 128;
      await local.close();
      final result = await received;
      expect(result, hasLength(4));
      expect((result[0] as BinaryMessage).bytes, isEmpty);
      expect((result[1] as TextMessage).text, isEmpty);
      expect((result[2] as TextMessage).text, '\uFEFFhi');
      expect((result[3] as BinaryMessage).bytes, [0, 1, 2]);
      expect(remote.bytesReceived, 8);
      expect(remote.messagesReceived, 4);
      expect(local.bytesSent, remote.bytesReceived);
      await expectLater(remote.read(), throwsStateError);
    },
  );

  test(
    'A malformed channel fails independently of another in-flight OPEN',
    () async {
      final pair = _Pair();
      final b = pair.server(receiveLimit: 1024);
      final incoming = b.accept();
      final invalid = pair.a.openStream(0);
      await invalid.write(Uint8List.fromList([3, 0]), ppid: 50);
      final wrongParity = pair.a.openStream(1);
      await wrongParity.write(const DcepOpen(_reliable).encode(), ppid: 50);
      final valid = await RtcDataChannel.dial(pair.a, 2, _reliable);
      await valid.opened;
      final channel = await incoming;
      expect(channel.id, 2);
      expect(pair.issues, unorderedEquals([0, 1]));
      expect(await invalid.read(), isNull);
      expect(await wrongParity.read(), isNull);
      await valid.write(Uint8List.fromList([1, 3]));
      expect(await channel.read(), [1, 3]);
    },
  );

  test('Opening a stalled channel does not block another stream', () async {
    final pair = _Pair();
    final b = pair.server(timeout: const Duration(milliseconds: 100));
    final half = pair.a.openStream(0);
    // Drop the second fragment so only the first creates the incoming stream.
    pair.dropTail = true;
    await half.write(Uint8List(1700), ppid: 50);
    final complete = await RtcDataChannel.dial(pair.a, 2, _reliable);
    await complete.opened;
    expect((await b.accept()).id, 2);
    expect(await half.read().timeout(const Duration(seconds: 2)), isNull);
    expect(pair.issues, [0]);
    expect(pair.b.isEstablished, isTrue);
  });

  test(
    'A rejected or timed-out OPEN leaves the established association usable',
    () async {
      final pair = _Pair();
      final b = pair.server(timeout: const Duration(milliseconds: 40));
      final open = b.open(_reliable);
      final other = await pair.a.acceptStream();
      expect((await other.read())!.ppid, 50);
      await expectLater(open, throwsA(isA<TimeoutException>()));
      expect(await other.read(), isNull);
      await other.close();
      expect(pair.a.isEstablished, isTrue);
      final next = await RtcDataChannel.dial(pair.a, 2, _reliable);
      await next.opened;
      expect((await b.accept()).id, 2);
    },
  );

  test(
    'The remote application size applies to OPEN and UTF-8 user data',
    () async {
      final pair = _Pair();
      final a = pair.client(), b = pair.server(maxMessageSize: 16);
      await expectLater(b.open(_reliable), throwsArgumentError);
      expect(pair.right, isEmpty);
      final out = await b.open(const DataChannelConfig(label: 'abc'));
      final peer = await a.accept();
      expect(out.maxMessageSize, 16);
      await expectLater(out.sendText('\u00e9' * 9), throwsArgumentError);
      await expectLater(out.sendBytes(Uint8List(17)), throwsArgumentError);
      await out.sendText('\u00e9' * 8);
      expect((await peer.read())!.length, 16);
    },
  );

  test(
    'Closing an unanswered WebRTC peer releases pending channel operations',
    () async {
      final peer = WebRtcPeer();
      final open = expectLater(
        peer.openDataChannel(_reliable),
        throwsStateError,
      );
      final accept = expectLater(peer.acceptDataChannel(), throwsStateError);
      final connected = expectLater(peer.connected, throwsStateError);
      await peer.close();
      await Future.wait([open, accept, connected]);
    },
  );
  test(
    'Transport EOF drains application data and terminates readers cleanly',
    () async {
      final pair = _Pair();
      final a = pair.client(), b = pair.server();
      final local = await a.open(_reliable);
      final remote = await b.accept();
      final received = remote.messages.toList();
      await local.sendText('one');
      pair.b.transportClosed();
      expect((await received).whereType<TextMessage>().single.text, 'one');
      await remote.done;
      expect(remote.state, DataChannelState.closed);
      await expectLater(remote.sendText('late'), throwsStateError);
      expect(remote.messagesSent, 1);
      expect(remote.bytesSent, 4);
    },
  );

  test(
    'A transport failure reaches pending reads and channel completion',
    () async {
      final pair = _Pair();
      final a = pair.client(), b = pair.server();
      await a.open(_reliable);
      final remote = await b.accept();
      final failure = StateError('DTLS transport failed');
      final pending = expectLater(remote.read(), throwsA(same(failure)));
      final done = expectLater(remote.done, throwsA(same(failure)));
      pair.b.transportClosed(failure);
      await Future.wait([pending, done]);
    },
  );
  test('Standalone reads preserve Pion raw bytes and classify unknown PPIDs as binary', () async {
    final pair = _Pair();
    final channel = await RtcDataChannel.dial(
      pair.a,
      0,
      const DataChannelConfig(negotiated: true),
    );
    final remote = pair.b.openStream(0);
    await remote.write(Uint8List.fromList([0xff, 0xfe]), ppid: 51);
    await remote.write(Uint8List.fromList([0x1, 0x7]), ppid: 999);
    final text = await channel.readDataChannel();
    expect(text!.isString, isTrue);
    expect(text.bytes, [255, 254]);
    final binary = await channel.readDataChannel();
    expect(binary!.isString, isFalse);
    expect(binary.bytes, [1, 7]);
    expect(channel.bytesReceived, 4);
  });

  test(
    'A strict channel rejects unknown payloads without disturbing its sibling',
    () async {
      final pair = _Pair();
      final a = pair.client(), b = pair.server();
      final first = await a.open(_reliable);
      final reader = await b.accept();
      final other = await a.open(_reliable);
      final sibling = await b.accept();
      final error = expectLater(reader.read(), throwsFormatException);
      await pair.a.openStream(first.id).write(Uint8List(1), ppid: 999);
      await error;
      await expectLater(reader.done, throwsFormatException);
      await other.sendText('ok');
      expect(String.fromCharCodes((await sibling.read())!), 'ok');
      expect(pair.a.isEstablished && pair.b.isEstablished, isTrue);
    },
  );
}
