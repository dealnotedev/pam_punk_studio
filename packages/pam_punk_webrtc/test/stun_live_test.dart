import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

void main() {
  final pion = Platform.environment['PION_INTEROP'];
  if (pion == null) {
    test(
      'Standalone STUN against Pion',
      () {},
      skip: 'Set PION_INTEROP to the receiver executable',
    );
    return;
  }
  late Map<String, dynamic> info;
  setUpAll(() async {
    final helper = await Process.start(File(pion).absolute.path, [
      '-stun',
      '-timeout',
      '30s',
    ]);
    final diagnostics = helper.stderr.transform(utf8.decoder).join();
    helper.stdin.done.ignore();
    addTearDown(() async {
      try {
        await helper.stdin.close();
        final code = await helper.exitCode.timeout(const Duration(seconds: 3));
        expect(code, 0, reason: await diagnostics);
      } finally {
        helper.kill();
        await helper.exitCode;
      }
    });
    final line = await helper.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 5));
    info = jsonDecode(line) as Map<String, dynamic>;
  });

  for (final transport in ['udp', 'tcp', 'tls']) {
    test(
      'Pion STUN $transport handles concurrent Binding transactions',
      () async {
        final port =
            info[transport == 'udp' ? 'port' : '${transport}Port'] as int;
        final loopback = InternetAddress.loopbackIPv4;
        final context = SecurityContext()
          ..setTrustedCertificatesBytes(utf8.encode(info['caPem'] as String));
        final connection = transport == 'tcp'
            ? await StunConnection.tcp('127.0.0.1', port)
            : await StunConnection.connect(
                StunUri.parse(
                  '${transport == 'udp' ? 'stun' : 'stuns'}:127.0.0.1:$port',
                ),
                bindAddress: loopback,
                securityContext: context,
              );
        addTearDown(connection.close);
        expect(connection.remote, (address: loopback, port: port));
        expect(connection.reliable, transport != 'udp');
        final requests = List.generate(4, (_) => StunMessage.bindingRequest());
        final replies = await Future.wait([
          for (final request in requests)
            connection.transact(
              request,
              requireFingerprint: true,
              timeout: const Duration(seconds: 4),
            ),
        ]);
        for (final (i, reply) in replies.indexed) {
          expect(reply.transactionId, requests[i].transactionId);
          expect(reply.isBindingSuccess, isTrue);
          expect(reply.checkFingerprint(), isTrue);
          expect(reply.xorMappedAddress, connection.local);
        }
        expect(connection.pending, 0);
      },
    );
  }

  test('Pion STUN over TLS rejects an untrusted test authority', () async {
    await expectLater(
      StunConnection.connect(
        StunUri.parse('stuns:127.0.0.1:${info["tlsPort"]}'),
        securityContext: SecurityContext(),
      ),
      throwsA(isA<HandshakeException>()),
    );
  });
}
