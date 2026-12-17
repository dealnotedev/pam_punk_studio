import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/src/ice/transport.dart' show UdpTransport;
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _loopback = InternetAddress.loopbackIPv4;
const _deadline = Duration(seconds: 4);

/// Give the agent a real packet socket while modeling the higher cost of
/// a relay. No TURN server or network access outside loopback is required.
final class _VirtualRelay implements IceTransport {
  _VirtualRelay(this._udp);

  final UdpTransport _udp;
  int listens = 0;
  int closes = 0;

  @override
  InternetAddress get address => _udp.address;
  @override
  int get port => _udp.port;

  IceCandidate get candidate => IceCandidate(
    foundation: 'virtual',
    address: address.address,
    port: port,
    type: IceCandidateType.relay,
    priority: IceCandidate.priorityFor(IceCandidateType.relay),
    relatedAddress: '0.0.0.0',
    relatedPort: 0,
  );

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    listens++;
    _udp.listen(onPacket, onError);
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) =>
      _udp.send(bytes, address, port);

  @override
  Future<void> close() {
    closes++;
    return _udp.close();
  }
}

Future<_VirtualRelay> _relay() async {
  final udp = await UdpTransport.bind(_loopback);
  addTearDown(udp.close);
  return _VirtualRelay(udp);
}

IceAgent _agent({
  bool lite = false,
  bool automatic = false,
  void Function(Uint8List)? receive,
}) {
  final agent = IceAgent(
    configuration: WebRtcConfiguration(
      bindAddresses: [_loopback],
      networkTypes: {IceNetworkType.udp4},
      lite: lite,
      renomination: true,
      automaticRenominationInterval: automatic
          ? const Duration(milliseconds: 50)
          : null,
      checkInterval: const Duration(milliseconds: 20),
      acceptanceMinWait: {IceCandidateType.relay: Duration.zero},
      connectionTimeout: _deadline,
    ),
    onDatagram: receive ?? (_) => fail('Unexpected application data'),
  );
  addTearDown(agent.close);
  return agent;
}

