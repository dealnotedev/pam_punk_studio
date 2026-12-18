import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/dtls.dart';
import 'package:pam_punk_webrtc/src/ice/transport.dart';
import 'package:test/test.dart';

import 'support/dtls_credentials.dart';

final _binary = Platform.environment['PION_INTEROP'];
const _timeout = Duration(seconds: 6);

Future<void> _exchange(
  DtlsCipherSuite suite, {
  required bool client,
  String? certificate,
  int? signature,
  int? srtp,
  int group = 23,
  bool resume = false,
  bool cid = false,
  bool legacy = false,
}) async {
  const names = {23: 'p256', 24: 'p384', 29: 'x25519'};
  final process = await Process.start(_binary!, [
    '-dtls',
    client ? 'server' : 'client',
    '-suite',
    '${suite.id}',
    if (suite.isEcdhe) ...['-curve', names[group]!],
    if (signature != null) ...[
      client && _pss(signature) ? '-peer-signature' : '-signature',
      '$signature',
    ],
    if (srtp != null) ...['-srtp', '$srtp'],
    if (certificate != null) ...['-cert', certificate],
    '-mtu',
    '256',
    '-alpn',
    'pam-transfer',
    if (resume) '-resume',
    if (cid) ...['-cid', '8'],
    if (legacy) ...['-no-ems', if (client) '-no-cookie'],
  ]);
  final errors = process.stderr.transform(utf8.decoder).join();
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  Future<Map<String, dynamic>> read() async {
    if (!await lines.moveNext().timeout(_timeout)) {
      throw StateError('Pion closed the pipe. ${await errors}');
    }
    return jsonDecode(lines.current) as Map<String, dynamic>;
  }

  final ip = InternetAddress.loopbackIPv4;
  final credentials = suite.isPsk || client && resume
      ? null
      : suite.isRsa
      ? testRsaCredentials()
      : certificate == 'ed25519'
      ? testEd25519Credentials()
      : certificate == 'ecdsa384'
      ? testP384Credentials()
      : DtlsCredentials.selfSigned();
  DtlsConfig? config;
  try {
    for (var round = 1; round <= (resume ? 2 : 1); round++) {
      final signal = await read();
      final port = signal['port'] as int;
      final pin = signal['sha256'] as String;
      final psk = base64.decode(signal['psk'] as String);
      config ??= DtlsConfig(
        credentials: credentials,
        clientAuth: !client && !suite.isPsk && !resume && !_pss(signature)
            ? DtlsClientAuth.require
            : DtlsClientAuth.none,
        verifyPeer: (_, chain) => sha256.convert(chain.first).toString() == pin,
        cipherSuites: [suite],
        signatureSchemes: signature == null
            ? DtlsCredentials.supportedSchemes
            : [signature, if (client && _pss(signature)) 0x0401],
        srtpProfiles: srtp == null ? [] : [srtp],
        srtpMasterKeyIdentifier: srtp == null ? [] : [1, 2, 3, 4],
        curves: [group],
        supportedProtocols: ['pam-transfer'],
        pskIdentity: ascii.encode(client ? 'client' : 'server'),
        psk: suite.isPsk
            ? (hint) {
                expect(ascii.decode(hint), client ? 'server' : 'client');
                return psk;
              }
            : null,
        connectionIdLength: cid ? 8 : null,
        sessionCapacity: resume ? 8 : 0,
        verifyCookie: !legacy,
        mtu: 256,
        extendedMasterSecret: legacy
            ? DtlsExtendedMasterSecret.disable
            : DtlsExtendedMasterSecret.require,
        handshakeTimeout: _timeout,
      );
      final socket = await UdpTransport.bind(ip);
      final echo = Completer<Uint8List>();
      echo.future.ignore();
      final dtls = DtlsConnection(
        isClient: client,
        config: config,
        transmit: (data) => socket.send(data, ip, port),
        onData: echo.complete,
        onError: (e) {
          if (!echo.isCompleted) echo.completeError(e);
        },
      );
      try {
        socket.listen(
          (data, address, source) {
            if (address == ip && source == port) dtls.receive(data);
          },
          (e) {
            if (!echo.isCompleted) echo.completeError(e);
          },
        );
        process.stdin.writeln(
          jsonEncode({
            'port': socket.port,
            'sha256': credentials == null
                ? ''
                : sha256.convert(credentials.chain.first).toString(),
          }),
        );
        await process.stdin.flush();
        dtls.start();
        await dtls.connected;
        expect(dtls.cipherSuite, suite);
        expect(dtls.resumed, round == 2);
        expect(dtls.extendedMasterSecret, !legacy);
        if (suite.isEcdhe && round == 1) expect(dtls.namedGroup, group);
        expect(dtls.negotiatedProtocol, 'pam-transfer');
        final payload = Uint8List.fromList(
          List.generate(513, (i) => i * 137 + round),
        );
        dtls.send(payload);
        expect(await echo.future.timeout(_timeout), payload);
        final result = await read();
        if (client && _pss(signature)) {
          expect(result['peerSignature'], signature);
        }
        if (srtp != null) {
          expect(dtls.selectedSrtpProfile, srtp);
          expect(result['srtp'], srtp);
          expect(result['mki'], 'AQIDBA==');
          expect(dtls.remoteSrtpMasterKeyIdentifier, [1, 2, 3, 4]);
        }
        expect(result['bytes'], payload.length);
        expect(result['round'], round);
        expect(result['suite'], suite.id);
        expect(result['cid'], cid);
        expect(result['resumed'], round == 2);
        expect(result['alpn'], dtls.negotiatedProtocol);
        expect(
          result['exporter'],
          base64.encode(dtls.exportKeyingMaterial('EXTRACTOR-dtls', 32)),
        );
        process.stdin.writeln('{"type":"done"}');
        await process.stdin.flush();
      } finally {
        dtls.close();
        await socket.close();
      }
    }
    expect(await process.exitCode.timeout(_timeout), 0, reason: await errors);
  } finally {
    config?.clearSessions();
    process.kill();
    await lines.cancel();
    final log = await errors;
    if (log.isNotEmpty) printOnFailure(log);
  }
}

