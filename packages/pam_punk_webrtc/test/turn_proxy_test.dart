import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/src/ice/turn_stream.dart'
    show TurnStreamTransport;
import 'package:test/test.dart';

void main() {
  final local = InternetAddress.loopbackIPv4;
  final server = InternetAddress('127.0.0.2');
  const hostname = 'relay.example.test';
  const port = 5349;
  const deadline = Duration(seconds: 3);
  late ServerSocket proxy;

  setUp(() async {
    proxy = await ServerSocket.bind(local, 0);
    addTearDown(proxy.close);
  });

  Future<TurnStreamTransport> connect(
    IceProxyDialer dialer, {
    bool tls = false,
    Duration timeout = deadline,
    Future<void>? cancelled,
  }) => TurnStreamTransport.connect(
    bindAddress: local,
    server: server,
    serverPort: port,
    host: hostname,
    tls: tls,
    timeout: timeout,
    proxyDialer: dialer,
    cancelled: cancelled,
  );

  // Consume a one-byte greeting before granting access to the raw tunnel.
  // Both the TURN and TLS layers must take over this single subscription.
  Future<RawSocket> handshake(
    InternetAddress bindAddress,
    InternetAddress target,
    int targetPort,
    Duration timeout,
    Future<void> cancelled,
  ) async {
    expect(bindAddress, local);
    expect(target, server);
    expect(targetPort, port);
    expect(timeout, deadline);
    final raw = await RawSocket.connect(
      local,
      proxy.port,
      sourceAddress: bindAddress,
    );
    raw.writeEventsEnabled = false;
    final ready = Completer<RawSocket>();
    late final StreamSubscription<RawSocketEvent> events;
    events = raw.listen((event) {
      if (event != RawSocketEvent.read || ready.isCompleted) return;
      final greeting = raw.read(1);
      if (greeting == null) return;
      expect(greeting, [6]);
      ready.complete(IceProxyTunnel.handoff(raw, events));
    });
    return ready.future.timeout(deadline);
  }

  test('A proxy tunnel preserves the TURN endpoint and reuses the handshake subscription', () async {
    final listener = proxy.listen((peer) {
      addTearDown(peer.destroy);
      peer.add([6]);
      peer.listen(peer.add);
    });
    addTearDown(listener.cancel);
    final tunnel = await connect(handshake);
    addTearDown(tunnel.close);
    final result = Completer<(Uint8List, InternetAddress, int)>();
    tunnel.listen(
      (data, address, port) => result.complete((data, address, port)),
      result.completeError,
    );
    final bytes = Uint8List.fromList([0x40, 0, 0, 3, 1, 2, 3]);
    expect(
      () => tunnel.send(bytes, local, proxy.port),
      throwsA(isA<SocketException>()),
    );
    tunnel.send(bytes, server, port);
    final (reply, address, sourcePort) = await result.future.timeout(deadline);
    expect(reply, [...bytes, 0]);
    expect(address, server);
    expect(sourcePort, port);
  });

  test('TLS inside a proxy uses the TURN URI hostname and rejects a plaintext endpoint', () async {
    final hello = Completer<List<int>>();
    final listener = proxy.listen((peer) {
      addTearDown(peer.destroy);
      final bytes = <int>[];
      peer.add([6]);
      peer.listen((part) {
        bytes.addAll(part);
        if (bytes.length < 5 || hello.isCompleted) return;
        final recordLength = (bytes[3] << 8) | bytes[4];
        if (bytes.length < recordLength + 5) return;
        hello.complete(bytes);
        peer.destroy();
      });
    });
    addTearDown(listener.cancel);
    await expectLater(
      connect(handshake, tls: true),
      throwsA(isA<IOException>()),
    );
    final bytes = await hello.future.timeout(deadline);
    expect(bytes.first, 0x16);
    expect(String.fromCharCodes(bytes), contains(hostname));
  });

  for (final timeout in [false, true]) {
    test(
      'A ${timeout ? "timed out" : "cancelled"} proxy dial releases a late socket',
      () async {
        final started = Completer<Future<void>>();
        final delayed = Completer<RawSocket>();
        final cancel = Completer<void>();
        final result = connect(
          (_, _, _, _, stop) {
            started.complete(stop);
            return delayed.future;
          },
          timeout: timeout ? const Duration(milliseconds: 80) : deadline,
          cancelled: cancel.future,
        );
        final cancelled = await started.future;
        final failed = expectLater(
          result,
          throwsA(timeout ? isA<TimeoutException>() : isA<SocketException>()),
        );
        if (!timeout) cancel.complete();
        await failed;
        await cancelled.timeout(deadline);

        final accepted = proxy.first;
        final raw = await RawSocket.connect(local, proxy.port);
        addTearDown(raw.close);
        final peer = await accepted.timeout(deadline);
        addTearDown(peer.destroy);
        delayed.complete(raw);
        await peer.drain<void>().timeout(deadline);
      },
    );
  }

  test(
    'A configured proxy failure cannot fall back to a direct TURN connection',
    () async {
      var direct = false;
      final listener = proxy.listen((peer) {
        direct = true;
        peer.destroy();
      });
      addTearDown(listener.cancel);
      var dials = 0;
      final agent = IceAgent(
        configuration: WebRtcConfiguration(
          bindAddresses: [local],
          iceTransportPolicy: IceTransportPolicy.relay,
          iceServers: [
            IceServer(
              urls: ['turn:127.0.0.1:${proxy.port}?transport=tcp'],
              username: 'user',
              credential: 'secret',
              proxyDialer: (bind, address, targetPort, _, _) async {
                dials++;
                expect(bind, local);
                expect(address, local);
                expect(targetPort, proxy.port);
                throw const SocketException('Proxy refused the tunnel');
              },
            ),
          ],
        ),
        onDatagram: (_) => fail('Unexpected application data'),
      );
      addTearDown(agent.close);
      await expectLater(agent.gather(), throwsA(isA<SocketException>()));
      expect(dials, 1);
      expect(direct, isFalse);
    },
  );
}
