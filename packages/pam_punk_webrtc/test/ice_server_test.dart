import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/ice/configuration.dart';
import 'package:pam_punk_webrtc/src/ice/gather.dart';
import 'package:pam_punk_webrtc/src/stun/message.dart';
import 'package:test/test.dart';

void main() {
  final loopback = InternetAddress.loopbackIPv4;

  WebRtcConfiguration relayOnly(String url, {SecurityContext? context}) =>
      WebRtcConfiguration(
        iceTransportPolicy: IceTransportPolicy.relay,
        bindAddresses: [loopback],
        iceServers: [
          IceServer(
            urls: [url],
            username: 'user',
            credential: 'secret',
            securityContext: context,
          ),
        ],
        gatherTimeout: const Duration(milliseconds: 900),
      );

  test(
    'TURN stream URLs support relay-only gathering and custom TLS roots',
    () {
      final roots = SecurityContext();
      final tls = relayOnly(
        'turns:relay.test',
        context: roots,
      ).iceServers.single;
      expect(tls.securityContext, same(roots));
      expect(tls.urls.single.transport, 'tcp');
      expect(tls.urls.single.port, 5349);
      for (final scheme in ['turn', 'turns']) {
        final url = '$scheme:relay.test:443?transport=tcp';
        expect(relayOnly(url).iceServers.single.urls.single.port, 443);
        expect(() => IceServer(urls: [url]), throwsArgumentError);
      }
      expect(
        () => relayOnly('turns:relay.test?transport=udp'),
        throwsUnsupportedError,
      );
      expect(() => relayOnly('stuns:relay.test'), throwsUnsupportedError);
      expect(() => relayOnly('stun:relay.test'), throwsArgumentError);
    },
  );

  Future<Uint8List> collectRequest({required bool tls}) async {
    final listener = await ServerSocket.bind(loopback, 0);
    addTearDown(listener.close);
    final received = Completer<Uint8List>();
    final subscription = listener.listen((socket) {
      addTearDown(socket.destroy);
      final bytes = BytesBuilder();
      socket.listen(
        (chunk) {
          bytes.add(chunk);
          if (tls && !received.isCompleted) {
            // An untrusted plaintext endpoint must not trigger a downgrade.
            received.complete(bytes.takeBytes());
            socket.destroy();
          }
        },
        onDone: () {
          if (!received.isCompleted) received.complete(bytes.takeBytes());
        },
      );
    });
    addTearDown(subscription.cancel);
    final gatherer = IceGatherer(
      relayOnly(
        '${tls ? "turns" : "turn"}:relay.test:${listener.port}?transport=tcp',
      ),
      (_, _, _, _) => fail('Unexpected ICE packet during allocation'),
      (_, error) => fail(error.toString()),
      lookup: (host) async {
        expect(host, 'relay.test');
        return [loopback];
      },
    );
    addTearDown(gatherer.close);
    await expectLater(gatherer.gather(), throwsA(isA<SocketException>()));
    expect(gatherer.routes, isEmpty);
    return received.future.timeout(const Duration(seconds: 2));
  }

  test('TURN over TCP sends one Allocate for UDP and waits past the UDP retry interval', () async {
    // Decoding the complete stream as a single message also detects retries.
    final request = StunMessage.decode(await collectRequest(tls: false));
    expect(request.method, StunMethod.allocate);
    expect(request.uint32(StunAttr.requestedTransport), 17 << 24);
    expect(request.username, isNull);
    expect(request.checkFingerprint(), isTrue);
  });

  test('A turns URL sends a TLS handshake before any TURN request', () async {
    final request = await collectRequest(tls: true);
    expect(request.first, 0x16);
  });
}
