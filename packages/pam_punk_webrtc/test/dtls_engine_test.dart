import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cipherlib/cipherlib.dart';
import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/dtls.dart';
import 'package:test/test.dart';

final _secret = Uint8List.fromList(List.generate(32, (i) => i + 1));
final _payload = Uint8List.fromList([0, 222, 255, 7, 0]);
DtlsConfig _psk({
  int? cid,
  int sessions = 0,
  DtlsPsk? callback,
  bool Function(DtlsConnectionState)? verify,
  Duration lifetime = const Duration(minutes: 5),
  int replayWindow = 64,
}) => DtlsConfig(
  cipherSuites: const [DtlsCipherSuite.pskAes128GcmSha256],
  psk: callback ?? (_) => _secret,
  connectionIdLength: cid,
  sessionCapacity: sessions,
  sessionLifetime: lifetime,
  verifyConnection: verify,
  replayWindow: replayWindow,
  flightInterval: const Duration(milliseconds: 30),
  backoff: false,
);

/// Separate queues let each test lose or reorder whole flights deterministically.
final class _Link {
  _Link(DtlsConfig caller, DtlsConfig listener) {
    client = DtlsConnection(
      isClient: true,
      config: caller,
      transmit: toServer.add,
      onData: received.add,
      onError: errors.add,
    );
    server = DtlsConnection(
      isClient: false,
      config: listener,
      transmit: toClient.add,
      onData: received.add,
      onError: errors.add,
    );
    addTearDown(() {
      client.close();
      server.close();
    });
    client.start();
  }
  late DtlsConnection client, server;
  final received = <Uint8List>[],
      toServer = <Uint8List>[],
      toClient = <Uint8List>[];
  final errors = <Object>[];

  void deliver({bool reverse = false}) {
    for (final (to, queue) in [(server, toServer), (client, toClient)]) {
      final flight = (reverse ? queue.reversed : queue).toList();
      queue.clear();
      for (final d in flight) {
        to.receive(d);
        // A reusable transport receive buffer can change after the callback.
        d.fillRange(0, d.length, 0);
      }
    }
  }

  void finish({bool reverse = false}) {
    for (
      var i = 0;
      i < 12 && (toServer.isNotEmpty || toClient.isNotEmpty);
      i++
    ) {
      deliver(reverse: reverse);
    }
    expect(errors, isEmpty);
    expect(client.isConnected, isTrue);
    expect(server.isConnected, isTrue);
    expect(toClient, isEmpty);
    expect(toServer, isEmpty);
    expect(
      client.exportKeyingMaterial('test', 48),
      server.exportKeyingMaterial('test', 48),
    );
  }
}

// Exercise a private suite with a distinct wire ID and the standard
// ChaCha20-Poly1305 construction from RFC 7905.
final class _PrivateProtection implements DtlsRecordProtection {
  _PrivateProtection(Uint8List key, this.iv, Uint8List macKey)
    : cipher = ChaCha20Poly1305(key);
  final ChaCha20Poly1305 cipher;
  final Uint8List iv;
  Uint8List nonce(DtlsRecordContext record) {
    final result = iv.sublist(0);
    final n = ByteData.sublistView(result);
    n.setUint64(4, n.getUint64(4) ^ (record.epoch << 48 | record.sequence));
    return result;
  }

  @override
  Uint8List encrypt(DtlsRecordContext record, Uint8List plaintext) =>
      cipher.encrypt(
        plaintext,
        nonce: nonce(record),
        aad: record.additionalData(plaintext.length),
      );
  @override
  Uint8List? decrypt(DtlsRecordContext record, Uint8List ciphertext) {
    if (ciphertext.length < 16) return null;
    try {
      return cipher.decrypt(
        ciphertext,
        nonce: nonce(record),
        aad: record.additionalData(ciphertext.length - 16),
      );
    } on AuthenticationException {
      return null;
    }
  }

  @override
  void dispose() => cipher.dispose();
}

