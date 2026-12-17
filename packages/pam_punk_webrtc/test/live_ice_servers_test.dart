import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

// A helper owns ephemeral listeners. Keep its stdin open until all
// agents have closed so that TURN allocations can be released normally.
Future<IceServer> _server(
  String pion,
  String scheme,
  InternetAddress address, {
  String transport = 'udp',
  bool trustTestCa = true,
}) async {
  final process = await Process.start(File(pion).absolute.path, [
    '-$scheme',
    if (!address.isLoopback) ...['-interface', address.address],
    '-timeout',
    '30s',
  ]);
  final diagnostics = process.stderr.transform(utf8.decoder).join();
  process.stdin.done.ignore();
  addTearDown(() async {
    try {
      await process.stdin.close();
      final code = await process.exitCode.timeout(const Duration(seconds: 3));
      expect(code, 0, reason: await diagnostics);
    } finally {
      process.kill();
      await process.exitCode;
    }
  });
  final line = await process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(const Duration(seconds: 5));
  final info = jsonDecode(line) as Map<String, dynamic>;
  final tls = transport == 'tls';
  final port = info[transport == 'udp' ? 'port' : '${transport}Port'] as int;
  final context = tls ? SecurityContext() : null;
  if (context != null && trustTestCa) {
    context.setTrustedCertificatesBytes(utf8.encode(info['caPem'] as String));
  }
  return IceServer(
    urls: [
      '${tls ? 'turns' : scheme}:${address.address}:$port${transport == 'tcp' ? '?transport=tcp' : ''}',
    ],
    securityContext: context,
    username: info['username'] as String?,
    credential: info['password'] as String?,
  );
}

Future<void> _checkBinding(String pion, InternetAddress address) async {
  final server = await _server(pion, 'stun', address);
  final agent = IceAgent(
    configuration: WebRtcConfiguration(
      bindAddresses: [address],
      iceServers: [server],
      iceTransportPolicy: IceTransportPolicy.directOnly,
    ),
    onDatagram: (_) => fail('A STUN response escaped the ICE transport'),
  );
  addTearDown(agent.close);
  final candidates = await agent.gather();
  expect(agent.gatheringErrors, isEmpty);
  expect(agent.stunResponses, greaterThan(0));
  // With no NAT the mapped endpoint is the host itself. A successful
  // discovery must not add a second candidate for the same socket.
  expect(candidates, hasLength(1));
  expect(candidates.single.type, IceCandidateType.host);
  expect(candidates.single.address, address.address);
}

