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
  bool? checkNominationPriority,
  void Function(Uint8List)? receive,
}) {
  final agent = IceAgent(
    configuration: WebRtcConfiguration(
      bindAddresses: [_loopback],
      networkTypes: {IceNetworkType.udp4},
      lite: lite,
      checkNominationPriority: checkNominationPriority,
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

const _remotePassword = 'publicTestCredential0001';

/// Simulate a browser sending checks from a second UDP port. The test can
/// hold the authenticated response while the agent continues on its old path.
Future<
  ({UdpTransport socket, Future<void> Function(int, {int? serial}) nominate})
>
_browserPort(
  IceAgent agent,
  int target, {
  Completer<void>? checked,
  Future<void>? allowResponse,
  InternetAddress? mappedAddress,
  bool Function()? shouldRespond,
  void Function(Uint8List)? receive,
}) async {
  final socket = await UdpTransport.bind(_loopback);
  addTearDown(socket.close);
  final client = StunClient(send: socket.send);
  addTearDown(client.close);
  socket.listen((bytes, ip, port) async {
    if (!StunMessage.isMessage(bytes)) {
      receive?.call(bytes);
      return;
    }
    final message = StunMessage.decode(bytes);
    if (!message.isBindingRequest) {
      client.receive(message, ip, port);
      return;
    }
    expect(message.checkIntegrity(_remotePassword), isTrue);
    if (checked != null && !checked.isCompleted) checked.complete();
    if (shouldRespond?.call() == false) return;
    if (allowResponse != null) await allowResponse;
    socket.send(
      message
          .success(mappedAddress ?? ip, port, password: _remotePassword)
          .bytes,
      ip,
      port,
    );
  }, (error) => fail(error.toString()));

  Future<void> nominate(int priority, {int? serial}) async {
    final reply = await client.transact(
      StunMessage.bindingRequest(
        username: '${agent.ufrag}:remote',
        password: agent.password,
        iceControlling: 101,
        priority: priority,
        useCandidate: true,
        attributes: [
          if (serial != null)
            StunAttribute.uint32(
              agent.configuration.nominationAttribute,
              serial,
            ),
        ],
      ),
      _loopback,
      target,
      password: agent.password,
      requireFingerprint: true,
      timeout: _deadline,
    );
    expect(reply.isBindingSuccess, isTrue);
  }

  return (socket: socket, nominate: nominate);
}

Future<IceCandidatePair> _waitForCheck(
  IceAgent agent,
  int port, {
  IcePairState expected = IcePairState.succeeded,
  int? localPort,
}) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 1)) {
    final pair = agent.checklist.singleWhere(
      (p) =>
          p.remote.port == port &&
          (localPort == null || p.local.port == localPort),
    );
    if (pair.state == expected) return pair;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Alternate ICE path did not reach $expected');
}

void main() {
  for (final strict in [true, false]) {
    test('A lower-priority browser nomination validates the return path '
        'before accepting data (priority check: $strict)', () async {
      final received = <int>[];
      final delivered = Completer<void>();
      final agent = _agent(
        checkNominationPriority: strict,
        receive: (bytes) {
          received.add(bytes.last);
          if (bytes.last == 2) delivered.complete();
        },
      );
      final target = (await agent.gather()).single.port;
      agent.start(remoteUfrag: 'remote', remotePassword: _remotePassword);
      final outbound = Completer<int>();
      final first = await _browserPort(
        agent,
        target,
        receive: (_) => outbound.complete(1),
      );
      await first.nominate(2000);
      final old = await agent.connected.timeout(_deadline);
      final checked = Completer<void>(), allow = Completer<void>();
      final second = await _browserPort(
        agent,
        target,
        checked: checked,
        allowResponse: allow.future,
        receive: (_) => outbound.complete(2),
      );
      await second.nominate(1000);
      await checked.future.timeout(const Duration(seconds: 1));
      expect(agent.selectedPair!.id, old.id);
      second.socket.send(Uint8List.fromList([23, 1]), _loopback, target);
      allow.complete();
      await _waitForCheck(agent, second.socket.port);
      second.socket.send(Uint8List.fromList([23, 2]), _loopback, target);
      await delivered.future.timeout(_deadline);
      expect(received, [2]);
      expect(agent.unvalidatedDatagrams, 1);
      expect(agent.checklist.where((p) => p.nominated), hasLength(1));
      agent.send(Uint8List.fromList([23, 3]));
      expect(await outbound.future.timeout(_deadline), strict ? 1 : 2);
    });
  }

  test(
    'A translated mapping can change family without changing the UDP socket',
    () async {
      final outbound = Completer<int>();
      final incoming = Completer<int>();
      final agent = _agent(
        checkNominationPriority: false,
        receive: (data) => incoming.complete(data.last),
      );
      final target = (await agent.gather()).single.port;
      agent.start(remoteUfrag: 'remote', remotePassword: _remotePassword);
      final active = await _browserPort(agent, target);
      await active.nominate(2000);
      await agent.connected.timeout(_deadline);
      final translated = await _browserPort(
        agent,
        target,
        mappedAddress: InternetAddress.loopbackIPv6,
        receive: (data) => outbound.complete(data.last),
      );
      await translated.nominate(1000);
      await _waitForCheck(agent, translated.socket.port);
      final pair = agent.selectedPair!;
      expect(pair.translatedMapping, isTrue);
      expect(pair.rejectedMappings, 0);
      expect(pair.local.type, IceCandidateType.prflx);
      expect(pair.local.address, InternetAddress.loopbackIPv6.address);
      expect(pair.remote.port, translated.socket.port);
      expect(pair.remote.address, _loopback.address);
      agent.send(Uint8List.fromList([23, 3]));
      expect(await outbound.future.timeout(_deadline), 3);
      translated.socket.send(Uint8List.fromList([23, 4]), _loopback, target);
      expect(await incoming.future.timeout(_deadline), 4);
    },
  );

  test('A translated mapping cannot bypass the loopback boundary', () async {
    final agent = _agent(checkNominationPriority: false);
    final target = (await agent.gather()).single.port;
    agent.start(remoteUfrag: 'remote', remotePassword: _remotePassword);
    final active = await _browserPort(agent, target);
    await active.nominate(2000);
    final selected = await agent.connected.timeout(_deadline);
    final other = await _browserPort(
      agent,
      target,
      mappedAddress: InternetAddress('2001:db8::1'),
    );
    await other.nominate(1000);
    final rejected = await _waitForCheck(
      agent,
      other.socket.port,
      expected: IcePairState.failed,
    );
    expect(rejected.rejectedMappings, 1);
    expect(rejected.translatedMapping, isFalse);
    expect(agent.selectedPair!.id, selected.id);
  });

  test('A late reverse check validates a return path without undoing a newer nomination', () async {
    final payload = Completer<int>();
    final agent = _agent(receive: (data) => payload.complete(data.last));
    final target = (await agent.gather()).single.port;
    agent.start(remoteUfrag: 'remote', remotePassword: _remotePassword);
    final checked = Completer<void>(), allow = Completer<void>();
    final first = await _browserPort(
      agent,
      target,
      checked: checked,
      allowResponse: allow.future,
    );
    final second = await _browserPort(agent, target);
    await first.nominate(2000, serial: 1);
    await checked.future.timeout(_deadline);
    await second.nominate(1000, serial: 2);
    expect(
      (await agent.connected.timeout(_deadline)).remote.port,
      second.socket.port,
    );
    allow.complete();
    await _waitForCheck(agent, first.socket.port);
    first.socket.send(Uint8List.fromList([23, 7]), _loopback, target);
    expect(await payload.future.timeout(_deadline), 7);
    expect(agent.selectedPair!.remote.port, second.socket.port);
  });

  test('An ordinary check sent before selection can validate a return path '
      'without further probes or a new nomination', () async {
    final payload = Completer<int>();
    final agent = _agent(receive: (data) => payload.complete(data.last));
    final target = (await agent.gather()).single.port;
    final checked = Completer<void>(), allow = Completer<void>();
    final other = await _browserPort(
      agent,
      target,
      checked: checked,
      allowResponse: allow.future,
    );
    final active = await _browserPort(agent, target);
    agent.start(
      remoteUfrag: 'remote',
      remotePassword: _remotePassword,
      candidates: [
        IceCandidate(
          foundation: 'other',
          address: _loopback.address,
          port: other.socket.port,
          type: IceCandidateType.host,
          priority: 2000,
        ),
      ],
    );
    await checked.future.timeout(_deadline);
    await active.nominate(1000);
    final selected = await agent.connected.timeout(_deadline);
    IceCandidatePair alternate() =>
        agent.checklist.singleWhere((p) => p.remote.port == other.socket.port);
    final requests = alternate().requestsSent;
    await Future<void>.delayed(agent.configuration.checkInterval * 3);
    expect(alternate().requestsSent, requests);
    allow.complete();
    await _waitForCheck(agent, other.socket.port);
    other.socket.send(Uint8List.fromList([23, 8]), _loopback, target);
    expect(await payload.future.timeout(_deadline), 8);
    expect(agent.selectedPair!.id, selected.id);
    expect(alternate().requestsReceived, 0);
  });

  for (final numbered in [true, false]) {
    test('A newer nomination on the active socket supersedes a pending switch '
        '(numbered: $numbered)', () async {
      final agent = _agent();
      final target = (await agent.gather()).single.port;
      agent.start(remoteUfrag: 'remote', remotePassword: _remotePassword);
      final active = await _browserPort(agent, target);
      await active.nominate(1000, serial: numbered ? 1 : null);
      final selected = await agent.connected.timeout(_deadline);
      final checked = Completer<void>(), allow = Completer<void>();
      final other = await _browserPort(
        agent,
        target,
        checked: checked,
        allowResponse: allow.future,
      );
      await other.nominate(2000, serial: numbered ? 2 : null);
      await checked.future.timeout(_deadline);
      await active.nominate(1000, serial: numbered ? 3 : null);
      allow.complete();
      await _waitForCheck(agent, other.socket.port);
      expect(agent.selectedPair!.id, selected.id);
    });
  }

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

  for (final lateHost in [false, true]) {
    test('A controlled agent probes a host after relay selection and waits '
        'for the browser nomination (late host: $lateHost)', () async {
      final agent = _agent();
      final relay = await _relay();
      await agent.addVirtualCandidate(relay.candidate, relay);
      final host = (await agent.gather()).singleWhere(
        (c) => c.type == IceCandidateType.host,
      );
      final initial = await _browserPort(agent, relay.port);
      final firstCheck = Completer<void>();
      var reachable = false;
      final browser = await _browserPort(
        agent,
        host.port,
        checked: firstCheck,
        shouldRespond: () => reachable,
      );
      final candidate = IceCandidate(
        foundation: 'late',
        address: _loopback.address,
        port: browser.socket.port,
        type: IceCandidateType.host,
        priority: IceCandidate.priorityFor(IceCandidateType.host),
      );
      agent.start(
        remoteUfrag: 'remote',
        remotePassword: _remotePassword,
        candidates: [if (!lateHost) candidate],
      );
      if (!lateHost) await firstCheck.future.timeout(_deadline);
      await initial.nominate(1000);
      final selected = await agent.connected.timeout(_deadline);
      expect(selected.local.type, IceCandidateType.relay);
      reachable = true;
      if (lateHost) agent.addRemoteCandidate(candidate);
      final checked = await _waitForCheck(
        agent,
        browser.socket.port,
        localPort: host.port,
      );
      expect(checked.requestsSent, greaterThan(lateHost ? 0 : 1));
      expect(checked.responsesReceived, greaterThan(0));
      expect(checked.state, IcePairState.succeeded);
      expect(checked.nominated, isFalse);
      expect(agent.selectedPair!.id, selected.id);

      await browser.nominate(candidate.priority);
      expect(agent.selectedPair!.id, checked.id);
      expect(agent.checklist.where((p) => p.nominated), hasLength(1));
    });
  }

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