void main() {
  test('Application stores allow resumption across configs and reject revoked entries', () {
    final client = <String, DtlsSession>{}, server = <String, DtlsSession>{};
    DtlsConfig config(Map<String, DtlsSession> store, {int id = 1}) =>
        DtlsConfig(
          sessionStore: store,
          cipherSuites: [DtlsCipherSuite.pskAes128GcmSha256],
          psk: (_) => _secret,
          pskIdentity: [id],
        );
    _Link(config(client), config(server)).finish();
    expect(client.values.single.isClient, isTrue);
    expect(server.values.single.isClient, isFalse);
    final resumed = _Link(config(client), config(server))..finish();
    expect(resumed.client.resumed, isTrue);
    client.values.single.erase();
    expect(
      (_Link(config(client), config(server))..finish()).server.resumed,
      isFalse,
    );
    expect(
      (_Link(config(client, id: 2), config(server))..finish()).server.resumed,
      isFalse,
    );
  });

  test('Eviction from inside the authentication callback cannot resume erased keys', () {
    final client = _psk(sessions: 2);
    var clear = false;
    late final DtlsConfig server;
    server = _psk(
      sessions: 2,
      callback: (_) {
        if (clear) server.clearSessions();
        return _secret;
      },
    );
    _Link(client, server).finish();
    clear = true;
    final link = _Link(client, server)..finish();
    expect(link.server.resumed, isFalse);
  });

  test(
    'Handshake callbacks run once per message and agree on the debug export',
    () {
      final id = DtlsCredentials.selfSigned();
      final pin = DtlsConfig.pinnedSha256(sha256.convert(id.chain.first).bytes);
      var hello = 0, serverHello = 0, request = 0;
      final logs = <String>[];
      final config = DtlsConfig(
        credentials: id,
        verifyPeer: pin,
        clientAuth: DtlsClientAuth.require,
        helloRandomBytesGenerator: () => _secret.sublist(4),
        keyLogWriter: (line) =>
            logs.add(sha256.convert(line.codeUnits).toString()),
        clientHelloHook: (b) {
          hello++;
          return b;
        },
        serverHelloHook: (b) {
          serverHello++;
          return b;
        },
        certificateRequestHook: (b) {
          request++;
          return b;
        },
      );
      final link = _Link(config, config)..finish();
      expect(hello, 2);
      expect(serverHello, 1);
      expect(request, 1);
      expect(logs, hasLength(2));
      expect(logs[0], logs[1]);
      expect(link.server.state.remoteRandomBytes, _secret.sublist(4));
    },
  );

  test(
    'Single-use handover cannot be copied or resume after credential rotation',
    () {
      var key = _secret;
      final config = _psk(callback: (_) => key);
      final link = _Link(config, config)..finish();
      final port = ReceivePort();
      addTearDown(port.close);
      final handover = link.server.detach();
      expect(() => port.sendPort.send(handover), throwsArgumentError);
      key = Uint8List.fromList(key.reversed.toList());
      expect(
        () => handover.resume(transmit: link.toClient.add),
        throwsA(isA<HandshakeException>()),
      );
      expect(
        () => handover.resume(transmit: link.toClient.add),
        throwsStateError,
      );
    },
  );

  test('An SNI rejection cannot fall through to a PSK suite', () {
    final config = DtlsConfig(
      cipherSuites: const [DtlsCipherSuite.pskAes128GcmSha256],
      selectCredentials: (_) => null,
      psk: (_) => _secret,
    );
    final link = _Link(_psk(), config);
    link.deliver();
    link.deliver();
    expect(link.server.isConnected, isFalse);
    expect(link.errors.first, isA<HandshakeException>());
  });

  test('An explicit private suite uses the common handshake, CID and replay window', () {
    DtlsConfig config() => DtlsConfig(
      cipherSuites: [
        DtlsCustomCipherSuite(
          id: 0xff41,
          exchange: DtlsExchange.ecdhePsk,
          keyLength: 32,
          ivLength: 12,
          overhead: 16,
          createProtection: _PrivateProtection.new,
        ),
      ],
      connectionIdLength: 7,
      psk: (_) => _secret,
    );
    final link = _Link(config(), config())..finish();
    expect(link.server.cipherSuite!.id, 0xff41);
    link.server.send(_payload);
    final packet = link.toClient.single;
    final corrupt = packet.sublist(0);
    corrupt[corrupt.length - 1] ^= 1;
    link.client.receive(corrupt);
    link.client.receive(packet);
    link.client.receive(packet);
    expect(link.received, [_payload]);
  });

  test('Sealed handover authenticates state, requires exclusive import and preserves records', () {
    final config = _psk(cid: 8);
    final link = _Link(config, config)..finish();
    final old = link.server;
    final token = old.detach();
    final key = Uint8List.fromList(List.generate(32, (i) => 255 - i));
    final bytes = token.seal(key);
    expect(() => token.seal(key), throwsStateError);
    final claims = <String>{};
    DtlsHandover open(Uint8List data, DtlsConfig options) =>
        DtlsHandover.open(data, key: key, config: options, claim: claims.add);
    final tampered = bytes.sublist(0);
    tampered[24] ^= 1;
    expect(() => open(tampered, config), throwsFormatException);
    expect(
      () => open(bytes, _psk(cid: 8, replayWindow: 128)),
      throwsA(isA<HandshakeException>()),
    );
    expect(
      () => open(bytes, _psk(cid: 8, callback: (_) => Uint8List(32))),
      throwsA(isA<HandshakeException>()),
    );
    expect(claims, isEmpty);
    final recovered = open(bytes, config);
    expect(() => open(bytes, config), throwsStateError);
    link.server = recovered.resume(
      transmit: link.toClient.add,
      onData: link.received.add,
    );
    link.client.send(_payload);
    link.server.send(_payload);
    link.finish();
    expect(link.received, [_payload, _payload]);
  });

  test('Serializing a mutually authenticated server preserves its peer and last flight', () {
    final credentials = DtlsCredentials.selfSigned();
    final config = DtlsConfig(
      credentials: credentials,
      clientAuth: DtlsClientAuth.require,
      verifyPeer: DtlsConfig.pinnedSha256(
        sha256.convert(credentials.chain.first).bytes,
      ),
    );
    final link = _Link(config, config)..finish();
    final key = Uint8List.fromList(List.generate(32, (i) => 128 + i));
    final bytes = link.server.detach().seal(key);
    final claims = <String>{};
    final replacement = DtlsConfig(
      credentials: DtlsCredentials.selfSigned(),
      clientAuth: DtlsClientAuth.require,
      verifyPeer: config.verifyPeer,
    );
    expect(
      () => DtlsHandover.open(
        bytes,
        key: key,
        config: replacement,
        claim: claims.add,
      ),
      throwsA(isA<HandshakeException>()),
    );
    expect(claims, isEmpty);
    final restored = DtlsHandover.open(
      bytes,
      key: key,
      config: config,
      claim: claims.add,
    );
    link.server = restored.resume(
      transmit: link.toClient.add,
      onData: link.received.add,
    );
    expect(link.server.peerCertificates.single, credentials.chain.first);
    link.client.send(_payload);
    link.finish();
    expect(link.received, [_payload]);
  });

  test(
    'Reversed fragmented flights include Finished before CCS and key exchange',
    () {
      final id = DtlsCredentials.selfSigned();
      final config = DtlsConfig(
        credentials: id,
        mtu: 128,
        clientAuth: DtlsClientAuth.require,
        connectionIdLength: 8,
        verifyPeer: DtlsConfig.pinnedSha256(
          sha256.convert(id.chain.first).bytes,
        ),
      );
      final link = _Link(config, config)..finish(reverse: true);
      expect(link.server.peerCertificates.single, id.chain.first);
      link.client.send(_payload);
      link.deliver();
      expect(link.received.single, _payload);
    },
  );

  test(
    'Lost ClientHello is retransmitted with identical transcript bytes',
    () async {
      final link = _Link(_psk(), _psk());
      final initial = link.toServer.removeAt(0);
      await _until(() => link.toServer.isNotEmpty);
      final retry = link.toServer.first;
      expect(retry.sublist(13), initial.sublist(13));
      expect(retry[10], initial[10] + 1);
      link.finish();
    },
  );

  test(
    'Lost final flight is recovered without repeated application delivery',
    () async {
      final link = _Link(_psk(), _psk());
      link.deliver();
      link.deliver();
      for (final d in link.toServer) {
        link.server.receive(d);
      }
      link.toServer.clear();
      expect(link.server.isConnected, isTrue);
      expect(link.client.isConnected, isFalse);
      final lost = link.toClient.removeLast();
      link.toClient.clear();
      await _until(() => link.toServer.isNotEmpty);
      link.finish();
      link.client.receive(lost);
      link.server.send(_payload);
      final record = link.toClient.single;
      link.client.receive(record);
      link.client.receive(record);
      expect(link.received, [_payload]);
    },
  );

  test(
    'Application data arriving before the final flight waits for Finished',
    () {
      final link = _Link(_psk(replayWindow: 1), _psk());
      link.deliver();
      link.deliver();
      for (final d in link.toServer) {
        link.server.receive(d);
      }
      link.toServer.clear();
      link.server.send(_payload);
      final early = link.toClient.removeLast();
      link.client.receive(early);
      early.fillRange(0, early.length, 0);
      expect(link.received, isEmpty);
      link.finish(reverse: true);
      expect(link.received, [_payload]);
    },
  );

  test(
    'Both peers renew CIDs and exporter material on abbreviated handshakes',
    () {
      final client = _psk(cid: 6, sessions: 2),
          server = _psk(cid: 9, sessions: 2);
      final one = _Link(client, server)..finish();
      final two = _Link(client, server)..finish();
      expect(two.client.resumed, isTrue);
      expect(two.server.resumed, isTrue);
      expect(two.client.sessionId, one.client.sessionId);
      expect(two.client.localConnectionId, isNot(one.client.localConnectionId));
      expect(two.server.localConnectionId, isNot(one.server.localConnectionId));
      expect(two.client.remoteConnectionId, two.server.localConnectionId);
      expect(
        two.client.exportKeyingMaterial('app', 32),
        isNot(one.client.exportKeyingMaterial('app', 32)),
      );
      two.client.send(_payload);
      two.deliver();
      expect(two.received, [_payload]);
      client.clearSessions();
      expect((_Link(client, server)..finish()).client.resumed, isFalse);
    },
  );

  test(
    'Rotating a PSK or expiring a session forces a full handshake',
    () async {
      var key = _secret;
      final client = _psk(sessions: 2, callback: (_) => key);
      final server = _psk(sessions: 2, callback: (_) => key);
      final one = _Link(client, server)..finish();
      key = Uint8List.fromList(_secret.reversed.toList());
      final two = _Link(client, server)..finish();
      expect(two.client.resumed, isFalse);
      expect(two.server.sessionId, isNot(one.server.sessionId));
      final expiring = _psk(
        sessions: 1,
        lifetime: const Duration(milliseconds: 1),
      );
      final other = _psk(sessions: 2);
      _Link(other, expiring).finish();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect((_Link(other, expiring)..finish()).client.resumed, isFalse);
    },
  );

  test('Server PSK rotation rejects a stale cached client secret', () {
    var key = _secret;
    final server = _psk(sessions: 2, callback: (_) => key);
    final client = _psk(sessions: 2);
    _Link(client, server).finish();
    key = Uint8List.fromList(_secret.reversed.toList());
    final link = _Link(client, server);
    for (var i = 0; i < 4; i++) {
      link.deliver();
    }
    expect(link.server.isConnected, isFalse);
    expect(link.client.isConnected, isFalse);
    expect(link.server.resumed, isFalse);
  });

  test('A final policy may reject a cryptographically valid resumed peer', () {
    final client = _psk(sessions: 2);
    final server = _psk(sessions: 2, verify: (state) => !state.resumed);
    _Link(client, server).finish();
    final second = _Link(client, server);
    for (var i = 0; i < 5; i++) {
      second.deliver();
    }
    expect(second.errors.first, isA<HandshakeException>());
    expect(second.server.isConnected, isFalse);
  });

  test(
    'Client selector receives authorities and certificate request schemes',
    () {
      final id = DtlsCredentials.selfSigned();
      final pin = DtlsConfig.pinnedSha256(sha256.convert(id.chain.first).bytes);
      final name = Uint8List.fromList([48, 0]);
      var calls = 0;
      final client = DtlsConfig(
        verifyPeer: pin,
        certificateSignatureSchemes: [0x0403],
        selectClientCredentials: (request) {
          expect(request.types, contains(64));
          expect(request.signatureSchemes, contains(0x0403));
          expect(request.authorities.single, name);
          calls++;
          return id;
        },
      );
      final server = DtlsConfig(
        credentials: id,
        clientAuth: DtlsClientAuth.require,
        verifyPeer: pin,
        certificateAuthorities: [name],
      );
      _Link(client, server).finish();
      expect(calls, 1);
      final bad = _Link(
        DtlsConfig(verifyPeer: pin, certificateSignatureSchemes: [0x0401]),
        server,
      );
      bad.deliver();
      bad.deliver();
      expect(bad.errors.first, isA<HandshakeException>());
    },
  );

  test(
    'Exporter rejects reserved labels, non-empty context and inactive epochs',
    () {
      final link = _Link(_psk(), _psk());
      expect(
        () => link.client.exportKeyingMaterial('test', 1),
        throwsStateError,
      );
      link.finish();
      expect(link.client.state.remoteRandomBytes, hasLength(28));
      for (final label in [
        'client finished',
        'server finished',
        'master secret',
        'key expansion',
      ]) {
        expect(
          () => link.client.exportKeyingMaterial(label, 32),
          throwsArgumentError,
        );
      }
      expect(
        () => link.client.exportKeyingMaterial('test', 32, context: [1]),
        throwsUnsupportedError,
      );
      link.client.close();
      link.deliver();
      expect(link.server.isClosed, isTrue);
      expect(
        () => link.server.exportKeyingMaterial('test', 32),
        throwsStateError,
      );
    },
  );

  test(
    'Exclusive handover preserves CID, record counters, replay gaps and keys',
    () {
      final link = _Link(_psk(cid: 8), _psk(cid: 8))..finish();
      link.server.send(_payload);
      final original = link.toClient.removeLast();
      link.client.receive(original);
      link.client.send(_payload);
      final previous = link.toServer.single;
      final old = link.client;
      final state = old.detach();
      expect(old.isClosed, isTrue);
      expect(() => old.send(_payload), throwsStateError);
      expect(link.toServer, hasLength(1));
      link.client = state.resume(
        transmit: link.toServer.add,
        onData: link.received.add,
      );
      expect(() => state.resume(transmit: link.toServer.add), throwsStateError);
      expect(link.client.receive(original), isFalse);
      link.client.send(_payload);
      expect(link.toServer.last[10], previous[10] + 1);
      link.finish(reverse: true);
      expect(link.received, [_payload, _payload, _payload]);
      expect(
        link.client.state.localConnectionId,
        link.server.state.remoteConnectionId,
      );
    },
  );

  test(
    'Direct synchronous transports can exchange application data on open',
    () {
      late DtlsConnection client, server;
      final bytes = <Uint8List>[];
      server = DtlsConnection(
        isClient: false,
        config: _psk(),
        transmit: (d) => client.receive(d),
        onData: (d) => server.send(d),
      );
      client = DtlsConnection(
        isClient: true,
        config: _psk(),
        transmit: server.receive,
        onConnected: () => client.send(_payload),
        onData: bytes.add,
      );
      addTearDown(client.close);
      addTearDown(server.close);
      client.start();
      expect(bytes, [_payload]);
    },
  );
}

Future<void> _until(bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready() && elapsed.elapsed < const Duration(seconds: 2)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue);
}
