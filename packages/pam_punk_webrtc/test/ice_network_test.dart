import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/src/ice/transport.dart' show UdpTransport;
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _ip = InternetAddress.loopbackIPv4;
const _timeout = Duration(seconds: 4);

final class _Socket implements IceTransport, IcePacketMetadata {
  _Socket(this.udp);
  final UdpTransport udp;
  late void Function(Object) fail;
  @override
  IceEcn? currentEcn;
  @override
  InternetAddress get address => udp.address;
  @override
  int get port => udp.port;
  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    fail = onError;
    udp.listen((bytes, ip, port) {
      currentEcn = IceEcn.ce;
      onPacket(bytes, ip, port);
      currentEcn = null;
    }, onError);
  }

  @override
  void send(Uint8List bytes, InternetAddress ip, int port) =>
      udp.send(bytes, ip, port);
  @override
  Future<void> close() => udp.close();
}

final class _Network extends IceNetwork {
  final sockets = <_Socket>[];
  int lookups = 0;
  @override
  Future<Map<InternetAddress, String>> interfaces() async => {_ip: 'virtual'};
  @override
  Future<List<InternetAddress>> lookup(String host) async {
    expect(host, 'stun.test');
    lookups++;
    return [_ip];
  }

  @override
  Future<IceTransport> bindUdp(InternetAddress ip, int port) async {
    final socket = _Socket(await UdpTransport.bind(ip, port: port));
    sockets.add(socket);
    return socket;
  }
}

IceAgent _agent(
  _Network net, {
  List<IceAddressRewriteRule> rules = const [],
  bool automatic = false,
}) {
  final a = IceAgent(
    configuration: WebRtcConfiguration(
      network: net,
      networkTypes: {IceNetworkType.udp4},
      includeLoopback: true,
      interfaceFilter: (name) => name == 'virtual',
      addressRewriteRules: rules,
      checkInterval: const Duration(milliseconds: 20),
      renomination: true,
      automaticRenominationInterval: automatic
          ? const Duration(milliseconds: 100)
          : null,
    ),
  );
  addTearDown(a.close);
  return a;
}