bool _private(InternetAddress address) {
  final ip = address.rawAddress;
  return ip[0] == 10 ||
      (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
      (ip[0] == 192 && ip[1] == 168);
}

void main() {
  final pion = Platform.environment['PION_INTEROP'];
  if (pion == null) {
    test(
      'Live Pion ICE servers',
      () {},
      skip: 'Set PION_INTEROP to the receiver executable',
    );
    return;
  }
  final loopback = InternetAddress.loopbackIPv4;

  test(
    'STUN Binding against Pion deduplicates the mapped host',
    () => _checkBinding(pion, loopback),
  );

  test('Pion STUN and Dart use the same private IPv4 interface', () async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final ip = interfaces
        .expand((i) => i.addresses)
        .where(_private)
        .firstOrNull;
    if (ip == null) {
      markTestSkipped('No private IPv4 interface');
      return;
    }
    await _checkBinding(pion, ip);
  });

  test(
    'default gathering discovers host interfaces without a bind override',
    () async {
      final interfaces = await NetworkInterface.list();
      if (interfaces.expand((nic) => nic.addresses).isEmpty) {
        markTestSkipped('No external network interface');
        return;
      }
      final agent = IceAgent(onDatagram: (_) {});
      addTearDown(agent.close);
      final candidates = await agent.gather();
      expect(candidates, isNotEmpty);
      for (final candidate in candidates) {
        final ip = InternetAddress(candidate.address);
        expect(candidate.type, IceCandidateType.host);
        expect(ip.isLoopback, isFalse);
        expect(ip.isLinkLocal, isFalse);
        expect(interfaces.expand((nic) => nic.addresses), contains(ip));
      }
    },
  );

  test('Relay-only gathering fails on a wrong Pion TURN password', () async {
    final server = await _server(pion, 'turn', loopback);
    final agent = IceAgent(
      configuration: WebRtcConfiguration(
        bindAddresses: [loopback],
        iceTransportPolicy: IceTransportPolicy.relay,
        iceServers: [
          IceServer(
            urls: ['turn:127.0.0.1:${server.urls.single.port}'],
            username: server.username,
            credential: 'incorrect',
          ),
        ],
      ),
      onDatagram: (_) => fail('Unexpected application data'),
    );
    addTearDown(agent.close);
    await expectLater(agent.gather(), throwsA(isA<SocketException>()));
  });

  test(
    'TURN over TLS rejects a certificate outside the configured roots',
    () async {
      final server = await _server(
        pion,
        'turn',
        loopback,
        transport: 'tls',
        trustTestCa: false,
      );
      final agent = IceAgent(
        configuration: WebRtcConfiguration(
          bindAddresses: [loopback],
          iceTransportPolicy: IceTransportPolicy.relay,
          iceServers: [server],
        ),
        onDatagram: (_) => fail('Unexpected application data'),
      );
      addTearDown(agent.close);
      await expectLater(agent.gather(), throwsA(isA<SocketException>()));
      expect(agent.gatheringErrors.join(), contains('HandshakeException'));
    },
  );

  for (final blocked in [false, true]) {
    test(
      'ICE with all candidates selects ${blocked ? 'TURN when hosts are unreachable' : 'a working direct route'}',
      () async {
        final server = await _server(pion, 'turn', loopback);
        final received = Completer<Uint8List>();
        final a = IceAgent(
          configuration: WebRtcConfiguration(bindAddresses: [loopback]),
          onDatagram: (_) {},
        );
        final b = IceAgent(
          configuration: WebRtcConfiguration(
            bindAddresses: [loopback],
            iceServers: [server],
          ),
          onDatagram: received.complete,
        );
        addTearDown(a.close);
        addTearDown(b.close);
        final local = await a.gather();
        final remote = await b.gather();
        expect(remote.map((c) => c.type), [
          IceCandidateType.host,
          IceCandidateType.relay,
        ]);
        // A silent endpoint models an unreachable host. Its IP still allows
        // TURN to install the permission needed to receive the first check.
        final sink = await RawDatagramSocket.bind(
          loopback,
          0,
          reuseAddress: false,
        );
        addTearDown(sink.close);
        final silent = IceCandidate(
          address: loopback.address,
          port: sink.port,
          foundation: 'silent',
          type: IceCandidateType.host,
          priority: IceCandidate.priorityFor(IceCandidateType.host),
        );
        a.start(
          remoteUfrag: b.ufrag,
          remotePassword: b.password,
          candidates: blocked ? [silent, remote.last] : remote,
          role: IceRole.controlling,
        );
        b.start(
          remoteUfrag: a.ufrag,
          remotePassword: a.password,
          candidates: blocked ? [silent] : local,
        );
        final [ab, ba] = await Future.wait([a.connected, b.connected])
            .timeout(const Duration(seconds: 8));
        final expected = blocked
            ? IceCandidateType.relay
            : IceCandidateType.host;
        expect(ab.remote.type, expected);
        expect(ba.local.type, expected);
        expect(a.checklist.first.requestsSent, isPositive);
        final data = Uint8List.fromList([23, 1, 2, 3, 4, 5]);
        a.send(data);
        expect(await received.future.timeout(const Duration(seconds: 3)), data);
      },
    );
  }

  for (final transport in ['udp', 'tcp', 'tls']) {
    test(
      'Two relay-only Dart agents exchange datagrams through Pion TURN over $transport',
      () async {
        final server = await _server(
          pion,
          'turn',
          loopback,
          transport: transport,
        );
        final config = WebRtcConfiguration(
          bindAddresses: [loopback],
          iceTransportPolicy: IceTransportPolicy.relay,
          iceServers: [server],
          connectionTimeout: const Duration(seconds: 10),
        );
        final atA = Completer<Uint8List>();
        final atB = Completer<Uint8List>();
        final a = IceAgent(configuration: config, onDatagram: atA.complete);
        final b = IceAgent(configuration: config, onDatagram: atB.complete);
        addTearDown(a.close);
        addTearDown(b.close);
        final ca = await a.gather();
        final cb = await b.gather();
        expect(ca.single.type, IceCandidateType.relay);
        expect(cb.single.type, IceCandidateType.relay);
        expect(ca.single.port, isNot(cb.single.port));
        a.start(
          remoteUfrag: b.ufrag,
          remotePassword: b.password,
          candidates: cb,
          role: IceRole.controlling,
        );
        b.start(
          remoteUfrag: a.ufrag,
          remotePassword: a.password,
          candidates: ca,
        );
        for (final pair in await Future.wait([a.connected, b.connected])) {
          expect(pair.local.type, IceCandidateType.relay);
          expect(pair.remote.type, IceCandidateType.relay);
        }
        // ICE passes DTLS records through as opaque bytes.
        Uint8List packet(int value) => Uint8List.fromList([
          23,
          0xfe,
          0xfd,
          0,
          1,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
          1,
          value,
        ]);
        final fromA = packet(0xab);
        final fromB = packet(0xba);
        a.send(fromA);
        b.send(fromB);
        expect(await atA.future.timeout(const Duration(seconds: 3)), fromB);
        expect(await atB.future.timeout(const Duration(seconds: 3)), fromA);
      },
    );
  }
}
