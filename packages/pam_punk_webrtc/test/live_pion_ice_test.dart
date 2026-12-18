import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:test/test.dart';

import '../tool/harness_ice.dart' show harnessAddress;

void main() {
  final pion = Platform.environment['PION_INTEROP'];
  if (pion == null) {
    test(
      'Live standalone Pion ICE',
      () {},
      skip: 'Set PION_INTEROP to the reference harness executable',
    );
    return;
  }

  final mdns = Platform.environment['PION_MDNS_INTERFACE'];
  if (mdns != null) {
    test('Dart and Pion use only masked host candidates on a private IPv4 interface', () async {
      final ip = await harnessAddress(['--interface', mdns]);
      await _exchange(pion, 'udp-mdns', ip: ip);
    });
    test('Dart resolves Pion mDNS signaled before gathering without a peer-initiated check', () async {
      final ip = await harnessAddress(['--interface', mdns]);
      await _exchange(pion, 'udp-mdns', ip: ip, resolveFirst: true);
    });
  }
  test('Dart dials a passive Pion ICE-TCP candidate', () {
    return _exchange(pion, 'tcp-passive', tcp: IceTcpType.active);
  });
  test('Dart accepts an active Pion ICE-TCP connection', () {
    return _exchange(pion, 'tcp-active', tcp: IceTcpType.passive);
  });
  test('Dart controls ICE against Pion ICE-lite', () {
    return _exchange(pion, 'udp-lite');
  });
  test(
    'Two explicitly signaled ICE-lite peers exchange UDP without checks',
    () {
      return _exchange(pion, 'udp-lite', lite: true);
    },
  );
  test('Pion controls ICE against Dart ICE-lite', () {
    return _exchange(pion, 'udp-controlling', lite: true);
  });
  for (final role in IceRole.values) {
    test('Pion and Dart resolve a ${role.name} role conflict', () {
      return _exchange(pion, 'udp-${role.name}', conflict: true);
    });
  }
  test(
    'Dart automatically moves to the faster Pion UDP socket after trickle',
    () {
      return _exchange(pion, 'udp-auto');
    },
  );
  test('Dart renominates a second Pion UDP socket and exchanges data', () {
    return _exchange(pion, 'udp-renominate');
  });
}

