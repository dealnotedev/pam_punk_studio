import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/dtls.dart';
import 'package:test/test.dart';

final _ip = InternetAddress.loopbackIPv4;
const _deadline = Duration(seconds: 5);
late final DtlsCredentials _identity;

DtlsConfig _server() => DtlsConfig(
  credentials: _identity,
  handshakeTimeout: _deadline,
  connectionIdLength: 8,
  mtu: 180,
);

DtlsConfig _client({Duration timeout = _deadline}) => DtlsConfig(
  verifyPeer: DtlsConfig.pinnedSha256(
    sha256.convert(_identity.chain.first).bytes,
  ),
  handshakeTimeout: timeout,
  connectionIdLength: 5,
);

Future<DtlsListener> _listen({
  int maxConnections = 4,
  int maxPending = 2,
  bool Function(DtlsAddress remote)? onConnectionAttempt,
}) async {
  final listener = await DtlsListener.bind(
    _ip,
    0,
    config: _server(),
    maxPending: maxPending,
    maxConnections: maxConnections,
    onConnectionAttempt: onConnectionAttempt,
  );
  addTearDown(listener.close);
  return listener;
}

Future<DtlsSocket> _connect(int port) async {
  final socket = await DtlsSocket.connect(
    _ip,
    port,
    bindAddress: _ip,
    config: _client(),
  );
  addTearDown(socket.close);
  return socket;
}

Future<RawDatagramSocket> _udp([int port = 0]) async {
  final socket = await RawDatagramSocket.bind(_ip, port, reuseAddress: false);
  socket.writeEventsEnabled = false;
  addTearDown(socket.close);
  return socket;
}

void main() {
  setUpAll(() => _identity = DtlsCredentials.selfSigned());

  test('independent UDP associations share one listener and preserve packets', () async {
    final listener = await _listen();
    final clients = await Future.wait([
      _connect(listener.port),
      _connect(listener.port),
    ]);
    // Attach after both handshakes. Neither accepted connection should be lost.
    final accepted = await listener.connections
        .take(2)
        .toList()
        .timeout(_deadline);
    for (final client in clients) {
      final server = accepted.singleWhere((s) => s.remote == client.local);
      expect(server.local, client.remote);
      expect(server.local.address, listener.address);
      expect(server.local.port, listener.port);
      expect(
        server.connection.localConnectionId,
        client.connection.remoteConnectionId,
      );
      final messages = server.packets.take(2).toList();
      client.send(Uint8List.fromList([0, 2, 255]));
      client.send(Uint8List.fromList([1]));
      expect(await messages.timeout(_deadline), [
        [0, 2, 255],
        [1],
      ]);
      server.send(Uint8List.fromList([7, 0]));
      expect(await client.packets.first.timeout(_deadline), [7, 0]);
      await server.close();
      await server.close();
      expect(() => server.send(Uint8List(1)), throwsA(isA<SocketException>()));
    }
    await listener.close();
    await listener.close();
    expect((await _udp(listener.port)).port, listener.port);
  });

  test(
    'failed and cancelled client handshakes release the bound port',
    () async {
      final source = await _udp();
      final port = source.port;
      source.close();
      final sink = await _udp();
      final cancelled = Completer<void>();
      final attempt = DtlsSocket.connect(
        _ip,
        sink.port,
        bindAddress: _ip,
        bindPort: port,
        config: _client(),
        cancelled: cancelled.future,
      );
      await sink.firstWhere((e) => e == RawSocketEvent.read).timeout(_deadline);
      cancelled.complete();
      await expectLater(attempt, throwsA(isA<SocketException>()));
      final listener = await _listen();
      await expectLater(
        DtlsSocket.connect(
          _ip,
          listener.port,
          bindAddress: _ip,
          bindPort: port,
          config: DtlsConfig(
            verifyPeer: DtlsConfig.pinnedSha256(Uint8List(32)),
            handshakeTimeout: _deadline,
          ),
        ),
        throwsA(isA<HandshakeException>()),
      );
      expect((await _udp(port)).port, port);
      final client = await _connect(listener.port);
      expect(
        (await listener.connections.first.timeout(_deadline)).remote,
        client.local,
      );
    },
  );

  test(
    'connections are bounded and closing an accepted peer frees a slot',
    () async {
      final listener = await _listen(maxConnections: 1);
      final peers = StreamIterator(listener.connections);
      addTearDown(peers.cancel);
      await _connect(listener.port);
      expect(await peers.moveNext().timeout(_deadline), isTrue);
      await _expectTimeout(listener);
      await peers.current.close();
      final next = await _connect(listener.port);
      expect(await peers.moveNext().timeout(_deadline), isTrue);
      expect(peers.current.remote, next.local);
      final closed = next.packets.isEmpty;
      await listener.close();
      expect(await closed.timeout(_deadline), isTrue);
      expect(await peers.moveNext().timeout(_deadline), isFalse);
    },
  );

  test('a pending ClientHello counts against the handshake limit', () async {
    final listener = await _listen(maxPending: 1);
    final stalled = await _udp();
    final initiator = DtlsConnection(
      isClient: true,
      config: _client(),
      transmit: (packet) => stalled.send(packet, _ip, listener.port),
    );
    addTearDown(initiator.close);
    initiator.start();
    // Receiving the cookie challenge proves this peer occupies a pending slot.
    await stalled
        .firstWhere((e) => e == RawSocketEvent.read)
        .timeout(_deadline);
    await _expectTimeout(listener);
    await listener.close();
    expect((await _udp(listener.port)).port, listener.port);
  });

  test(
    'attempt filter runs once per handshake before allocating a slot',
    () async {
      var allow = false;
      final attempts = <DtlsAddress>[];
      final listener = await _listen(
        maxPending: 1,
        onConnectionAttempt: (remote) {
          attempts.add(remote);
          return allow;
        },
      );
      final noise = await _udp();
      noise.send([22, 0xfe, 0xfd], _ip, listener.port);
      await _expectTimeout(listener);
      expect(attempts, hasLength(1));
      expect(attempts.single.address, _ip);
      allow = true;
      final client = await _connect(listener.port);
      final server = await listener.connections.first.timeout(_deadline);
      expect(attempts, hasLength(2));
      expect(attempts.last, client.local);
      expect(server.remote, client.local);
    },
  );

  test(
    'shutdown ends acceptance but preserves accepted UDP associations',
    () async {
      final listener = await _listen();
      final peers = StreamIterator(listener.connections);
      addTearDown(peers.cancel);
      final client = await _connect(listener.port);
      expect(await peers.moveNext().timeout(_deadline), isTrue);
      final server = peers.current;
      final ended = peers.moveNext();
      await listener.shutdown();
      await listener.shutdown();
      expect(await ended.timeout(_deadline), isFalse);
      await _expectTimeout(listener);
      client.send(Uint8List.fromList([23]));
      expect(await server.packets.first.timeout(_deadline), [23]);
      server.send(Uint8List.fromList([42]));
      expect(await client.packets.first.timeout(_deadline), [42]);
      await server.close();
      expect((await _udp(listener.port)).port, listener.port);
    },
  );

  test('shutdown releases completed but unclaimed associations', () async {
    final listener = await _listen();
    final client = await _connect(listener.port);
    final closed = client.packets.isEmpty;
    await listener.shutdown().timeout(_deadline);
    expect(await closed.timeout(_deadline), isTrue);
    expect(await listener.connections.isEmpty.timeout(_deadline), isTrue);
    expect((await _udp(listener.port)).port, listener.port);
  });

  for (final server in [true, false]) {
    test(
      'CID migration requires a new authenticated sequence on the ${server ? "server" : "client"}',
      () async {
        await _testMigration(server);
      },
    );
  }
}