void main() {
  test('A virtual transport transfers ownership only after a successful registration', () async {
    final agent = _agent();
    final events = agent.candidates.take(3).toList();
    final accepted = await _relay();
    final rejected = await _relay();
    await expectLater(
      agent.addVirtualCandidate(accepted.candidate, rejected),
      throwsArgumentError,
    );
    expect(rejected.listens, 0);
    expect(rejected.closes, 0);
    await agent.addVirtualCandidate(accepted.candidate, accepted);
    expect(accepted.listens, 1);
    final candidates = await agent.gather();
    expect(candidates.map((c) => c.type), [
      IceCandidateType.host,
      IceCandidateType.relay,
    ]);
    expect(candidates.last.port, accepted.port);
    final signaled = await events.timeout(_deadline);
    expect(signaled.last, isNull);
    expect(
      signaled.take(2).map((candidate) => candidate!.toSdp()),
      unorderedEquals(candidates.map((candidate) => candidate.toSdp())),
    );
    final trickled = agent.candidates.first;
    await agent.addVirtualCandidate(rejected.candidate, rejected);
    expect((await trickled)!.port, rejected.port);
    expect(agent.localCandidates, hasLength(3));
    await expectLater(
      agent.addVirtualCandidate(rejected.candidate, rejected),
      throwsArgumentError,
    );
    final next = await agent.restart();
    expect(next.single.type, IceCandidateType.host);
    expect(accepted.closes, 1);
    await agent.close();
    expect(accepted.closes, 1);
    expect(rejected.closes, 1);
  });

  test('Automatic renomination switches from a virtual relay to a trickled host and preserves traffic counters', () async {
    final receivedA = StreamController<Uint8List>.broadcast();
    final receivedB = StreamController<Uint8List>.broadcast();
    addTearDown(receivedA.close);
    addTearDown(receivedB.close);
    final a = _agent(automatic: true, receive: receivedA.add);
    final b = _agent(receive: receivedB.add);
    final relay = await _relay();
    await b.addVirtualCandidate(relay.candidate, relay);
    final firstTwoA = a.selectedPairs.take(2).toList();
    final firstTwoB = b.selectedPairs.take(2).toList();
    final [ca, cb] = await Future.wait([a.gather(), b.gather()]);
    final direct = cb.singleWhere((c) => c.type == IceCandidateType.host);
    final relayed = cb.singleWhere((c) => c.type == IceCandidateType.relay);
    // Let the controlled agent learn A's source on the selected route. It
    // must not initiate a direct check before that route is signaled to A.
    b.start(
      remoteUfrag: a.ufrag,
      remotePassword: a.password,
      candidates: const [],
    );
    a.start(
      remoteUfrag: b.ufrag,
      remotePassword: b.password,
      candidates: [relayed],
      role: IceRole.controlling,
    );
    final [initialA, initialB] = await Future.wait([a.connected, b.connected])
        .timeout(_deadline);
    expect(initialA.remote.port, relay.port);
    expect(initialB.local.port, relay.port);
    expect(initialB.remote.port, ca.single.port);
    expect(initialA.requestsSent, greaterThanOrEqualTo(2));
    expect(initialA.responsesReceived, greaterThanOrEqualTo(2));
    expect(
      initialA.totalRoundTripTime,
      greaterThanOrEqualTo(initialA.roundTripTime!),
    );
    expect(initialB.requestsReceived, greaterThanOrEqualTo(2));
    expect(initialB.responsesSent, initialB.requestsReceived);
    expect(a.bytesSent, 0);
    expect(b.bytesReceived, 0);

    final first = Uint8List.fromList([23, 1, 2]);
    final before = receivedB.stream.first;
    a.send(first);
    expect(await before.timeout(_deadline), first);
    expect(
      initialA.bytesSent,
      0,
      reason: 'A selection event is a point-in-time snapshot',
    );
    expect(a.selectedPair!.bytesSent, first.length);
    expect(b.selectedPair!.packetsReceived, 1);
    a.addRemoteCandidate(direct);
    final [changesA, changesB] = await Future.wait([firstTwoA, firstTwoB])
        .timeout(_deadline);
    expect(changesA.map((p) => p.remote.port), [relay.port, direct.port]);
    expect(changesB.map((p) => p.local.port), [relay.port, direct.port]);
    final current = a.selectedPair!;
    expect(current.id, changesA.last.id);
    expect(current.id, isNot(initialA.id));
    expect(current.local.type, IceCandidateType.host);
    expect(current.remote.type, IceCandidateType.host);
    expect(current.nominated, isTrue);
    expect(current.state, IcePairState.succeeded);
    expect(a.checklist.where((p) => p.nominated).single.id, current.id);
    expect(
      a.checklist.singleWhere((p) => p.id == initialA.id).bytesSent,
      first.length,
    );
    expect(current.bytesSent, 0);

    final second = Uint8List.fromList([23, 3, 4, 5]);
    final after = receivedB.stream.first;
    a.sendToPair(current, second);
    expect(await after.timeout(_deadline), second);
    final reply = Uint8List.fromList([23, 6]);
    final response = receivedA.stream.first;
    b.send(reply);
    expect(await response.timeout(_deadline), reply);
    expect(a.bytesSent, first.length + second.length);
    expect(b.bytesReceived, a.bytesSent);
    expect(a.bytesReceived, reply.length);
    expect(b.bytesSent, reply.length);
    expect(a.selectedPair!.packetsSent, 1);
    expect(a.selectedPair!.packetsReceived, 1);
    expect(b.selectedPair!.bytesReceived, second.length);
    await expectLater(b.renominate(initialB), throwsStateError);
    await a.restart();
    expect(a.bytesSent, 0);
    expect(a.bytesReceived, 0);
    expect(() => a.sendToPair(current, second), throwsStateError);
    await b.close();
    expect(relay.closes, 1);
  });

  test('The controlled agent acknowledges stale signed serials without switching back', () async {
    final agent = _agent(lite: true);
    final local = (await agent.gather()).single;
    agent.start(
      remoteUfrag: 'remote',
      remotePassword: 'publicTestCredential0001',
      candidates: const [],
    );
    Future<({int port, StunClient client})> peer() async {
      final socket = await UdpTransport.bind(_loopback);
      addTearDown(socket.close);
      final client = StunClient(send: socket.send);
      addTearDown(client.close);
      socket.listen((bytes, ip, port) {
        client.receive(StunMessage.decode(bytes), ip, port);
      }, (error) => fail(error.toString()));
      return (port: socket.port, client: client);
    }

    final first = await peer();
    final second = await peer();
    Future<void> nominate(StunClient client, int serial) async {
      final request = StunMessage.bindingRequest(
        username: '${agent.ufrag}:remote',
        password: agent.password,
        iceControlling: 101,
        priority: IceCandidate.priorityFor(IceCandidateType.prflx),
        useCandidate: true,
        attributes: [
          StunAttribute.uint32(agent.configuration.nominationAttribute, serial),
        ],
      );
      final reply = await client.transact(
        request,
        _loopback,
        local.port,
        password: agent.password,
        requireFingerprint: true,
        timeout: _deadline,
      );
      expect(reply.isBindingSuccess, isTrue);
    }

    await nominate(first.client, 10);
    expect((await agent.connected.timeout(_deadline)).remote.port, first.port);
    await nominate(second.client, 9);
    expect(agent.selectedPair!.remote.port, first.port);
    await nominate(second.client, 10);
    expect(agent.selectedPair!.remote.port, first.port);
    await nominate(second.client, 11);
    expect(agent.selectedPair!.remote.port, second.port);
    await nominate(first.client, 10);
    expect(agent.selectedPair!.remote.port, second.port);
    expect(agent.checklist.where((p) => p.nominated), hasLength(1));
    expect(agent.bytesReceived, 0);
  });
}
