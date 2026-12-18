import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

/// The harness pins one local interface to keep the run reproducible. The
/// package itself uses all usable interfaces by default.
Future<InternetAddress> harnessAddress(List<String> args) async {
  if (args.length < 2 || args[args.length - 2] != '--interface') {
    return InternetAddress.loopbackIPv4;
  }
  final value = args.removeLast();
  args.removeLast();
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: true,
  );
  for (final address in interfaces.expand((i) => i.addresses)) {
    final ip = address.rawAddress;
    final private =
        ip[0] == 10 ||
        (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
        (ip[0] == 192 && ip[1] == 168);
    if (value == address.address || (value == 'auto' && private)) {
      return address;
    }
  }
  throw ArgumentError('No matching local IPv4 interface');
}

Map<String, Object> describeIce(WebRtcPeer peer) {
  final pair = peer.selectedPair!;
  final urls = peer.configuration.iceServers.expand((s) => s.urls);
  return {
    'role': peer.iceRole.name,
    'protocol': pair.local.isTcp ? 'tcp' : 'udp',
    if (pair.local.type == IceCandidateType.relay && urls.length == 1)
      'turnTransport': urls.single.isSecure
          ? (urls.single.transport == 'udp' ? 'dtls' : 'tls')
          : urls.single.transport,
    'localType': pair.local.type.name,
    'remoteType': pair.remote.type.name,
    'loopback': InternetAddress(pair.local.address).isLoopback,
    'checks': pair.requestsSent,
    'responses': pair.responsesReceived,
  };
}

String? harnessRelay(List<String> args, {bool allowTls = false}) {
  if (args.isEmpty) return null;
  final transport = switch (args.last) {
    '--relay' => 'udp',
    '--relay-tcp' => 'tcp',
    '--relay-tls' when allowTls => 'tls',
    '--relay-dtls' when allowTls => 'dtls',
    _ => null,
  };
  if (transport != null) args.removeLast();
  return transport;
}

/// Start an isolated TURN server with a fresh password for this transfer.
/// Its permissions are restricted to the loopback interface.
Future<T> withPionTurn<T>(
  String pion,
  Future<T> Function(WebRtcConfiguration) run, {
  String transport = 'udp',
}) async {
  final server = await Process.start(File(pion).absolute.path, [
    '-turn',
    '-timeout',
    '75s',
  ]);
  final errors = server.stderr.listen(stderr.add);
  server.stdin.done.ignore();
  try {
    final line = await server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 5));
    final info = jsonDecode(line) as Map<String, dynamic>;
    final url = switch (transport) {
      'udp' => 'turn:127.0.0.1:${info["port"]}',
      'tcp' => 'turn:127.0.0.1:${info["tcpPort"]}?transport=tcp',
      'tls' => 'turns:127.0.0.1:${info["tlsPort"]}',
      'dtls' => 'turns:127.0.0.1:${info["dtlsPort"]}?transport=udp',
      _ => throw ArgumentError.value(transport, 'transport'),
    };
    // Only this helper process supplies the test CA. No global trust changes.
    final context = transport == 'tls' ? SecurityContext() : null;
    context?.setTrustedCertificatesBytes(utf8.encode(info['caPem'] as String));
    final config = WebRtcConfiguration(
      bindAddresses: [InternetAddress.loopbackIPv4],
      iceTransportPolicy: IceTransportPolicy.relay,
      iceServers: [
        IceServer(
          urls: [url],
          securityContext: context,
          dtlsDialer: transport == 'dtls'
              ? PinnedStunDtls(
                  host: '127.0.0.1',
                  sha256Hex: info['dtlsSha256'] as String,
                ).connect
              : null,
          username: info['username'] as String,
          credential: info['password'] as String,
        ),
      ],
    );
    return await run(config);
  } finally {
    try {
      await server.stdin.close();
      await server.exitCode.timeout(const Duration(seconds: 3));
    } finally {
      server.kill();
      await server.exitCode;
      await errors.cancel();
    }
  }
}