Future<void> _expectTimeout(DtlsListener listener) => expectLater(
  DtlsSocket.connect(
    _ip,
    listener.port,
    bindAddress: _ip,
    config: _client(timeout: const Duration(milliseconds: 200)),
  ),
  throwsA(isA<TimeoutException>()),
);

// Use the engine directly at the opposite endpoint so individual ciphertext
// records can be reordered and replayed from different UDP source ports.
Future<void> _testMigration(bool server) async {
  final original = await _udp();
  final moved = await _udp();
  final listener = server ? await _listen() : null;
  var port = listener?.port;
  final captured = <Uint8List>[];
  var capture = false;
  final peer = DtlsConnection(
    isClient: server,
    config: server ? _client() : _server(),
    transmit: (packet) {
      if (capture) {
        captured.add(Uint8List.fromList(packet));
      } else {
        original.send(packet, _ip, port!);
      }
    },
  );
  addTearDown(peer.close);
  final events = original.listen((event) {
    if (event != RawSocketEvent.read) return;
    final packet = original.receive();
    if (packet != null) {
      port ??= packet.port;
      peer.receive(packet.data);
    }
  });
  addTearDown(events.cancel);
  peer.start();
  final socket = listener != null
      ? await listener.connections.first.timeout(_deadline)
      : await _connect(original.port);
  await peer.connected.timeout(_deadline);
  expect(socket.remote.port, original.port);
  final messages = StreamIterator(socket.packets);
  addTearDown(messages.cancel);
  capture = true;
  for (var i = 0; i < 4; i++) {
    peer.send(Uint8List.fromList([i]));
  }
  expect(captured, hasLength(4));
  expect(captured.first.first, 25);
  Future<void> receive(int value) async {
    expect(await messages.moveNext().timeout(_deadline), isTrue);
    expect(messages.current, [value]);
    expect(socket.remote.port, moved.port);
  }

  moved.send(captured[2], _ip, port!);
  await receive(2);
  // Deliver a fresh but older record without rolling the address back.
  original.send(captured[0], _ip, port!);
  await receive(0);
  final forged = Uint8List.fromList(captured[3]);
  forged.last ^= 1;
  // Keep the replay, forged record and valid marker in a single datagram
  // so the marker proves that both rejected records actually arrived.
  final batch = Uint8List.fromList([...captured[2], ...forged, ...captured[1]]);
  expect(original.send(batch, _ip, port!), batch.length);
  await receive(1);
  moved.send(captured[3], _ip, port!);
  await receive(3);
  socket.send(Uint8List.fromList([4]));
  await moved.firstWhere((e) => e == RawSocketEvent.read).timeout(_deadline);
}