Future<void> _exchange(
  String pion,
  String mode, {
  IceTcpType? tcp,
  bool lite = false,
  bool conflict = false,
  InternetAddress? ip,
  bool resolveFirst = false,
}) async {
  final process = await Process.start(pion, [
    '-ice',
    mode,
    '-timeout',
    '15s',
    if (ip != null) ...['-interface', ip.address],
  ]);
  process.stdin.done.ignore();
  final log = process.stderr.listen(stderr.add);
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  addTearDown(() async {
    process.kill();
    await process.exitCode;
    await lines.cancel();
    await log.cancel();
  });
  Future<Map<String, dynamic>> read() async {
    if (!await lines.moveNext().timeout(const Duration(seconds: 5))) {
      throw StateError('Pion closed the ICE signaling pipe');
    }
    return jsonDecode(lines.current) as Map<String, dynamic>;
  }

  final offer = await read();
  final remoteUfrag = offer['ufrag'] as String;
  final remote = [
    for (final line in offer['candidates'] as List)
      IceCandidate.parse(line as String, ufrag: remoteUfrag),
  ];
  final remoteRole = IceRole.values.byName(offer['role'] as String);
  final remoteLite = offer['lite'] as bool;
  final automatic = mode == 'udp-auto';
  final renomination = automatic || mode == 'udp-renominate';
  expect(remoteLite, mode == 'udp-lite');
  if (tcp == IceTcpType.passive) {
    // Pion creates its active candidate when it learns the passive endpoint.
    expect(remote, isEmpty);
  } else if (tcp == IceTcpType.active) {
    expect(remote.single.tcpType, IceTcpType.passive);
  } else {
    expect(remote, hasLength(renomination ? 2 : 1));
  }

  final role = conflict
      ? remoteRole
      : remoteRole == IceRole.controlling
      ? IceRole.controlled
      : IceRole.controlling;
  final inbox = StreamController<Uint8List>.broadcast();
  final packets = StreamIterator(inbox.stream);
  final agent = IceAgent(
    configuration: WebRtcConfiguration(
      bindAddresses: [ip ?? InternetAddress.loopbackIPv4],
      remoteIpFilter: ip == null ? null : (address) => address == ip,
      mdnsMode: ip == null ? IceMdnsMode.queryOnly : IceMdnsMode.queryAndGather,
      networkTypes: {tcp == null ? IceNetworkType.udp4 : IceNetworkType.tcp4},
      tcpType: tcp,
      lite: lite,
      allowLitePair: lite && remoteLite,
      renomination: renomination,
      automaticRenominationInterval: automatic
          ? const Duration(milliseconds: 250)
          : null,
      connectionTimeout: const Duration(seconds: 8),
    ),
    onDatagram: inbox.add,
    onError: inbox.addError,
  );
  addTearDown(() async {
    await agent.close();
    await packets.cancel();
    await inbox.close();
  });
  void start() => agent.start(
    remoteUfrag: remoteUfrag,
    remotePassword: offer['password'] as String,
    candidates: automatic
        ? remote.where((c) => c.foundation == 'alternate').toList()
        : remote,
    role: role,
    remoteLite: remoteLite,
  );
  if (resolveFirst) start();
  final local = await agent.gather();
  if (ip != null) {
    expect(local.single.isMdns, isTrue);
    expect(remote.single.isMdns, isTrue);
  }
  process.stdin.writeln(
    jsonEncode({
      'ufrag': agent.ufrag,
      'password': agent.password,
      'candidates': [
        if (!resolveFirst)
          for (final c in local) c.toSdp().replaceFirst('a=candidate:', ''),
      ],
      'lite': lite,
      'role': role.name,
    }),
  );
  await process.stdin.flush();
  if (!resolveFirst) start();
  final pair = await agent.connected;
  if (resolveFirst) {
    expect(pair.remote.type, IceCandidateType.host);
    expect(pair.remote.address, ip!.address);
  }
  expect(pair.local.tcpType, tcp);
  expect(pair.remote.isTcp, tcp != null);
  if (!conflict) expect(agent.role, role);
  if (lite) expect(pair.requestsSent, 0);
  if (lite && remoteLite) {
    expect((await read())['type'], 'ready');
    expect(pair.requestsReceived, 0);
    expect(pair.responsesReceived, 0);
  }
  if (!lite) expect(pair.responsesReceived, greaterThan(0));

  Future<void> echo(int size) async {
    final data = Uint8List.fromList(
      List.generate(size, (i) => (i * 47 + 23) & 255),
    );
    final incoming = packets.moveNext();
    agent.send(data);
    expect(await incoming.timeout(const Duration(seconds: 3)), isTrue);
    expect(packets.current, data);
  }

  await echo(1153);
  final ports = [pair.remote.port];
  if (automatic) {
    expect(pair.remote.foundation, 'alternate');
    final fast = remote.singleWhere((c) => c.port != pair.remote.port);
    final changed = agent.selectedPairs.firstWhere(
      (p) => p.remote.port == fast.port,
    );
    agent.addRemoteCandidate(fast);
    final next = await changed.timeout(const Duration(seconds: 4));
    expect(next.remote.type, IceCandidateType.host);
    expect(next.roundTripTime!, lessThan(pair.roundTripTime!));
    ports.add(next.remote.port);
    await echo(37);
  } else if (renomination) {
    final alternate = agent.checklist.singleWhere(
      (route) => route.remote.port != pair.remote.port,
    );
    final next = await agent
        .renominate(alternate)
        .timeout(const Duration(seconds: 3));
    expect(next.remote.port, alternate.remote.port);
    expect(agent.selectedPair!.remote.port, next.remote.port);
    ports.add(next.remote.port);
    await echo(37);
  }
  process.stdin.writeln('{"type":"done"}');
  await process.stdin.close();
  final report = await read();
  expect(report['network'], tcp == null ? 'udp4' : 'tcp4');
  if (tcp != null) expect(report['tcpType'], mode.substring(4));
  if (tcp != IceTcpType.passive) expect(report['localPorts'], ports);
  expect(report['bytes'], 1153 + (renomination ? 37 : 0));
  expect(await process.exitCode.timeout(const Duration(seconds: 3)), 0);
}
