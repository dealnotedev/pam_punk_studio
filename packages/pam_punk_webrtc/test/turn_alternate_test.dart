import 'dart:io';

import 'package:pam_punk_webrtc/src/ice/transport.dart';
import 'package:pam_punk_webrtc/src/ice/turn.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

void main() {
  // The same two stages are exercised with the real pion/turn client in
  // tools/webrtc_interop/turn_alternate_test.go.
  for (final signed in [false, true]) {
    final stage = signed ? 'authenticated' : 'initial';
    test(
      'TURN rejects an $stage 300 without contacting the alternate',
      () async {
        final ip = InternetAddress.loopbackIPv4;
        final origin = await UdpTransport.bind(ip);
        addTearDown(origin.close);
        final alternate = await RawDatagramSocket.bind(ip, 0);
        addTearDown(alternate.close);

        const user = 'fixture';
        const password = 'publicTestCredential0001';
        const realm = 'turn.example';
        final key = StunMessage.longTermKey(user, realm, password);
        var requests = 0;
        origin.listen((bytes, address, port) {
          final request = StunMessage.decode(bytes);
          expect(request.method, StunMethod.allocate);
          final authenticated = requests++ > 0;
          expect(request.username, authenticated ? user : null);
          if (authenticated) {
            expect(request.checkIntegrityKey(key), isTrue);
          }
          final challenge = signed && !authenticated;
          final response = StunMessage(
            method: request.method,
            messageClass: StunClass.error,
            transactionId: request.transactionId,
            attributes: [
              if (challenge) ...[
                StunAttribute.error(401),
                StunAttribute.realm(realm),
                StunAttribute.nonce('first'),
              ] else ...[
                StunAttribute.error(300),
                StunAttribute.alternateServer(ip, alternate.port),
              ],
            ],
            integrityKey: authenticated ? key : null,
            fingerprint: true,
          );
          origin.send(response.bytes, address, port);
        }, (error) => fail('Unexpected TURN fixture error $error'));
        await expectLater(
          TurnTransport.allocate(
            bindAddress: ip,
            server: ip,
            serverPort: origin.port,
            username: user,
            password: password,
            timeout: const Duration(seconds: 3),
          ),
          throwsA(
            signed
                ? isA<SocketException>().having(
                    (e) => e.message,
                    'response code',
                    contains('300'),
                  )
                : isA<FormatException>().having(
                    (e) => e.message,
                    'error',
                    contains('challenge'),
                  ),
          ),
        );
        expect(requests, signed ? 2 : 1);
        expect(alternate.receive(), isNull);
      },
    );
  }
}
