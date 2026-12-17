import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _ip = InternetAddress.loopbackIPv4;
const _limit = Duration(seconds: 4);
const _user = 'fixedUfrag';
const _password = '0123456789abcdefghijklmno';

IceAgent _agent(
  WebRtcConfiguration config, {
  void Function(Uint8List)? receive,
}) {
  final agent = IceAgent(
    configuration: config,
    onDatagram: receive ?? (_) => fail('Unexpected application data'),
  );
  addTearDown(agent.close);
  return agent;
}

Future<RawDatagramSocket> _socket() async {
  final socket = await RawDatagramSocket.bind(_ip, 0, reuseAddress: false);
  socket.writeEventsEnabled = false;
  addTearDown(socket.close);
  return socket;
}

Future<void> _connect(IceAgent a, IceAgent b) async {
  final local = await a.gather();
  final remote = await b.gather();
  a.start(
    remoteUfrag: b.ufrag,
    remotePassword: b.password,
    role: IceRole.controlling,
    remoteLite: b.configuration.lite,
    candidates: remote,
  );
  b.start(remoteUfrag: a.ufrag, remotePassword: a.password, candidates: local);
  await Future.wait([a.connected, b.connected]).timeout(_limit);
}

void main() {
  test('Incompatible ICE options fail before gathering', () {
    final badOptions = <String, Object Function()>{
      'partial port range': () => WebRtcConfiguration(portMax: 60000),
      'reversed port range': () => WebRtcConfiguration(portMin: 3, portMax: 2),
      'oversized port': () => WebRtcConfiguration(portMin: 1, portMax: 65536),
      'missing password': () => WebRtcConfiguration(localUfrag: _user),
      'missing ufrag': () => WebRtcConfiguration(localPassword: _password),
      'invalid ufrag': () =>
          WebRtcConfiguration(localUfrag: 'bad:', localPassword: _password),
      'short password': () =>
          WebRtcConfiguration(localUfrag: _user, localPassword: 'short'),
      'no networks': () => WebRtcConfiguration(networkTypes: {}),
      'no types': () => WebRtcConfiguration(candidateTypes: {}),
      'peer-reflexive gathering': () =>
          WebRtcConfiguration(candidateTypes: {IceCandidateType.prflx}),
      'ICE-lite with mapped addresses': () => WebRtcConfiguration(
        lite: true,
        candidateTypes: {IceCandidateType.srflx},
      ),
      'relay with direct-only policy': () => WebRtcConfiguration(
        iceTransportPolicy: IceTransportPolicy.directOnly,
        candidateTypes: {IceCandidateType.relay},
      ),
      'disabled active TCP': () => WebRtcConfiguration(
        tcpType: IceTcpType.active,
        disableActiveTcp: true,
      ),
      'unsupported simultaneous open': () =>
          WebRtcConfiguration(tcpType: IceTcpType.so),
      'no check budget': () => WebRtcConfiguration(maxBindingRequests: 0),
      'missing check interval': () =>
          WebRtcConfiguration(checkInterval: Duration.zero),
      'negative wait': () => WebRtcConfiguration(
        acceptanceMinWait: {IceCandidateType.host: const Duration(seconds: -1)},
      ),
      'oversized check': () => WebRtcConfiguration(paddedCheckSize: 65505),
      'reserved attribute': () =>
          WebRtcConfiguration(nominationAttribute: StunAttr.fingerprint),
      'automatic without renomination': () =>
          WebRtcConfiguration(automaticRenominationInterval: _limit),
      'ICE-lite automatic nomination': () => WebRtcConfiguration(
        lite: true,
        renomination: true,
        automaticRenominationInterval: _limit,
      ),
      'unmasked mDNS base': () => WebRtcConfiguration(
        mdnsMode: IceMdnsMode.queryAndGather,
        revealRelatedAddresses: true,
      ),
      'invalid mDNS host': () =>
          WebRtcConfiguration(mdnsHostName: 'not.local.example'),
      'invalid subnet': () =>
          IceAddressRewriteRule(external: [_ip], cidr: '127.0.0.1/33'),
      'missing port mapping': () =>
          IceAddressRewriteRule(external: [_ip], originalPort: 1234),
      'empty mapping': () => IceAddressRewriteRule(external: []),
    };
    for (final entry in badOptions.entries) {
      expect(entry.value, throwsArgumentError, reason: entry.key);
    }
  });

  test(
    'A single-port range fails when occupied and binds once freed',
    () async {
      final held = await _socket();
      final port = held.port;
      final config = WebRtcConfiguration(
        bindAddresses: [_ip],
        portMin: port,
        portMax: port,
      );
      await expectLater(
        _agent(config).gather(),
        throwsA(isA<SocketException>()),
      );
      held.close();
      final candidates = await _agent(config).gather();
      expect(candidates.single.port, port);
    },
  );

  test(
    'Automatic discovery applies both interface and address filters',
    () async {
      final interfaces = await NetworkInterface.list(includeLoopback: true);
      final loopback = interfaces.firstWhere((i) => i.addresses.contains(_ip));
      WebRtcConfiguration config({bool include = true, bool allow = true}) =>
          WebRtcConfiguration(
            includeLoopback: include,
            networkTypes: {IceNetworkType.udp4},
            interfaceFilter: (name) => allow && name == loopback.name,
            ipFilter: (ip) => ip == _ip,
          );
      final candidates = await _agent(config()).gather();
      expect(candidates.single.address, _ip.address);
      for (final denied in [config(include: false), config(allow: false)]) {
        await expectLater(
          _agent(denied).gather(),
          throwsA(isA<SocketException>()),
        );
      }
    },
  );

  test(
    'An ICE restart requires fresh credentials and ends each candidate list',
    () async {
      final agent = _agent(
        WebRtcConfiguration(
          bindAddresses: [_ip],
          localUfrag: _user,
          localPassword: _password,
        ),
      );
      final events = agent.candidates.take(4).toList();
      final first = await agent.gather();
      const freshUser = 'newUfrag';
      const freshPassword = 'changed0123456789abcdefghijk';
      for (final (user, password) in [
        (_user, freshPassword),
        (freshUser, _password),
      ]) {
        await expectLater(
          agent.restart(localUfrag: user, localPassword: password),
          throwsArgumentError,
        );
        expect(agent.state, IceConnectionState.ready);
      }
      final second = await agent.restart(
        localUfrag: freshUser,
        localPassword: freshPassword,
      );
      expect(agent.ufrag, freshUser);
      expect(agent.password, freshPassword);
      expect(agent.localCandidates, second);
      expect(await events.timeout(_limit), [
        first.single,
        null,
        second.single,
        null,
      ]);
    },
  );

  test('Two ICE-lite endpoints cannot initiate checks', () async {
    final lite = _agent(WebRtcConfiguration(bindAddresses: [_ip], lite: true));
    await lite.gather();
    expect(
      () => lite.start(
        remoteUfrag: _user,
        remotePassword: _password,
        candidates: [],
        remoteLite: true,
      ),
      throwsStateError,
    );
    expect(lite.state, IceConnectionState.ready);
    expect(lite.checklist, isEmpty);
  });

  test('Rejected remote addresses never enter the checklist', () async {
    final remote = _agent(WebRtcConfiguration(bindAddresses: [_ip]));
    final local = _agent(
      WebRtcConfiguration(
        bindAddresses: [_ip],
        remoteIpFilter: (ip) => ip != _ip,
      ),
    );
    await local.gather();
    local.start(
      remoteUfrag: remote.ufrag,
      remotePassword: remote.password,
      candidates: await remote.gather(),
      role: IceRole.controlling,
    );
    expect(local.checklist, isEmpty);
  });

  test(
    'Host rewrites match the socket network, CIDR and original port',
    () async {
      final mux = await IceUdpMux.bind(_ip);
      addTearDown(mux.close);
      final external = InternetAddress('192.0.2.5');
      final wrong = InternetAddress('192.0.2.6');
      final config = WebRtcConfiguration(
        bindAddresses: [_ip],
        udpMuxes: [mux],
        addressRewriteRules: [
          IceAddressRewriteRule(
            external: [external],
            local: _ip,
            cidr: '127.0.0.0/25',
            networks: {IceNetworkType.udp4},
            originalPort: mux.port,
            newPort: 5555,
          ),
          IceAddressRewriteRule(external: [wrong], cidr: '127.0.0.128/25'),
          IceAddressRewriteRule(
            external: [wrong],
            networks: {IceNetworkType.tcp4},
          ),
          IceAddressRewriteRule(
            external: [wrong],
            originalPort: mux.port == 1234 ? 1235 : 1234,
            newPort: 5556,
          ),
        ],
      );
      final host = (await _agent(config).gather()).single;
      expect(host.type, IceCandidateType.host);
      expect(host.address, external.address);
      expect(host.port, 5555);
      expect(host.relatedAddress, isNull);
    },
  );

  test(
    'Candidate type filtering keeps the mapped host private by default',
    () async {
      final external = InternetAddress('192.0.2.7');
      Future<List<IceCandidate>> gather(
        Set<IceCandidateType> types, {
        bool reveal = false,
      }) => _agent(
        WebRtcConfiguration(
          bindAddresses: [_ip],
          candidateTypes: types,
          revealRelatedAddresses: reveal,
          addressRewriteRules: [
            IceAddressRewriteRule(
              external: [external],
              type: IceCandidateType.srflx,
            ),
          ],
        ),
      ).gather();
      final direct = await gather({IceCandidateType.host});
      expect(direct.single.address, _ip.address);
      final masked = (await gather({IceCandidateType.srflx})).single;
      expect(masked.type, IceCandidateType.srflx);
      expect(masked.address, external.address);
      expect(masked.relatedAddress, '0.0.0.0');
      expect(masked.relatedPort, 9);
      final both = await gather({
        IceCandidateType.host,
        IceCandidateType.srflx,
      }, reveal: true);
      expect(both.map((c) => c.address), [_ip.address, external.address]);
      expect(both.last.relatedAddress, _ip.address);
      expect(both.last.relatedPort, both.first.port);
    },
  );

  test(
    'ICE-lite accepts nomination with explicit credentials and sends no checks',
    () async {
      final full = _agent(WebRtcConfiguration(bindAddresses: [_ip]));
      final lite = _agent(
        WebRtcConfiguration(
          bindAddresses: [_ip],
          localUfrag: _user,
          localPassword: _password,
          lite: true,
        ),
      );
      expect(lite.ufrag, _user);
      expect(lite.password, _password);
      expect(lite.configuration.candidateTypes, {IceCandidateType.host});
      await _connect(full, lite);
      expect(lite.role, IceRole.controlled);
      expect(lite.selectedPair!.requestsSent, 0);
      expect(full.selectedPair!.responsesReceived, greaterThan(0));
    },
  );

  test(
    'A successful small check precedes padded validation and nomination',
    () async {
      final socket = await _socket();
      final received = <StunMessage>[];
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = socket.receive()!;
        final message = StunMessage.decode(packet.data);
        expect(message.checkFingerprint(), isTrue);
        expect(message.checkIntegrity(_password), isTrue);
        received.add(message);
        final reply = message.success(
          packet.address,
          packet.port,
          password: _password,
        );
        socket.send(reply.bytes, packet.address, packet.port);
      });
      final agent = _agent(
        WebRtcConfiguration(
          bindAddresses: [_ip],
          paddedCheckSize: 1200,
          checkInterval: const Duration(milliseconds: 20),
        ),
      );
      await agent.gather();
      agent.start(
        remoteUfrag: _user,
        remotePassword: _password,
        role: IceRole.controlling,
        candidates: [
          IceCandidate.parse(
            '1 1 udp 2130706431 127.0.0.1 ${socket.port} typ host',
          ),
        ],
      );
      await agent.connected.timeout(_limit);
      expect(received.first.contains(StunAttr.padding), isFalse);
      final padded = received.indexWhere(
        (request) => request.contains(StunAttr.padding),
      );
      expect(padded, greaterThan(0));
      expect(received[padded].bytes.length, 1200);
      expect(
        received.indexWhere((request) => request.useCandidate),
        greaterThan(padded),
      );
    },
  );

  test('Two agents share a mux and retain separate peer routes', () async {
    final mux = await IceUdpMux.bind(_ip);
    addTearDown(mux.close);
    final shared = WebRtcConfiguration(bindAddresses: [_ip], udpMuxes: [mux]);
    final direct = WebRtcConfiguration(bindAddresses: [_ip]);
    final inboxes = List.generate(
      4,
      (_) => StreamController<Uint8List>.broadcast(),
    );
    for (final inbox in inboxes) {
      addTearDown(inbox.close);
    }
    final agents = [
      for (var i = 0; i < 4; i++)
        _agent(i < 2 ? shared : direct, receive: inboxes[i].add),
    ];
    await Future.wait([
      _connect(agents[0], agents[2]),
      _connect(agents[1], agents[3]),
    ]);
    expect(agents[0].selectedPair!.local.port, mux.port);
    expect(agents[1].selectedPair!.local.port, mux.port);
    expect(
      agents[2].selectedPair!.local.port,
      isNot(agents[3].selectedPair!.local.port),
    );

    Future<void> send(int from, int to) async {
      final packet = inboxes[to].stream.first;
      agents[from].send(Uint8List.fromList([23, from]));
      expect(await packet.timeout(_limit), [23, from]);
    }

    await Future.wait([send(2, 0), send(3, 1), send(0, 2), send(1, 3)]);
    await agents[0].close();
    await send(3, 1);
    await send(1, 3);
  });

  test(
    'One mux matches out-of-order STUN replies from a shared server',
    () async {
      final socket = await _socket();
      final mux = await IceUdpMux.bind(_ip);
      addTearDown(mux.close);
      final config = WebRtcConfiguration(
        bindAddresses: [_ip],
        udpMuxes: [mux],
        iceServers: [
          IceServer(urls: ['stun:127.0.0.1:${socket.port}']),
        ],
      );
      final a = _agent(config);
      final b = _agent(config);
      final requests = StreamIterator(
        socket
            .where((event) => event == RawSocketEvent.read)
            .map((_) => socket.receive()!),
      );
      addTearDown(requests.cancel);
      Future<StunMessage> read() async {
        expect(await requests.moveNext().timeout(_limit), isTrue);
        expect(requests.current.port, mux.port);
        return StunMessage.decode(requests.current.data);
      }

      final first = a.gather();
      final firstRequest = await read();
      final second = b.gather();
      final secondRequest = await read();
      expect(firstRequest.transactionId, isNot(secondRequest.transactionId));
      // Distinct mapped ports identify which transaction consumed each reply.
      final port = mux.port == 40001 || mux.port == 40002 ? 40003 : 40001;
      socket.send(secondRequest.success(_ip, port + 1).bytes, _ip, mux.port);
      socket.send(firstRequest.success(_ip, port).bytes, _ip, mux.port);
      int mapped(List<IceCandidate> list) =>
          list.singleWhere((c) => c.type == IceCandidateType.srflx).port;
      expect(mapped(await first.timeout(_limit)), port);
      expect(mapped(await second.timeout(_limit)), port + 1);
      expect(a.stunResponses, 1);
      expect(b.stunResponses, 1);
    },
  );
}
