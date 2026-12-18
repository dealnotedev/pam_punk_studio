import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/dtls.dart';
import 'package:pam_punk_webrtc/src/dtls/handshake.dart' show Reader;
import 'package:test/test.dart';

import 'support/dtls_credentials.dart';
import 'support/dtls_pki.dart';

DtlsVerifier _pin(DtlsCredentials credentials) =>
    DtlsConfig.pinnedSha256(sha256.convert(credentials.chain.first).bytes);

/// Reliable in-memory delivery, including both cookie flights and fatal alerts.
/// Optional mutation targets plaintext handshake bodies in transit. The
/// sender's transcript is never changed by the transport.
final class _Pair {
  _Pair(DtlsConfig caller, DtlsConfig listener, {this.mutate}) {
    client = _make(caller, true);
    server = _make(listener, false);
    addTearDown(() {
      client.close();
      server.close();
    });
  }

  final void Function(int type, Uint8List body)? mutate;
  late final DtlsConnection client, server;
  final _pending = Queue<(bool, Uint8List)>();
  final clientErrors = <Object>[], serverErrors = <Object>[];
  final _received = <Uint8List>[];
  var _connected = 0;

  DtlsConnection _make(DtlsConfig config, bool isClient) => DtlsConnection(
    config: config,
    isClient: isClient,
    onError: (isClient ? clientErrors : serverErrors).add,
    onConnected: () => _connected++,
    onData: _received.add,
    transmit: (data) => _pending.add((isClient, Uint8List.fromList(data))),
  );

  void _deliver() {
    var count = 0;
    while (_pending.isNotEmpty) {
      if (++count > 256) fail('Unbounded DTLS flight');
      final (toServer, bytes) = _pending.removeFirst();
      if (mutate != null && bytes[0] == 22 && bytes[3] == 0 && bytes[4] == 0) {
        // 13-byte record + 12-byte handshake header, no fragmentation here.
        mutate!(bytes[13], Uint8List.sublistView(bytes, 25));
      }
      (toServer ? server : client).receive(bytes);
    }
  }

  Future<void> succeed() async {
    client.start();
    _deliver();
    expect(clientErrors, isEmpty);
    expect(serverErrors, isEmpty);
    expect(_connected, 2);
    await Future.wait([client.connected, server.connected]);
    client.send(Uint8List.fromList([5, 6]));
    server.send(Uint8List.fromList([7, 8]));
    _deliver();
    expect(_received, [
      [5, 6],
      [7, 8],
    ]);
  }

  Future<void> reject({required bool atClient, required String reason}) async {
    client.start();
    _deliver();
    expect(_connected, 0);
    expect(_received, isEmpty);
    final errors = atClient ? clientErrors : serverErrors;
    expect(
      errors,
      hasLength(1),
      reason: 'client=$clientErrors server=$serverErrors',
    );
    expect(errors.single.toString(), contains(reason));
    final failed = atClient ? client : server;
    expect(failed.isClosed, isTrue);
    await expectLater(failed.connected, throwsA(same(errors.single)));
    for (final peer in [client, server]) {
      expect(peer.isConnected, isFalse);
      expect(() => peer.send(Uint8List(1)), throwsStateError);
    }
  }
}

Uint8List _serverExtension(Uint8List body, int wanted) {
  final hello = Reader(body)
    ..take(34)
    ..vector8()
    ..take(3);
  final extensions = Reader(hello.vector16());
  while (!extensions.done) {
    final type = extensions.short();
    final value = extensions.vector16();
    if (type == wanted) return value;
  }
  throw StateError('Missing ServerHello extension $wanted');
}