bool _pss(int? scheme) =>
    scheme != null && scheme >= 0x0804 && scheme <= 0x0806;

void main() {
  for (final client in [true, false]) {
    group('DTLS Dart ${client ? "client" : "server"} with Pion', () {
      for (final suite in DtlsCipherSuite.values) {
        test(suite.name, () => _exchange(suite, client: client));
        test(
          '${suite.name} with CID',
          () => _exchange(suite, client: client, cid: true),
        );
        test(
          '${suite.name} resumption',
          () => _exchange(suite, client: client, resume: true),
        );
      }
      const ecdsa = DtlsCipherSuite.ecdheEcdsaAes128GcmSha256;
      for (final scheme in DtlsCredentials.supportedSchemes) {
        // Pion verifies RSA-PSS but skips it when selecting a DTLS 1.2 signer.
        final ed = scheme == 0x0807;
        final suite = ed || (scheme & 255) == 3
            ? ecdsa
            : DtlsCipherSuite.ecdheRsaAes128GcmSha256;
        test(
          'signature scheme 0x${scheme.toRadixString(16)}',
          () => _exchange(
            suite,
            client: client,
            certificate: ed ? 'ed25519' : null,
            signature: scheme,
          ),
        );
      }
      for (final profile in [1, 2, 3, 4, 5, 6, 7, 8]) {
        test(
          'SRTP profile $profile and MKI',
          () => _exchange(ecdsa, client: client, srtp: profile),
        );
      }
      test(
        'P-384 ECDSA',
        () => _exchange(
          ecdsa,
          client: client,
          certificate: 'ecdsa384',
          group: 24,
        ),
      );
      test(
        'X25519 Ed25519',
        () =>
            _exchange(ecdsa, client: client, certificate: 'ed25519', group: 29),
      );
      test(
        'no EMS or cookie',
        () => _exchange(ecdsa, client: client, legacy: true),
      );
    }, skip: _binary == null ? 'Set PION_INTEROP to the Pion binary' : false);
  }
}
