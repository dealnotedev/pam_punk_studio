import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _host = InternetAddress.loopbackIPv4;
const _deadline = Duration(seconds: 8);

Future<({StunUri uri, String pin, String? ca, String? user, String? secret})>
_endpoint(String executable, {bool turn = false, bool chain = false}) async {
  final server = await Process.start(File(executable).absolute.path, [
    turn
        ? '-turn'
        : chain
        ? '-stun-chain'
        : '-stun',
    '-timeout',
    '30s',
  ]);
  server.stdin.done.ignore();
  final diagnostics = server.stderr.transform(utf8.decoder).join();
  addTearDown(() async {
    try {
      await server.stdin.close();
      final code = await server.exitCode.timeout(const Duration(seconds: 4));
      expect(code, 0, reason: await diagnostics);
    } finally {
      server.kill();
      await server.exitCode;
    }
  });
  final line = await server.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(_deadline);
  final info = jsonDecode(line) as Map<String, dynamic>;
  final port = info['dtlsPort'] as int;
  final pin = info['dtlsSha256'] as String;
  expect(pin, matches(RegExp(r'^[0-9a-f]{64}$')));
  // As in pion/stun, turns with UDP selects DTLS. The method inside that
  // transport can be either a STUN Binding request or a TURN allocation.
  return (
    uri: StunUri.parse('turns:127.0.0.1:$port?transport=udp'),
    pin: pin,
    ca: info['dtlsCaSha256'] as String?,
    user: info['username'] as String?,
    secret: info['password'] as String?,
  );
}

void main() {
  final pion = Platform.environment['PION_INTEROP'];
  if (pion == null) {
    test(
      'DTLS with Pion STUN and TURN',
      () {},
      skip: 'Set PION_INTEROP to the receiver executable',
    );
    return;
  }

  test(
    'Pion Binding replies over DTLS match the authenticated UDP endpoint',
    () async {
      final endpoint = await _endpoint(pion);
      final provider = PinnedStunDtls(
        host: endpoint.uri.host,
        sha256Hex: endpoint.pin,
      );
      final connection = await StunConnection.connect(
        endpoint.uri,
        bindAddress: _host,
        dtls: provider.connect,
        timeout: _deadline,
      );
      addTearDown(connection.close);
      expect(connection.reliable, isFalse);
      expect(connection.remote, (address: _host, port: endpoint.uri.port));
      for (var i = 0; i < 2; i++) {
        final request = StunMessage.bindingRequest();
        final answer = await connection.transact(
          request,
          requireFingerprint: true,
          timeout: _deadline,
        );
        expect(answer.transactionId, request.transactionId);
        expect(answer.checkFingerprint(), isTrue);
        expect(answer.isBindingSuccess, isTrue);
        expect(answer.xorMappedAddress, connection.local);
      }
    },
  );

  test('Pion presents a fragmented issuer-signed DTLS chain', () async {
    final endpoint = await _endpoint(pion, chain: true);
    final host = endpoint.uri.host;
    var seen = 0;
    final provider = PinnedStunDtls.withVerifier(
      host: host,
      verify: (server, chain) {
        seen++;
        return server == host &&
            chain.length == 2 &&
            sha256.convert(chain.first).toString() == endpoint.pin &&
            sha256.convert(chain.last).toString() == endpoint.ca;
      },
    );
    for (final client in [
      provider,
      PinnedStunDtls(host: host, sha256Hex: endpoint.pin),
    ]) {
      final connection = await StunConnection.connect(
        endpoint.uri,
        bindAddress: _host,
        dtls: client.connect,
        timeout: _deadline,
      );
      addTearDown(connection.close);
      final reply = await connection.transact(
        StunMessage.bindingRequest(),
        requireFingerprint: true,
        timeout: _deadline,
      );
      expect(reply.xorMappedAddress, connection.local);
      await connection.close();
    }
    expect(seen, 1);
    // A digest of the issuer alone must not pass as a leaf pin.
    for (final rejected in [
      PinnedStunDtls.withVerifier(host: host, verify: (_, _) => false),
      PinnedStunDtls(host: host, sha256Hex: endpoint.ca!),
    ]) {
      await expectLater(
        StunConnection.connect(
          endpoint.uri,
          bindAddress: _host,
          dtls: rejected.connect,
          timeout: _deadline,
        ),
        throwsA(isA<HandshakeException>()),
      );
    }
  });

  test(
    'DTLS rejects a different leaf pin without falling back to UDP',
    () async {
      final endpoint = await _endpoint(pion);
      final wrong = endpoint.pin.replaceRange(
        0,
        1,
        endpoint.pin.startsWith('0') ? '1' : '0',
      );
      final provider = PinnedStunDtls(
        host: endpoint.uri.host,
        sha256Hex: wrong,
      );
      await expectLater(
        StunConnection.connect(
          endpoint.uri,
          bindAddress: _host,
          dtls: provider.connect,
          timeout: _deadline,
        ),
        throwsA(isA<HandshakeException>()),
      );
    },
  );

  test(
    'two relay-only ICE agents exchange data through Pion TURN over DTLS',
    () async {
      final endpoint = await _endpoint(pion, turn: true);
      final provider = PinnedStunDtls(
        host: endpoint.uri.host,
        sha256Hex: endpoint.pin,
      );
      final config = WebRtcConfiguration(
        iceTransportPolicy: IceTransportPolicy.relay,
        bindAddresses: [_host],
        iceServers: [
          IceServer(
            urls: [endpoint.uri.toString()],
            username: endpoint.user,
            credential: endpoint.secret,
            dtlsDialer: provider.connect,
          ),
        ],
        connectionTimeout: _deadline,
        gatherTimeout: _deadline,
      );
      final fromA = Completer<Uint8List>();
      final fromB = Completer<Uint8List>();
      final a = IceAgent(configuration: config, onDatagram: fromB.complete);
      final b = IceAgent(configuration: config, onDatagram: fromA.complete);
      addTearDown(a.close);
      addTearDown(b.close);
      final [ca, cb] = await Future.wait([a.gather(), b.gather()]);
      expect(ca.single.type, IceCandidateType.relay);
      expect(cb.single.type, IceCandidateType.relay);
      expect(ca.single.port, isNot(cb.single.port));
      a.start(
        remoteUfrag: b.ufrag,
        remotePassword: b.password,
        candidates: cb,
        role: IceRole.controlling,
      );
      b.start(remoteUfrag: a.ufrag, remotePassword: a.password, candidates: ca);
      final [ab, ba] = await Future.wait([a.connected, b.connected]);
      expect(ab.local.port, ca.single.port);
      expect(ab.remote.port, cb.single.port);
      expect(ba.local.port, cb.single.port);
      expect(ba.remote.port, ca.single.port);
      final left = Uint8List.fromList([23, 1, 2, 3, 4, 5]);
      final right = Uint8List.fromList([23, 6, 7, 8, 9]);
      a.send(left);
      b.send(right);
      expect(await fromA.future.timeout(_deadline), left);
      expect(await fromB.future.timeout(_deadline), right);
    },
  );
}