void main() {
  final server = DtlsCredentials.selfSigned();
  final client = testEd25519Credentials();
  final trust = _pin(server);

  test('certificate trust is explicit on both roles', () {
    for (final isClient in [true, false]) {
      expect(
        () => DtlsConnection(
          isClient: isClient,
          config: DtlsConfig(
            credentials: server,
            clientAuth: DtlsClientAuth.require,
          ),
          transmit: (_) {},
        ),
        throwsArgumentError,
      );
    }
  });

  test('SNI selects the leaf and ALPN follows server preference after cookie validation', () async {
    final selected = testRsaCredentials();
    final calls = <String>[];
    final pair = _Pair(
      DtlsConfig(
        serverName: 'video.test',
        verifyPeer: (host, chain) {
          calls.add('verify $host');
          return _pin(selected)(host, chain);
        },
        supportedProtocols: ['clips/1', 'clips/2'],
        curves: [29, 24],
        signatureSchemes: [0x0805],
      ),
      DtlsConfig(
        credentials: server,
        selectCredentials: (host) {
          calls.add('select $host');
          return host == 'video.test' ? selected : null;
        },
        supportedProtocols: ['clips/2', 'clips/1'],
        curves: [24, 29],
      ),
    );
    await pair.succeed();
    expect(calls, ['select video.test', 'verify video.test']);
    for (final peer in [pair.client, pair.server]) {
      expect(peer.serverName, 'video.test');
      expect(peer.cipherSuite, DtlsCipherSuite.ecdheRsaAes128GcmSha256);
      expect(peer.negotiatedProtocol, 'clips/2');
      // Pion follows client group order and server ALPN preference.
      expect(peer.namedGroup, 29);
      expect(peer.extendedMasterSecret, isTrue);
    }
    expect(pair.client.peerCertificates, selected.chain);
  });

  test('declining SNI cannot fall back to the default certificate', () async {
    final pair = _Pair(
      DtlsConfig(serverName: 'unknown.test', verifyPeer: trust),
      DtlsConfig(credentials: server, selectCredentials: (_) => null),
    );
    await pair.reject(atClient: false, reason: 'cipher suite');
  });

  test('IP addresses are used for verification but omitted from SNI', () async {
    final names = <String>[];
    final pair = _Pair(
      DtlsConfig(
        serverName: '127.0.0.1',
        verifyPeer: (host, chain) {
          names.add(host);
          return trust(host, chain);
        },
      ),
      DtlsConfig(
        selectCredentials: (name) {
          names.add(name);
          return server;
        },
      ),
    );
    await pair.succeed();
    expect(names, ['', '127.0.0.1']);
  });

  test(
    'required mutual authentication handles independent leaf algorithms',
    () async {
      final pair = _Pair(
        DtlsConfig(credentials: client, verifyPeer: trust, mtu: 190),
        DtlsConfig(
          credentials: server,
          verifyPeer: _pin(client),
          clientAuth: DtlsClientAuth.require,
          mtu: 190,
        ),
      );
      await pair.succeed();
      expect(pair.server.peerCertificates, client.chain);
      expect(pair.client.peerCertificates, server.chain);
      expect(
        () => pair.server.peerCertificates.first[0] ^= 1,
        throwsUnsupportedError,
      );
    },
  );

  for (final atClient in [true, false]) {
    test(
      'the ${atClient ? "client" : "server"} verifier can reject an otherwise valid proof',
      () async {
        final pair = _Pair(
          DtlsConfig(
            credentials: client,
            verifyPeer: atClient ? _pin(client) : trust,
          ),
          DtlsConfig(
            credentials: server,
            verifyPeer: atClient ? _pin(client) : trust,
            clientAuth: DtlsClientAuth.require,
          ),
        );
        await pair.reject(atClient: atClient, reason: 'Untrusted DTLS');
      },
    );

    test(
      'an altered ${atClient ? "ServerKeyExchange" : "CertificateVerify"} is rejected despite matching pins',
      () async {
        final pair = _Pair(
          DtlsConfig(credentials: client, verifyPeer: trust),
          DtlsConfig(
            credentials: server,
            verifyPeer: _pin(client),
            clientAuth: DtlsClientAuth.require,
          ),
          mutate: (type, body) {
            if (type == (atClient ? 12 : 15)) body[body.length - 1] ^= 1;
          },
        );
        await pair.reject(atClient: atClient, reason: 'signature');
      },
    );
  }

  for (final mode in [DtlsClientAuth.request, DtlsClientAuth.require]) {
    test('client certificate omission with ${mode.name} policy', () async {
      final pair = _Pair(
        DtlsConfig(verifyPeer: trust),
        DtlsConfig(
          credentials: server,
          clientAuth: mode,
          verifyPeer: (_, _) => fail('No certificate was supplied'),
        ),
      );
      if (mode == DtlsClientAuth.request) {
        await pair.succeed();
        expect(pair.server.peerCertificates, isEmpty);
      } else {
        await pair.reject(atClient: false, reason: 'certificate required');
      }
    });
  }

  test(
    'an incompatible leaf cannot satisfy a required CertificateRequest',
    () async {
      final pair = _Pair(
        DtlsConfig(verifyPeer: trust, credentials: client),
        DtlsConfig(
          credentials: server,
          verifyPeer: _pin(client),
          clientAuth: DtlsClientAuth.require,
          signatureSchemes: [0x0403],
        ),
      );
      await pair.reject(atClient: false, reason: 'certificate required');
    },
  );

  for (final (caller, listener, reason) in [
    (
      DtlsConfig(verifyPeer: trust, supportedProtocols: ['v2']),
      DtlsConfig(credentials: server, supportedProtocols: ['v1']),
      'ALPN',
    ),
    (
      DtlsConfig(verifyPeer: trust, signatureSchemes: [0x0807]),
      DtlsConfig(credentials: server),
      'signature scheme',
    ),
    (
      DtlsConfig(verifyPeer: trust, srtpProfiles: [1]),
      DtlsConfig(credentials: server, srtpProfiles: [7]),
      'SRTP',
    ),
    (
      DtlsConfig(
        verifyPeer: trust,
        cipherSuites: [DtlsCipherSuite.ecdheRsaAes128GcmSha256],
      ),
      DtlsConfig(credentials: server),
      'cipher suite',
    ),
  ]) {
    test('server rejects peers with no common $reason', () async {
      await _Pair(caller, listener).reject(atClient: false, reason: reason);
    });
  }

  test('disjoint curves rule out all ECDHE suites', () async {
    final pair = _Pair(
      DtlsConfig(verifyPeer: trust, curves: [23]),
      DtlsConfig(credentials: server, curves: [29]),
    );
    await pair.reject(atClient: false, reason: 'cipher suite');
  });

  test(
    'signature_algorithms_cert covers the intermediate as well as the leaf',
    () async {
      final key = testP521Credentials();
      final chain = DtlsCredentials(
        chain: [TestPki.serverLeaf, TestPki.intermediateCa],
        signatureSchemes: key.signatureSchemes,
        sign: key.sign,
      );
      final pair = _Pair(
        DtlsConfig(
          verifyPeer: _pin(chain),
          certificateSignatureSchemes: [0x0503],
        ),
        DtlsConfig(credentials: chain),
      );
      await pair.reject(atClient: false, reason: 'certificate signature');
    },
  );

  test(
    'disjoint curves permit a mutually offered plain PSK fallback',
    () async {
      const suites = [
        DtlsCipherSuite.ecdhePskAes128CbcSha256,
        DtlsCipherSuite.pskAes128GcmSha256,
      ];
      DtlsConfig config(int group) => DtlsConfig(
        cipherSuites: suites,
        psk: (_) => Uint8List(16),
        pskIdentity: [42],
        curves: [group],
      );
      final pair = _Pair(config(23), config(29));
      await pair.succeed();
      for (final peer in [pair.client, pair.server]) {
        expect(peer.cipherSuite, DtlsCipherSuite.pskAes128GcmSha256);
        expect(peer.namedGroup, isNull);
      }
    },
  );

  test(
    'a mismatched cookie fails before the SNI selector sees the name',
    () async {
      var selections = 0;
      final pair = _Pair(
        DtlsConfig(serverName: 'test.invalid', verifyPeer: trust),
        DtlsConfig(
          selectCredentials: (_) {
            selections++;
            return server;
          },
        ),
        mutate: (type, body) {
          if (type != 1) return;
          final hello = Reader(body)
            ..take(34)
            ..vector8();
          final cookie = hello.vector8();
          if (cookie.isNotEmpty) cookie[0] ^= 1;
        },
      );
      await pair.reject(atClient: false, reason: 'cookie');
      expect(selections, 0);
    },
  );

  for (final match in [false, true]) {
    test(
      'SRTP selects one profile and ${match ? "echoes" : "declines"} the MKI',
      () async {
        const mki = [8, 9, 10];
        final pair = _Pair(
          DtlsConfig(
            verifyPeer: trust,
            srtpProfiles: [1, 7],
            srtpMasterKeyIdentifier: mki,
          ),
          DtlsConfig(
            credentials: server,
            srtpProfiles: [7, 1],
            srtpMasterKeyIdentifier: match ? mki : [9],
          ),
        );
        await pair.succeed();
        expect(pair.client.selectedSrtpProfile, 7);
        expect(pair.server.selectedSrtpProfile, 7);
        expect(
          pair.client.remoteSrtpMasterKeyIdentifier,
          match ? mki : isEmpty,
        );
        expect(pair.server.remoteSrtpMasterKeyIdentifier, mki);
      },
    );
  }

  for (final atClient in [false, true]) {
    const disabled = DtlsExtendedMasterSecret.disable;
    const required = DtlsExtendedMasterSecret.require;
    test(
      'required EMS cannot be downgraded on the ${atClient ? "client" : "server"}',
      () async {
        final pair = _Pair(
          DtlsConfig(
            verifyPeer: trust,
            extendedMasterSecret: atClient ? required : disabled,
          ),
          DtlsConfig(
            credentials: server,
            extendedMasterSecret: atClient ? disabled : required,
          ),
        );
        await pair.reject(atClient: atClient, reason: 'master secret');
      },
    );
    test(
      'DTLS 1.0 cannot replace the ${atClient ? "ServerHello" : "ClientHello"} version',
      () async {
        final pair = _Pair(
          DtlsConfig(verifyPeer: trust),
          DtlsConfig(credentials: server),
          mutate: (type, body) {
            if (type == (atClient ? 2 : 1)) body[1] = 0xff;
          },
        );
        await pair.reject(atClient: atClient, reason: 'DTLS 1.2');
      },
    );
  }

  for (final (name, reason, edit)
      in <(String, String, void Function(int, Uint8List))>[
        (
          'unoffered cipher suite',
          'ServerHello',
          (type, body) {
            if (type == 2) body[36 + body[34]] = 0x2f;
          },
        ),
        (
          'unoffered ALPN selection',
          'ALPN',
          (type, body) {
            if (type == 2) _serverExtension(body, 16)[3] ^= 1;
          },
        ),
        (
          'incorrect MKI',
          'SRTP',
          (type, body) {
            if (type == 2) _serverExtension(body, 14)[5] ^= 1;
          },
        ),
        (
          'unadvertised curve',
          'group',
          (type, body) {
            if (type == 12) body[2] = 23;
          },
        ),
        (
          'unadvertised signature',
          'signature scheme',
          (type, body) {
            if (type == 12) body[4 + body[3]] = 5;
          },
        ),
      ]) {
    test('client rejects $name before key confirmation', () async {
      final pair = _Pair(
        DtlsConfig(
          verifyPeer: trust,
          cipherSuites: [DtlsCipherSuite.ecdheEcdsaAes128GcmSha256],
          signatureSchemes: [0x0403],
          curves: [29],
          supportedProtocols: ['data'],
          srtpProfiles: [7],
          srtpMasterKeyIdentifier: [4],
        ),
        DtlsConfig(
          credentials: server,
          supportedProtocols: ['data'],
          srtpProfiles: [7],
          srtpMasterKeyIdentifier: [4],
        ),
        mutate: edit,
      );
      await pair.reject(atClient: true, reason: reason);
    });
  }

  for (final suite in [
    DtlsCipherSuite.pskAes128GcmSha256,
    DtlsCipherSuite.ecdhePskAes128CbcSha256,
  ]) {
    test('${suite.name} separates identity from hint', () async {
      final secret = Uint8List.fromList(List.generate(32, (i) => i));
      final hints = <Uint8List>[];
      final pair = _Pair(
        DtlsConfig(
          cipherSuites: [suite],
          pskIdentity: [2],
          psk: (hint) {
            hints.add(hint);
            return secret;
          },
        ),
        DtlsConfig(
          cipherSuites: [suite],
          pskIdentity: [3],
          psk: (identity) {
            hints.add(identity);
            return secret;
          },
        ),
      );
      await pair.succeed();
      expect(hints, [
        [3],
        [2],
      ]);
      expect(pair.client.peerIdentity, [3]);
      expect(pair.server.peerIdentity, [2]);
      expect(secret[31], 31);
      expect(pair.client.peerCertificates, isEmpty);
    });
  }

  for (final empty in [false, true]) {
    test(
      'unknown PSK identity fails closed on ${empty ? "empty key" : "lookup failure"}',
      () async {
        const suite = DtlsCipherSuite.pskAes128GcmSha256;
        final pair = _Pair(
          DtlsConfig(
            cipherSuites: [suite],
            pskIdentity: [6],
            psk: (_) => Uint8List(16),
          ),
          DtlsConfig(
            cipherSuites: [suite],
            psk: (id) {
              if (empty) return Uint8List(0);
              throw const HandshakeException('Unknown PSK identity');
            },
          ),
        );
        await pair.reject(atClient: false, reason: 'PSK');
      },
    );
  }
}
