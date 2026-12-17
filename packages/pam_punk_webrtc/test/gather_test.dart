import 'dart:async';
import 'dart:io';

import 'package:pam_punk_webrtc/src/ice/candidate.dart';
import 'package:pam_punk_webrtc/src/ice/configuration.dart';
import 'package:pam_punk_webrtc/src/ice/gather.dart';
import 'package:pam_punk_webrtc/src/stun/message.dart';
import 'package:test/test.dart';

void main() {
  final v4 = InternetAddress.loopbackIPv4;
  final v6 = InternetAddress.loopbackIPv6;
  final other = InternetAddress('127.0.0.2');
  const user = 'gatherer';
  const password = 'unit-test';
  const realm = 'turn.test';
  final key = StunMessage.longTermKey(user, realm, password);

  // Bound only to the loopback interface. Return a distinct mapping for
  // each STUN discovery, and a single relayed address per address family.
  Future<int> listen(
    InternetAddress address, {
    int port = 0,
    bool Function(Datagram)? ignore,
  }) async {
    final socket = await RawDatagramSocket.bind(
      address,
      port,
      reuseAddress: false,
    );
    addTearDown(socket.close);
    socket.writeEventsEnabled = false;
    final mappedPorts = <String, int>{};
    final subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final incoming = socket.receive()!;
      if (ignore?.call(incoming) ?? false) return;
      final request = StunMessage.decode(incoming.data);
      if (request.method == StunMethod.refresh) return;
      StunMessage response;
      if (request.method == StunMethod.binding) {
        final mapped = mappedPorts.putIfAbsent(
          request.transactionId.toString(),
          () => 20000 + mappedPorts.length,
        );
        response = request.success(address, mapped);
      } else {
        expect(request.method, StunMethod.allocate);
        final challenge = request.username == null;
        response = StunMessage(
          method: StunMethod.allocate,
          messageClass: challenge ? StunClass.error : StunClass.success,
          transactionId: request.transactionId,
          integrityKey: challenge ? null : key,
          attributes: challenge
              ? [
                  StunAttribute.error(401),
                  StunAttribute.text(StunAttr.realm, realm),
                  StunAttribute.text(StunAttr.nonce, 'nonce'),
                ]
              : [
                  StunAttribute.address(
                    StunAttr.xorRelayedAddress,
                    address,
                    17000,
                    transactionId: request.transactionId,
                  ),
                  StunAttribute.uint32(StunAttr.lifetime, 600),
                ],
        );
      }
      socket.send(response.bytes, incoming.address, incoming.port);
    });
    addTearDown(subscription.cancel);
    return socket.port;
  }

  IceGatherer gatherer(
    int port, {
    List<InternetAddress>? bind,
    List<InternetAddress>? endpoints,
    Future<List<InternetAddress>> Function(String)? lookup,
    IceTransportPolicy policy = IceTransportPolicy.relay,
    Duration timeout = const Duration(seconds: 5),
    int stun = 0,
  }) {
    final result = IceGatherer(
      WebRtcConfiguration(
        bindAddresses: bind ?? [v4],
        gatherTimeout: timeout,
        iceServers: [
          IceServer(
            urls: [
              'turn:turn.test:$port',
              ...List.filled(stun, 'stun:127.0.0.1:$port'),
            ],
            username: user,
            credential: password,
          ),
        ],
        iceTransportPolicy: policy,
      ),
      (route, bytes, address, port) {
        final message = StunMessage.decode(bytes);
        expect(route.client.receive(message, address, port), isTrue);
      },
      (_, error) => fail(error.toString()),
      lookup: lookup ?? (_) async => endpoints ?? [v4],
    );
    addTearDown(result.close);
    return result;
  }

  test(
    'TURN falls back when the preferred interface cannot reach the server',
    () async {
      final port = await listen(v4, ignore: (packet) => packet.address != v4);
      final g = gatherer(port, bind: [other, v4]);
      final result = await g.gather().timeout(const Duration(seconds: 2));
      expect(result.single.type, IceCandidateType.relay);
      expect(result.single.relatedAddress, '0.0.0.0');
      expect(result.single.relatedPort, 9);
      expect(g.routes, hasLength(1));
      expect(g.problems, isEmpty);
    },
  );

  test(
    'TURN falls back across DNS endpoints and keeps both address families',
    () async {
      final port = await listen(v4);
      await listen(v6, port: port);
      final g = gatherer(port, bind: [v4, v6], endpoints: [other, v4, v6]);
      final result = await g.gather().timeout(const Duration(seconds: 2));
      expect(
        result.map((c) => c.address),
        unorderedEquals(['127.0.0.1', '::1']),
      );
      expect(
        result.map((c) => c.relatedAddress),
        unorderedEquals(['0.0.0.0', '::']),
      );
      expect(
        result.every(
          (c) => c.type == IceCandidateType.relay && c.relatedPort == 9,
        ),
        isTrue,
      );
      expect(g.problems, isEmpty);
    },
  );

  test(
    'Mapped addresses cannot crowd a relay out of the 64-candidate answer',
    () async {
      final port = await listen(v4);
      final g = gatherer(
        port,
        policy: IceTransportPolicy.all,
        bind: [
          v4,
          other,
          InternetAddress('127.0.0.3'),
          InternetAddress('127.0.0.4'),
        ],
        stun: 15,
      );
      final result = await g.gather();
      expect(g.stunResponses, 60);
      expect(result, hasLength(64));
      expect(
        result.where((c) => c.type == IceCandidateType.host),
        hasLength(4),
      );
      final relay = result.last;
      expect(relay.type, IceCandidateType.relay);
      expect(relay.relatedAddress, '0.0.0.0');
      expect(relay.relatedPort, 9);
    },
  );

  test('Many unresponsive TURN paths share one timeout', () async {
    final port = await listen(v4, ignore: (_) => true);
    final g = gatherer(
      port,
      bind: [v4, other],
      endpoints: [v4, other],
      timeout: const Duration(milliseconds: 150),
    );
    await expectLater(
      g.gather().timeout(const Duration(milliseconds: 500)),
      throwsA(isA<SocketException>()),
    );
    expect(g.routes, isEmpty);
    expect(g.problems, hasLength(1));
  });

  test(
    'Closing the gatherer cancels both lookup and in-flight TURN work',
    () async {
      for (final dns in [true, false]) {
        final started = Completer<void>();
        final unresolved = Completer<List<InternetAddress>>();
        final port = await listen(
          v4,
          ignore: (_) {
            if (!started.isCompleted) started.complete();
            return true;
          },
        );
        final g = gatherer(
          port,
          bind: [v4, other],
          lookup: (_) async {
            if (!dns) return [v4];
            started.complete();
            return unresolved.future;
          },
        );
        final done = expectLater(g.gather(), throwsStateError);
        await started.future.timeout(const Duration(seconds: 2));
        await g.close();
        await done.timeout(const Duration(seconds: 1));
        unresolved.complete([v4]);
        expect(g.routes, isEmpty);
      }
    },
  );
}