void main() {
  test('Losing one interface during STUN leaves other routes usable', () async {
    final network = _Network();
    final other = InternetAddress('127.0.0.2');
    final server = await RawDatagramSocket.bind(_ip, 0);
    addTearDown(server.close);
    server.writeEventsEnabled = false;
    final sub = server.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = server.receive()!;
      if (packet.address == other) {
        network.sockets
            .singleWhere((socket) => socket.address == other)
            .fail(const SocketException('interface removed'));
        return;
      }
      final request = StunMessage.decode(packet.data);
      server.send(
        request.success(_ip, 18000).bytes,
        packet.address,
        packet.port,
      );
    });
    addTearDown(sub.cancel);
    final agent = IceAgent(
      configuration: WebRtcConfiguration(
        network: network,
        bindAddresses: [_ip, other],
        networkTypes: {IceNetworkType.udp4},
        iceServers: [
          IceServer(urls: ['stun:127.0.0.1:${server.port}']),
        ],
      ),
    );
    addTearDown(agent.close);
    final candidates = await agent.gather().timeout(_timeout);
    expect(candidates.map((c) => c.type), [
      IceCandidateType.host,
      IceCandidateType.srflx,
    ]);
    expect(candidates.first.address, _ip.address);
    expect(agent.state, IceConnectionState.ready);
  });

  for (final type in [
    IceCandidateType.host,
    IceCandidateType.srflx,
    IceCandidateType.relay,
  ]) {
    test(
      'Trickle replaces the selected peer-reflexive address with ${type.name}',
      () async {
        final a = _agent(_Network());
        final b = _agent(_Network());
        final ca = (await a.gather()).single;
        final cb = (await b.gather()).single;
        a.startAccept(b.ufrag, b.password);
        b.addRemoteCandidate(ca);
        b.startDial(a.ufrag, a.password);
        await Future.wait([a.connected, b.connected]).timeout(_timeout);
        a.send(Uint8List.fromList([8]));
        expect(await b.connection.read(), [8]);
        final before = a.selectedPair!;
        expect(before.remote.type, IceCandidateType.prflx);
        final replacement = IceCandidate(
          foundation: 'signaled',
          type: type,
          address: cb.address,
          port: cb.port,
          priority: IceCandidate.priorityFor(type),
        );
        final event = a.selectedPairs.firstWhere(
          (p) => p.remote == replacement,
        );
        a.addRemoteCandidate(replacement);
        final after = await event.timeout(_timeout);
        expect(a.remoteCandidates.single, replacement);
        expect(a.checklist.single.remote, replacement);
        expect(before.remote.type, IceCandidateType.prflx);
        expect(after.priority, before.priority);
        expect(after.id, before.id);
        expect(after.lastPacketSentTimestamp, before.lastPacketSentTimestamp);
        expect(after.bytesSent, 1);
        a.sendToPair(before, Uint8List.fromList([9]));
        expect(await b.connection.read().timeout(_timeout), [9]);
        expect(() => b.sendToPair(before, Uint8List(1)), throwsStateError);
      },
    );
  }
  test(
    'Trickled host checks finish while an optional STUN server is silent',
    () async {
      final silent = await RawDatagramSocket.bind(_ip, 0);
      addTearDown(silent.close);
      final a = IceAgent(
        configuration: WebRtcConfiguration(
          bindAddresses: [_ip],
          networkTypes: {IceNetworkType.udp4},
          checkInterval: const Duration(milliseconds: 25),
          gatherTimeout: const Duration(milliseconds: 850),
          iceServers: [
            IceServer(urls: ['stun:127.0.0.1:${silent.port}']),
          ],
        ),
      );
      final b = _agent(_Network());
      addTearDown(a.close);
      final aSub = a.candidates.listen((c) {
        if (c != null) b.addRemoteCandidate(c);
      });
      final bSub = b.candidates.listen((c) {
        if (c != null) a.addRemoteCandidate(c);
      });
      addTearDown(aSub.cancel);
      addTearDown(bSub.cancel);
      a.startDial(b.ufrag, b.password);
      final gathers = Future.wait([a.gather(), b.gather()]);
      b.startAccept(a.ufrag, a.password);
      await Future.wait([a.connected, b.connected]).timeout(_timeout);
      expect(a.gatheringState, IceGatheringState.gathering);
      a.send(Uint8List.fromList([7]));
      expect(await b.connection.read().timeout(_timeout), [7]);
      await gathers;
      expect(a.gatheringState, IceGatheringState.complete);
      expect(a.state, IceConnectionState.connected);
    },
  );
  test('A delayed first Binding response wins after a fresh retry', () async {
    const password = 'testCredential00000000000000000';
    final listener = await RawDatagramSocket.bind(_ip, 0);
    listener.writeEventsEnabled = false;
    addTearDown(listener.close);
    final a = _agent(_Network());
    final checks = <StunMessage>[];
    listener.listen((event) {
      final packet = listener.receive();
      if (packet == null) return;
      final message = StunMessage.decode(packet.data);
      expect(message.checkIntegrity(password), isTrue);
      StunMessage? reply;
      if (message.useCandidate) {
        reply = message;
      } else {
        checks.add(message);
        if (checks.length == 2) reply = checks.first;
      }
      if (reply != null) {
        final success = reply.success(
          packet.address,
          packet.port,
          password: password,
        );
        listener.send(success.bytes, packet.address, packet.port);
      }
    });
    final local = (await a.gather()).single;
    a.addRemoteCandidate(
      IceCandidate(
        foundation: 'remote',
        address: _ip.address,
        port: listener.port,
        priority: local.priority,
        type: IceCandidateType.host,
      ),
    );
    await a.dial('peer', password).timeout(_timeout);
    expect(checks.length, greaterThanOrEqualTo(2));
    expect(
      checks.first.transactionId,
      isNot(orderedEquals(checks[1].transactionId)),
    );
    expect(a.selectedPair!.requestsSent, greaterThanOrEqualTo(3));
    expect(a.selectedPair!.responsesReceived, 2);
  });

  test(
    'Passive TCP accepts a single authenticated check sent before start',
    () async {
      final mux = await IceTcpMux.bind(_ip);
      addTearDown(mux.close);
      final a = IceAgent(
        configuration: WebRtcConfiguration(
          networkTypes: {IceNetworkType.tcp4},
          tcpType: IceTcpType.passive,
          bindAddresses: [_ip],
          tcpMuxes: [mux],
          lite: true,
        ),
      );
      addTearDown(a.close);
      await a.gather();
      final socket = await Socket.connect(_ip, mux.port);
      addTearDown(socket.destroy);
      final check = StunMessage.bindingRequest(
        username: '${a.ufrag}:peer',
        password: a.password,
        priority: 100,
        iceControlling: 42,
        useCandidate: true,
      );
      socket.add([
        check.bytes.length >> 8,
        check.bytes.length & 255,
        ...check.bytes,
      ]);
      await socket.flush();
      await Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return mux.pendingConnections == 0;
      }).timeout(_timeout);
      a.startAccept('peer', 'testCredential00000000000000000');
      final pair = await a.connected.timeout(_timeout);
      expect(pair.remote.port, socket.port);
      expect(pair.requestsReceived, 1);
      expect(pair.responsesSent, 1);
      expect(mux.pendingConnections, 0);
    },
  );

  test('UpdateOptions swaps server lists for the next round with stable host options', () async {
    final listener = await RawDatagramSocket.bind(_ip, 0);
    listener.writeEventsEnabled = false;
    addTearDown(listener.close);
    listener.listen((event) {
      final p = listener.receive();
      if (p == null) return;
      final reply = StunMessage.decode(p.data).success(p.address, p.port);
      listener.send(reply.bytes, p.address, p.port);
    });
    final net = _Network();
    final a = _agent(net);
    expect(a.gatheringState, IceGatheringState.initial);
    final servers = [
      IceServer(urls: ['stun:stun.test:${listener.port}']),
    ];
    a.updateOptions(iceServers: servers);
    servers.clear();
    final initial = a.gather();
    expect(a.gatheringState, IceGatheringState.gathering);
    await initial;
    expect(a.gatheringState, IceGatheringState.complete);
    expect(a.stunResponses, 1);
    expect(net.lookups, 1);
    final port = a.localCandidates.single.port;
    a.updateOptions(iceServers: []);
    expect(a.localCandidates.single.port, port);
    expect(a.configuration.network, same(net));
    await a.restart();
    expect(net.lookups, 1);
    expect(a.stunResponses, 0);
    expect(net.sockets, hasLength(2));
    expect(a.configuration.gatheringPolicy, IceGatheringPolicy.once);
    expect(
      WebRtcConfiguration(gatheringPolicy: IceGatheringPolicy.continually)
          .networkMonitorInterval,
      const Duration(seconds: 2),
    );
    await a.close();
    expect(() => a.updateOptions(iceServers: []), throwsStateError);
  });

  test(
    'Explicit local mappings win, then interface plus CIDR, then earliest tie',
    () async {
      IceAddressRewriteRule rule(
        int suffix, {
        bool exact = false,
        bool nic = false,
        bool cidr = false,
      }) => IceAddressRewriteRule(
        external: [InternetAddress('192.0.2.$suffix')],
        local: exact ? _ip : null,
        interfaceName: nic ? 'virtual' : null,
        cidr: cidr ? '127.0.0.0/8' : null,
      );
      final rules = [
        rule(1),
        rule(2, nic: true),
        rule(3, nic: true, cidr: true),
        rule(4, nic: true, cidr: true),
        rule(5, exact: true),
        rule(6, exact: true),
      ];
      for (final (count, winner) in [(6, 5), (4, 3), (2, 2), (1, 1)]) {
        final a = _agent(_Network(), rules: rules.take(count).toList());
        expect((await a.gather()).single.address, '192.0.2.$winner');
      }
    },
  );

  test(
    'StartDial and StartAccept expose correlated timestamps and per-packet ECN',
    () async {
      final a = _agent(_Network());
      final b = _agent(_Network());
      final ca = (await a.gather()).single;
      final cb = (await b.gather()).single;
      a.addRemoteCandidate(cb);
      b.addRemoteCandidate(ca);
      final first = a.startDial(b.ufrag, b.password);
      final second = b.startAccept(a.ufrag, a.password);
      await Future.wait([a.connected, b.connected]).timeout(_timeout);
      final origin = first.selectedPair!;
      expect(origin.localCandidateId, a.localCandidateStats.single.id);
      expect(origin.remoteCandidateId, a.remoteCandidateStats.single.id);
      expect(a.localCandidateStats.single.networkType, IceNetworkType.udp4);
      expect(first.localAddress, ca);
      expect(first.remoteAddress, cb);
      expect(origin.firstRequestTimestamp, isNotNull);
      expect(origin.firstResponseTimestamp, isNotNull);
      expect(
        origin.lastRequestTimestamp!.isBefore(origin.firstRequestTimestamp!),
        isFalse,
      );
      expect(
        origin.lastResponseTimestamp!.isBefore(origin.firstResponseTimestamp!),
        isFalse,
      );
      expect(second.selectedPair!.firstRequestReceivedTimestamp, isNotNull);
      expect(second.selectedPair!.lastRequestReceivedTimestamp, isNotNull);
      first.write(Uint8List.fromList([3]));
      final packet = await second.readWithAttributes().timeout(_timeout);
      expect(packet.ecn, IceEcn.ce);
      expect(packet.pair.lastPacketReceivedTimestamp, isNotNull);
      expect(first.selectedPair!.lastPacketSentTimestamp, isNotNull);
      expect(origin.lastPacketSentTimestamp, isNull);
      expect(packet.pair.remoteCandidateId, b.remoteCandidateStats.single.id);
    },
  );

  test(
    'Losing a local socket triggers authenticated failover to a second socket',
    () async {
      final net = _Network();
      final a = _agent(net, automatic: true);
      final b = _agent(_Network());
      final extra = _Socket(await UdpTransport.bind(_ip));
      await a.addVirtualCandidate(
        IceCandidate(
          foundation: 'extra',
          type: IceCandidateType.host,
          address: _ip.address,
          port: extra.port,
          priority: IceCandidate.priorityFor(
            IceCandidateType.host,
            localPreference: 100,
          ),
        ),
        extra,
      );
      final ca = await a.gather();
      expect(ca, hasLength(2));
      final cb = await b.gather();
      a.start(
        remoteUfrag: b.ufrag,
        remotePassword: b.password,
        candidates: cb,
        role: IceRole.controlling,
      );
      b.start(remoteUfrag: a.ufrag, remotePassword: a.password, candidates: ca);
      await Future.wait([a.connected, b.connected]).timeout(_timeout);
      final current = a.selectedPair!;
      final lost = [
        extra,
        ...net.sockets,
      ].singleWhere((s) => s.port == current.local.port);
      final changedA = a.selectedPairs.firstWhere(
        (p) => p.local.port != lost.port,
      );
      final changedB = b.selectedPairs.firstWhere(
        (p) => p.remote.port != lost.port,
      );
      lost.fail(const SocketException('interface removed'));
      expect(a.state, IceConnectionState.disconnected);
      expect(() => a.send(Uint8List(1)), throwsStateError);
      final changed = await Future.wait([changedA, changedB]).timeout(_timeout);
      expect(changed.first.local.port, changed.last.remote.port);
      expect(a.state, IceConnectionState.connected);
      expect(
        a.checklist.singleWhere((p) => p.id == current.id).state,
        IcePairState.failed,
      );
      a.send(Uint8List.fromList([5, 6]));
      expect(await b.connection.read().timeout(_timeout), [5, 6]);
    },
  );
}
