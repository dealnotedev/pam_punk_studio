import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

IceAgent _agent([WebRtcConfiguration? options]) {
  final agent = IceAgent(
    configuration:
        options ??
        WebRtcConfiguration(bindAddresses: [InternetAddress.loopbackIPv4]),
  );
  addTearDown(agent.close);
  return agent;
}

void main() {
  test(
    'Dial and accept retain early trickle and expose a datagram connection',
    () async {
      final a = _agent();
      final b = _agent();
      b.addRemoteCandidate((await a.gather()).single);
      a.addRemoteCandidate((await b.gather()).single);
      final connections = await Future.wait([
        a.dial(b.ufrag, b.password),
        b.accept(a.ufrag, a.password),
      ]).timeout(const Duration(seconds: 5));
      final first = connections.first, second = connections.last;
      expect(first, same(a.connection));
      expect(a.role, IceRole.controlling);
      expect(b.role, IceRole.controlled);
      expect(a.remoteCredentials?.ufrag, b.ufrag);
      expect(first.write(Uint8List.fromList([1, 2, 3])), 3);
      final packet = await second.readWithAttributes().timeout(
        const Duration(seconds: 2),
      );
      expect(packet.bytes, [1, 2, 3]);
      expect(packet.pair.id, second.selectedPair!.id);
      expect(first.bytesSent, second.bytesReceived);
      expect(second.write(packet.bytes, pair: packet.pair), 3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await first.read(), [1, 2, 3]);
      expect(
        () => first.write(StunMessage.bindingRequest().bytes),
        throwsArgumentError,
      );
      expect(first.droppedPackets, 0);
      final pending = expectLater(first.read(), throwsStateError);
      final oldOptions = a.configuration;
      final replacement = WebRtcConfiguration(
        bindAddresses: [InternetAddress.loopbackIPv4],
        lite: true,
      );
      await a.restart(configuration: replacement);
      await pending;
      expect(a.configuration, isNot(same(oldOptions)));
      expect(a.configuration.lite, isTrue);
      expect(a.remoteCredentials, isNull);
      expect(a.connection, isNot(same(first)));
      expect(a.connection.bytesSent, 0);
      expect(() => first.write(packet.bytes), throwsStateError);
      await first.close();
      expect(a.state, IceConnectionState.ready);
    },
  );

  test('Changing a deadline affects a pending read and resets for the next operation', () async {
    final connection = _agent().connection;
    final pending = expectLater(
      connection.read(),
      throwsA(isA<TimeoutException>()),
    );
    await expectLater(connection.read(), throwsStateError);
    connection.setDeadline(
      DateTime.now().add(const Duration(milliseconds: 25)),
    );
    await pending;
    expect(
      () => connection.write(Uint8List(1)),
      throwsA(isA<TimeoutException>()),
    );
    connection.setDeadline(null);
    final waiting = expectLater(connection.read(), throwsStateError);
    await connection.close();
    await waiting;
  });

  test(
    'Preconfigured peer credentials and lite role are applied at start',
    () async {
      final a = _agent();
      final b = _agent(
        WebRtcConfiguration(
          bindAddresses: [InternetAddress.loopbackIPv4],
          lite: true,
        ),
      );
      a.setRemoteIceLite(true);
      a.setRemoteCredentials(b.ufrag, b.password);
      b.addRemoteCandidate((await a.gather()).single);
      a.addRemoteCandidate((await b.gather()).single);
      a.start();
      await b.accept(a.ufrag, a.password).timeout(const Duration(seconds: 4));
      await a.connected;
      expect(a.role, IceRole.controlling);
      expect(() => a.setRemoteIceLite(false), throwsStateError);
      expect(
        () => a.setRemoteCredentials(b.ufrag, b.password),
        throwsStateError,
      );
    },
  );

  test(
    'Network monitoring trickles a new interface without rebinding the old one',
    () async {
      var enableV6 = false;
      final agent = _agent(
        WebRtcConfiguration(
          bindAddresses: [
            InternetAddress.loopbackIPv4,
            InternetAddress.loopbackIPv6,
          ],
          networkTypes: {IceNetworkType.udp4, IceNetworkType.udp6},
          ipFilter: (ip) => ip.type == InternetAddressType.IPv4 || enableV6,
          networkMonitorInterval: const Duration(milliseconds: 40),
        ),
      );
      final events = <IceCandidate?>[];
      final sub = agent.candidates.listen(events.add);
      addTearDown(sub.cancel);
      final initial = (await agent.gather()).single;
      final next = agent.candidates.firstWhere(
        (candidate) => candidate?.address == '::1',
      );
      enableV6 = true;
      expect((await next.timeout(const Duration(seconds: 3)))?.address, '::1');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(agent.gatheringState, IceGatheringState.gathering);
      expect(events, hasLength(2));
      expect(events, isNot(contains(null)));
      expect(agent.localCandidates, hasLength(2));
      expect(agent.localCandidates.first.port, initial.port);
    },
  );
}
