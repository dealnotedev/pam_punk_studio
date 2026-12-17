import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/ice/transport.dart';
import 'package:pam_punk_webrtc/src/ice/turn.dart';
import 'package:pam_punk_webrtc/src/stun/message.dart';
import 'package:test/test.dart';

void main() {
  final host = InternetAddress.loopbackIPv4;
  const timeout = Duration(seconds: 3);
  const user = 'alice';
  const realm = 'turn.example';
  const password = 'test-turn-key';
  final key = StunMessage.longTermKey(user, realm, password);
  late UdpTransport server;

  setUp(() async {
    server = await UdpTransport.bind(host);
    addTearDown(server.close);
  });

  Future<TurnTransport> allocate({Future<void>? cancelled}) =>
      TurnTransport.allocate(
        bindAddress: host,
        server: host,
        serverPort: server.port,
        username: user,
        password: password,
        timeout: timeout,
        cancelled: cancelled,
      );

  StunMessage challenge(
    StunMessage request,
    int code,
    String nonce, {
    String domain = realm,
  }) => StunMessage(
    method: request.method,
    messageClass: StunClass.error,
    transactionId: request.transactionId,
    attributes: [
      StunAttribute.error(code),
      StunAttribute.text(StunAttr.realm, domain),
      StunAttribute.text(StunAttr.nonce, nonce),
    ],
  );

  StunMessage success(
    StunMessage request, [
    List<StunAttribute> attributes = const [],
  ]) => StunMessage(
    method: request.method,
    messageClass: StunClass.success,
    transactionId: request.transactionId,
    attributes: attributes,
    integrityKey: key,
  );

  StunAttribute relay(StunMessage request, InternetAddress address) =>
      StunAttribute.address(
        StunAttr.xorRelayedAddress,
        address,
        50000,
        transactionId: request.transactionId,
      );

  test('TURN authenticates, renews the nonce, binds a channel, refreshes and deletes the allocation', () async {
    final outsider = await UdpTransport.bind(host);
    addTearDown(outsider.close);
    final renewed = Completer<void>();
    final deleted = Completer<void>();
    final indication = Completer<void>();
    final channel = Completer<void>();
    const peerPort = 51515;
    final first = Uint8List.fromList([1, 2, 3]);
    final second = Uint8List.fromList([4, 5, 6]);
    int? number;
    var permissions = 0;
    var indications = 0;
    server.listen((packet, address, port) {
      void reply(StunMessage response) =>
          server.send(response.bytes, address, port);
      if (packet.first & 0xc0 == 0x40) {
        final header = ByteData.sublistView(packet);
        expect(header.getUint16(0), number);
        expect(header.getUint16(2), second.length);
        expect(packet.sublist(4), second);
        server.send(Uint8List.fromList([...packet, 0]), address, port);
        return;
      }
      final request = StunMessage.decode(packet);
      expect(request.checkFingerprint(), isTrue);
      if (request.method == StunMethod.allocate && request.username == null) {
        reply(challenge(request, 401, 'n1'));
        return;
      }
      if (request.method != StunMethod.send) {
        expect(request.username, user);
        expect(request.realm, realm);
        expect(request.checkIntegrityKey(key), isTrue);
      }
      switch (request.method) {
        case StunMethod.allocate:
          expect(request.nonce, 'n1');
          expect(request.uint32(StunAttr.requestedTransport), 17 << 24);
          // Unsigned successes must not consume a challenged transaction.
          reply(
            StunMessage(
              method: request.method,
              messageClass: StunClass.success,
              transactionId: request.transactionId,
              attributes: [
                relay(request, InternetAddress.anyIPv4),
                StunAttribute.uint32(StunAttr.lifetime, 1),
              ],
            ),
          );
          reply(
            success(request, [
              relay(request, host),
              StunAttribute.uint32(StunAttr.lifetime, 1),
            ]),
          );
        case StunMethod.createPermission:
          permissions++;
          expect(request.address(StunAttr.xorPeerAddress), (
            address: host,
            port: peerPort,
          ));
          if (request.nonce == 'n1') {
            reply(challenge(request, 438, 'n2'));
          } else {
            expect(request.nonce, 'n2');
            reply(success(request));
          }
        case StunMethod.channelBind:
          expect(request.nonce, 'n2');
          number = request.uint32(StunAttr.channelNumber)! >> 16;
          expect(number, inInclusiveRange(0x4000, 0x7fff));
          reply(success(request));
        case StunMethod.send:
          indications++;
          expect(request.messageClass, StunClass.indication);
          expect(request.get(StunAttr.data), first);
          final id = StunMessage.newTransactionId();
          StunMessage data(List<int> bytes) => StunMessage(
            transactionId: id,
            method: StunMethod.data,
            messageClass: StunClass.indication,
            attributes: [
              StunAttribute.address(
                StunAttr.xorPeerAddress,
                host,
                peerPort,
                transactionId: id,
              ),
              StunAttribute(StunAttr.data, bytes),
            ],
          );
          outsider.send(data([99]).bytes, address, port);
          server.send(Uint8List.fromList([0x40, 0, 0, 8, 99]), address, port);
          reply(data(first));
        case StunMethod.refresh:
          if (request.uint32(StunAttr.lifetime) == 0) {
            deleted.complete();
          } else {
            reply(
              success(request, [StunAttribute.uint32(StunAttr.lifetime, 600)]),
            );
            renewed.complete();
          }
        default:
          fail('Unexpected TURN request');
      }
    }, (e) => fail(e.toString()));

    final turn = await allocate();
    addTearDown(turn.close);
    expect(turn.address, host);
    expect(turn.port, 50000);
    turn.listen((bytes, address, port) {
      expect(address, host);
      expect(port, peerPort);
      if (!indication.isCompleted) {
        expect(bytes, first);
        indication.complete();
      } else {
        expect(bytes, second);
        channel.complete();
      }
    }, (e) => fail(e.toString()));
    turn.send(first, host, peerPort);
    await indication.future.timeout(timeout);
    await renewed.future.timeout(timeout);
    turn.send(second, host, peerPort);
    await channel.future.timeout(timeout);
    expect(permissions, 2);
    expect(indications, 1);
    await turn.close();
    await deleted.future.timeout(timeout);
    expect(() => turn.send(first, host, peerPort), throwsStateError);
  });

  test(
    'TURN refuses a realm change on an unsigned stale nonce challenge',
    () async {
      server.listen((packet, address, port) {
        final request = StunMessage.decode(packet);
        final response = request.username == null
            ? challenge(request, 401, 'initial')
            : challenge(request, 438, 'fresh', domain: 'other.example');
        server.send(response.bytes, address, port);
      }, (e) => fail(e.toString()));
      await expectLater(allocate(), throwsA(isA<SocketException>()));
    },
  );

  test(
    'TURN requires a unicast relayed address after authenticated allocation',
    () async {
      server.listen((packet, address, port) {
        final request = StunMessage.decode(packet);
        final response = request.username == null
            ? challenge(request, 401, 'initial')
            : success(request, [
                relay(request, InternetAddress.anyIPv4),
                StunAttribute.uint32(StunAttr.lifetime, 600),
              ]);
        server.send(response.bytes, address, port);
      }, (e) => fail(e.toString()));
      await expectLater(allocate(), throwsFormatException);
    },
  );

  test('TURN cancellation completes a pending UDP transaction', () async {
    final cancelled = Completer<void>();
    server.listen((_, _, _) => cancelled.complete(), (e) => fail(e.toString()));
    await expectLater(
      allocate(cancelled: cancelled.future),
      throwsA(isA<SocketException>()),
    );
  });
}
