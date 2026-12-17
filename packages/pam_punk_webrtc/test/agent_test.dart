import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _loopback = InternetAddress.loopbackIPv4;
const _timeout = Duration(seconds: 4);
const _ufrag = 'otherPeer';
const _password = '123456789012345678901234';

IceAgent _agent({
  void Function(Uint8List)? onDatagram,
  List<IceServer> servers = const [],
  bool reveal = false,
  Duration timeout = _timeout,
}) {
  final agent = IceAgent(
    configuration: WebRtcConfiguration(
      bindAddresses: [_loopback],
      iceServers: servers,
      revealRelatedAddresses: reveal,
      connectionTimeout: timeout,
    ),
    onDatagram: onDatagram ?? (_) => fail('Unexpected application traffic'),
  );
  addTearDown(agent.close);
  return agent;
}

Future<RawDatagramSocket> _socket() async {
  final socket = await RawDatagramSocket.bind(
    _loopback,
    0,
    reuseAddress: false,
  );
  socket.writeEventsEnabled = false;
  addTearDown(socket.close);
  return socket;
}

Future<void> _send(RawDatagramSocket socket, Uint8List bytes, int port) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    if (socket.send(bytes, _loopback, port) == bytes.length) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('UDP send failed');
}

void main() {
  test(
    'restart rotates credentials and discards the previous checklist',
    () async {
      final received = Completer<Uint8List>();
      final a = _agent(onDatagram: received.complete);
      final b = _agent();
      final states = a.states.toList();
      Future<void> connect(
        List<IceCandidate> local,
        List<IceCandidate> remote,
      ) async {
        a.start(
          remoteUfrag: b.ufrag,
          remotePassword: b.password,
          candidates: remote,
          role: IceRole.controlling,
        );
        b.start(
          remoteUfrag: a.ufrag,
          remotePassword: a.password,
          candidates: local,
        );
        await Future.wait([a.connected, b.connected]);
      }

      await connect(await a.gather(), await b.gather());
      final oldUfrag = a.ufrag;
      final oldPassword = a.password;
      final oldRemote = b.ufrag;
      final oldConnected = a.connected;
      final next = a.restart();
      expect(a.selectedPair, isNull);
      expect(a.checklist, isEmpty);
      expect(a.connected, isNot(same(oldConnected)));
      expect(() => a.send(Uint8List(1)), throwsStateError);
      final local = await next;
      final remote = await b.restart();
      expect(a.ufrag, isNot(oldUfrag));
      expect(a.password, isNot(oldPassword));
      final stale = IceCandidate.parse(
        '${remote.single.toSdp()} ufrag $oldRemote',
      );
      expect(
        () => a.start(
          remoteUfrag: b.ufrag,
          remotePassword: b.password,
          candidates: [stale],
        ),
        throwsFormatException,
      );
      expect(a.state, IceConnectionState.ready);
      await connect(local, remote);
      b.send(Uint8List.fromList([22, 11]));
      expect(await received.future.timeout(_timeout), [22, 11]);
      await a.close();
      expect(
        (await states).where((s) => s == IceConnectionState.connected),
        hasLength(2),
      );
      await expectLater(a.restart(), throwsStateError);
    },
  );

  test(
    'restart cancels pending checks and supersedes the old future',
    () async {
      final agent = _agent();
      await agent.gather();
      agent.start(
        remoteUfrag: _ufrag,
        remotePassword: _password,
        candidates: [],
      );
      final cancelled = expectLater(agent.connected, throwsStateError);
      await agent.restart();
      await cancelled;
      expect(agent.state, IceConnectionState.ready);
      expect(agent.checklist, isEmpty);
    },
  );

  test('IPv6 checks, nomination and delivery use IPv6 endpoints', () async {
    final ip = InternetAddress.loopbackIPv6;
    try {
      (await RawDatagramSocket.bind(ip, 0)).close();
    } on SocketException {
      markTestSkipped('IPv6 loopback unavailable');
      return;
    }
    final got = Completer<Uint8List>();
    final config = WebRtcConfiguration(
      bindAddresses: [ip],
      connectionTimeout: _timeout,
    );
    final a = IceAgent(configuration: config, onDatagram: got.complete);
    final b = IceAgent(configuration: config, onDatagram: (_) {});
    addTearDown(a.close);
    addTearDown(b.close);
    final [local, remote] = await Future.wait([a.gather(), b.gather()]);
    a.start(
      remoteUfrag: b.ufrag,
      remotePassword: b.password,
      candidates: remote,
      role: IceRole.controlling,
    );
    b.start(
      remoteUfrag: a.ufrag,
      remotePassword: a.password,
      candidates: local,
    );
    final [ab, ba] = await Future.wait([a.connected, b.connected]);
    expect(ab.local.address, ip.address);
    expect(ba.remote.address, ip.address);
    b.send(Uint8List.fromList([23, 6]));
    expect(await got.future.timeout(_timeout), [23, 6]);
  });

  for (final role in IceRole.values) {
    test(
      'simultaneous ${role.name} agents agree on one controller and exchange data',
      () async {
        final fromB = Completer<Uint8List>();
        final fromA = Completer<Uint8List>();
        final a = _agent(onDatagram: fromB.complete);
        final b = _agent(onDatagram: fromA.complete);
        final states = a.states.toList();
        final [local, remote] = await Future.wait([a.gather(), b.gather()]);
        expect(local.single.type, IceCandidateType.host);
        expect(remote.single.port, isNot(local.single.port));
        expect(() => a.send(Uint8List(1)), throwsStateError);

        a.start(
          remoteUfrag: b.ufrag,
          remotePassword: b.password,
          candidates: remote,
          role: role,
        );
        b.start(
          remoteUfrag: a.ufrag,
          remotePassword: a.password,
          candidates: local,
          role: role,
        );
        final [ab, ba] = await Future.wait([a.connected, b.connected]);
        expect(a.role, isNot(b.role));
        expect(a.roleSwitches + b.roleSwitches, 1);
        expect(ab.remote.port, ba.local.port);
        expect(ba.remote.port, ab.local.port);
        expect(ab.priority, ba.priority);
        for (final pair in [ab, ba]) {
          expect(pair.state, IcePairState.succeeded);
          expect(pair.roundTripTime, isNotNull);
          expect(
            pair.requestsSent,
            greaterThanOrEqualTo(pair.responsesReceived),
          );
          expect(pair.responsesReceived, isPositive);
        }

        final stray = await _socket();
        await _send(stray, Uint8List.fromList([22, 0, 0]), ab.local.port);
        final payloadA = Uint8List.fromList([22, 1, 2, 3]);
        final payloadB = Uint8List.fromList([23, 255, 0, 0]);
        a.send(payloadA);
        expect(await fromA.future.timeout(_timeout), payloadA);
        b.send(payloadB);
        expect(await fromB.future.timeout(_timeout), payloadB);
        await Future.wait([a.close(), b.close()]);
        expect(() => a.send(payloadA), throwsStateError);
        expect(await states, [
          IceConnectionState.gathering,
          IceConnectionState.ready,
          IceConnectionState.checking,
          IceConnectionState.connected,
          IceConnectionState.closed,
        ]);
      },
    );
  }

  test(
    'a masked host is learned from a triggered check after trickle',
    () async {
      final a = _agent();
      final b = _agent();
      final [local, remote] = await Future.wait([a.gather(), b.gather()]);
      final host = remote.single;
      final masked = IceCandidate(
        foundation: host.foundation,
        type: IceCandidateType.host,
        address: 'browser.local',
        port: host.port,
        priority: host.priority,
      );
      a.start(
        remoteUfrag: b.ufrag,
        remotePassword: b.password,
        candidates: [masked],
      );
      expect(a.checklist, isEmpty);
      b.start(
        remoteUfrag: a.ufrag,
        remotePassword: a.password,
        candidates: [],
        role: IceRole.controlling,
      );
      b.addRemoteCandidate(local.single);
      b.addRemoteCandidate(local.single);
      expect(b.checklist, hasLength(1));

      final [ab, ba] = await Future.wait([a.connected, b.connected]);
      expect(ab.remote.type, IceCandidateType.prflx);
      expect(ab.remote.address, host.address);
      expect(ab.remote.port, host.port);
      expect(ab.remote.priority, host.peerReflexivePriority);
      expect(ba.remote.type, IceCandidateType.host);
      expect(a.selectedPair!.state, IcePairState.succeeded);
      expect(a.checklist, hasLength(1));
    },
  );

  test(
    'invalid checks cannot add routes, nominate or deliver datagrams',
    () async {
      final peer = await _socket();
      final replies = StreamIterator(
        peer
            .where((event) => event == RawSocketEvent.read)
            .map((_) => StunMessage.decode(peer.receive()!.data)),
      );
      addTearDown(replies.cancel);
      final agent = _agent();
      final target = (await agent.gather()).single;
      agent.start(
        remoteUfrag: _ufrag,
        remotePassword: _password,
        candidates: [],
        role: IceRole.controlling,
      );
      final name = '${agent.ufrag}:$_ufrag';
      StunMessage check({
        String? username,
        String? password,
        bool fingerprint = true,
      }) => StunMessage.bindingRequest(
        username: username ?? name,
        password: password ?? agent.password,
        fingerprint: fingerprint,
        priority: 99,
        iceControlled: 2,
      );
      final truncated = check().bytes.sublist(0, 20);
      final badCrc = check().bytes.sublist(0);
      badCrc.last ^= 1;
      for (final packet in [
        Uint8List.fromList([22, 1, 2, 3]),
        truncated,
        badCrc,
        check(username: '$_ufrag:${agent.ufrag}').bytes,
        check(password: 'wrong').bytes,
        check(fingerprint: false).bytes,
      ]) {
        await _send(peer, packet, target.port);
      }

      // Wait for the first signed error to also cover all preceding traffic.
      final invalid = <StunMessage, int>{
        StunMessage.bindingRequest(
          username: name,
          password: agent.password,
          iceControlled: 1,
        ): 400,
        StunMessage.bindingRequest(
          username: name,
          password: agent.password,
          priority: 0,
          iceControlled: 1,
        ): 400,
        StunMessage.bindingRequest(
          username: name,
          password: agent.password,
          priority: 100,
          iceControlled: 1,
          useCandidate: true,
        ): 400,
        StunMessage.bindingRequest(
          username: name,
          password: agent.password,
          priority: 100,
          iceControlling: 0,
        ): 487,
        StunMessage(
          attributes: [
            StunAttribute.text(StunAttr.username, name),
            StunAttribute(0x1234, []),
          ],
          integrityKey: utf8.encode(agent.password),
          fingerprint: true,
        ): 420,
      };
      for (final entry in invalid.entries) {
        await _send(peer, entry.key.bytes, target.port);
        expect(await replies.moveNext().timeout(_timeout), isTrue);
        final reply = replies.current;
        expect(reply.transactionId, entry.key.transactionId);
        expect(reply.errorCode, entry.value);
        expect(reply.checkIntegrity(agent.password), isTrue);
        expect(reply.checkFingerprint(), isTrue);
        expect(agent.checklist, isEmpty);
      }
      expect(agent.state, IceConnectionState.checking);
      expect(agent.selectedPair, isNull);
      expect(agent.role, IceRole.controlling);

      final valid = check();
      await _send(peer, valid.bytes, target.port);
      expect(await replies.moveNext().timeout(_timeout), isTrue);
      final success = replies.current;
      expect(success.transactionId, valid.transactionId);
      expect(success.isBindingSuccess, isTrue);
      expect(success.checkIntegrity(agent.password), isTrue);
      expect(success.xorMappedAddress!.port, peer.port);
      expect(agent.checklist.single.remote.type, IceCandidateType.prflx);
      expect(agent.selectedPair, isNull);
      final cancelled = expectLater(agent.connected, throwsStateError);
      await agent.close();
      await cancelled;
    },
  );

  for (final reveal in [false, true]) {
    test(
      'STUN uses the host socket with revealRelatedAddresses=$reveal',
      () async {
        final server = await _socket();
        final agent = _agent(
          reveal: reveal,
          servers: [
            IceServer(urls: ['stun:127.0.0.1:${server.port}']),
          ],
        );
        final request = Completer<Datagram>();
        final subscription = server.listen((event) {
          if (event == RawSocketEvent.read) {
            final datagram = server.receive();
            if (datagram != null && !request.isCompleted) {
              request.complete(datagram);
            }
          }
        });
        addTearDown(subscription.cancel);
        final gathering = agent.gather();
        final packet = await request.future.timeout(_timeout);
        final binding = StunMessage.decode(packet.data);
        expect(binding.isBindingRequest, isTrue);
        final mappedPort = packet.port == 65535 ? 65534 : packet.port + 1;
        await _send(
          server,
          binding.success(_loopback, mappedPort, fingerprint: false).bytes,
          packet.port,
        );
        final [host, mapped] = await gathering;
        expect(agent.stunResponses, 1);
        expect(agent.gatheringErrors, isEmpty);
        expect(host.type, IceCandidateType.host);
        expect(host.port, packet.port);
        expect(mapped.type, IceCandidateType.srflx);
        expect(mapped.port, mappedPort);
        expect(mapped.relatedAddress, reveal ? host.address : '0.0.0.0');
        expect(mapped.relatedPort, reveal ? host.port : 9);
      },
    );
  }

  test(
    'rejects incompatible components before starting the checklist',
    () async {
      final agent = _agent();
      final host = (await agent.gather()).single;
      final other = IceCandidate(
        component: 2,
        foundation: host.foundation,
        type: host.type,
        address: host.address,
        port: host.port,
        priority: host.priority,
      );
      expect(
        () => agent.start(
          remoteUfrag: _ufrag,
          remotePassword: _password,
          candidates: [host, other],
        ),
        throwsArgumentError,
      );
      expect(agent.state, IceConnectionState.ready);
      expect(agent.checklist, isEmpty);
      agent.start(
        remoteUfrag: _ufrag,
        remotePassword: _password,
        candidates: [],
      );
      expect(agent.state, IceConnectionState.checking);
    },
  );

  test(
    'without a remote path, nomination times out and closes cleanly',
    () async {
      final agent = _agent(timeout: const Duration(milliseconds: 60));
      await agent.gather();
      agent.start(
        remoteUfrag: _ufrag,
        remotePassword: _password,
        candidates: [],
      );
      await expectLater(agent.connected, throwsA(isA<TimeoutException>()));
      expect(agent.state, IceConnectionState.failed);
      expect(agent.selectedPair, isNull);
      await agent.close();
      expect(agent.state, IceConnectionState.closed);
    },
  );
}
