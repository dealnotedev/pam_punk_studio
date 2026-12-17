import 'dart:typed_data';

import 'package:pam_punk_webrtc/dtls.dart';
import 'package:pam_punk_webrtc/src/dtls/certificate_reader.dart';
import 'package:test/test.dart';

import 'support/dtls_credentials.dart';
import 'support/dtls_pki.dart';

DtlsTrustStore _trust({DateTime? now, Uint8List? root}) => DtlsTrustStore(
  roots: [root ?? TestPki.rootCa],
  clock: () => now ?? DateTime.utc(2030),
);

List<Uint8List> _chain({Uint8List? leaf, Uint8List? issuer}) => [
  leaf ?? TestPki.serverLeaf,
  issuer ?? TestPki.intermediateCa,
];

Uint8List _changed(Uint8List der) => der..[der.length - 1] ^= 1;

void main() {
  final trust = _trust();
  const host = 'clip.test';

  test(
    'ordered chain with omitted or byte-identical explicit trust anchor',
    () {
      expect(trust.verifyServer(host, _chain()), isTrue);
      expect(trust.verifyServer(host, [..._chain(), TestPki.rootCa]), isTrue);
      expect(trust.verifyServer(host, [TestPki.directLeaf]), isTrue);
      expect(trust.verifyClient('', [TestPki.directLeaf]), isTrue);
      final root = TestPki.rootCa;
      final copied = _trust(root: root);
      _changed(root);
      expect(copied.verifyServer(host, _chain()), isTrue);
    },
  );

  test(
    'server verifies exact DNS, single-label wildcard and binary IP SANs',
    () {
      for (final name in [
        'CLIP.TEST.',
        'upload.clip.test',
        '127.0.0.1',
        '2001:0db8:0:0::1',
      ]) {
        expect(trust.verifyServer(name, _chain()), isTrue, reason: name);
      }
      for (final name in [
        '',
        'cn-only.test',
        'badclip.test',
        'two.parts.clip.test',
        '*.clip.test',
        '.clip.test',
        'a..clip.test',
        '-a.clip.test',
        'a-.clip.test',
        '127.0.0.2',
        '127.0.0.1\u0000.test',
        '127.0.0.1 ',
        '2001:db8::2',
        '2001:db8::1%5',
        'clip.test:443',
        'a\u0000.clip.test',
        'π.clip.test',
        'clip.test..',
      ]) {
        expect(trust.verifyServer(name, _chain()), isFalse, reason: name);
      }
    },
  );

  test('client and server EKUs are independent and CAs may restrict them', () {
    expect(trust.verifyClient(host, _chain(leaf: TestPki.clientLeaf)), isTrue);
    expect(trust.verifyServer(host, _chain(leaf: TestPki.clientLeaf)), isFalse);
    expect(trust.verifyClient(host, _chain()), isFalse);
    expect(
      trust.verifyServer(host, _chain(issuer: TestPki.constrainedCa)),
      isFalse,
    );
    expect(
      trust.verifyClient(
        host,
        _chain(issuer: TestPki.constrainedCa, leaf: TestPki.clientLeaf),
      ),
      isTrue,
    );
  });

  test('path length counts intermediate authorities only', () {
    final shallow = _trust(root: TestPki.shallowCa);
    expect(shallow.verifyServer(host, [TestPki.directLeaf]), isTrue);
    expect(shallow.verifyServer(host, _chain()), isFalse);
    expect(shallow.verifyServer(host, [..._chain(), TestPki.rootCa]), isFalse);
  });

  test(
    'missing, oversized, cyclic or reordered paths and root substitutions fail',
    () {
      for (final chain in <List<Uint8List>>[
        [],
        [TestPki.rootCa],
        [TestPki.serverLeaf],
        [TestPki.intermediateCa, TestPki.serverLeaf],
        [TestPki.intermediateCa],
        [..._chain(), TestPki.intermediateCa],
        [..._chain(), TestPki.shallowCa],
        [..._chain(), _changed(TestPki.rootCa)],
        [Uint8List(8193)],
        List.filled(9, TestPki.directLeaf),
        _chain(issuer: TestPki.substituteCa),
        _chain(issuer: _changed(TestPki.intermediateCa)),
        _chain(leaf: _changed(TestPki.serverLeaf)),
      ]) {
        expect(trust.verifyServer(host, chain), isFalse);
      }
    },
  );

  test(
    'CA flag, key usage, mandatory EKU and unsupported constraints fail closed',
    () {
      for (final issuer in [TestPki.notCa, TestPki.wrongUsageCa]) {
        expect(trust.verifyServer(host, _chain(issuer: issuer)), isFalse);
      }
      for (final leaf in [
        TestPki.noEkuLeaf,
        TestPki.wrongUsageLeaf,
        TestPki.unknownCriticalLeaf,
        TestPki.constrainedLeaf,
      ]) {
        expect(trust.verifyServer(host, _chain(leaf: leaf)), isFalse);
      }
    },
  );

  test('UTC and GeneralizedTime boundaries are inclusive', () {
    for (final year in [2025, 2030, 2051]) {
      expect(
        _trust(now: DateTime.utc(year)).verifyServer(host, _chain()),
        isTrue,
      );
    }
    for (final time in [
      DateTime.utc(2024, 12, 31, 23, 59, 59),
      DateTime.utc(2051, 1, 1, 0, 0, 1),
    ]) {
      expect(_trust(now: time).verifyServer(host, _chain()), isFalse);
    }
  });

  test('roots must be explicit, authorized, self-signed and unambiguous', () {
    expect(() => DtlsTrustStore(roots: []), throwsArgumentError);
    for (final roots in [
      [TestPki.rootCa, TestPki.shallowCa],
      [TestPki.intermediateCa],
      [TestPki.serverLeaf],
      [_changed(TestPki.rootCa)],
      [DtlsIdentity().certificate],
    ]) {
      expect(() => DtlsTrustStore(roots: roots), throwsFormatException);
    }
  });

  test('issuer signature scheme covers each advertised TLS algorithm', () {
    final schemes = [
      TestPki.rootCa,
      TestPki.shallowCa,
      TestPki.wrongUsageCa,
      TestPki.directLeaf,
      testRsaPssLeaf(),
      TestPki.intermediateCa,
      TestPki.clientLeaf,
      TestPki.serverLeaf,
      TestPki.wrongUsageLeaf,
      testEd25519Credentials().chain.first,
    ].map(DtlsCredentials.certificateSignatureScheme);
    expect(schemes, unorderedEquals(DtlsCredentials.supportedSchemes));
  });

  test('both PSS identifiers must agree and declare digest-length salt', () {
    for (final editBoth in [false, true]) {
      final cert = TestPki.intermediateCa;
      final sequence = DtlsDer.sequence(cert);
      final tbs = DtlsDer(sequence.read(0x30))
        ..read(0xa0)
        ..read(2);
      final a = tbs.read(0x30), b = sequence.read(0x30);
      expect(a.last, 64);
      a[a.length - 1] = 20;
      if (editBoth) b[b.length - 1] = 20;
      expect(
        () => DtlsCredentials.certificateSignatureScheme(cert),
        throwsFormatException,
      );
    }
  });

  test(
    'mutually authenticated DTLS uses the ordered chain on each side',
    () async {
      DtlsCredentials credentials(Uint8List leaf, DtlsCredentials keys) =>
          DtlsCredentials(
            chain: _chain(leaf: leaf),
            signatureSchemes: keys.signatureSchemes,
            sign: keys.sign,
          );
      late final DtlsConnection server, client;
      final requests = <DtlsCertificateRequest>[];
      server = DtlsConnection(
        isClient: false,
        config: DtlsConfig(
          credentials: credentials(TestPki.serverLeaf, testP521Credentials()),
          clientAuth: DtlsClientAuth.require,
          certificateAuthorities: trust.certificateAuthorities,
          certificateSignatureSchemes: [0x0403, 0x0806],
          verifyPeer: trust.verifyClient,
          mtu: 550,
        ),
        transmit: (bytes) => client.receive(bytes),
      );
      client = DtlsConnection(
        isClient: true,
        config: DtlsConfig(
          serverName: host,
          certificateSignatureSchemes: [0x0503, 0x0806],
          selectClientCredentials: (request) {
            requests.add(request);
            return credentials(TestPki.clientLeaf, testEd25519Credentials());
          },
          verifyPeer: trust.verifyServer,
          mtu: 550,
        ),
        transmit: (bytes) => server.receive(bytes),
      );
      addTearDown(server.close);
      addTearDown(client.close);
      client.start();
      await Future.wait([client.connected, server.connected]);
      final request = requests.single;
      expect(request.types, contains(64));
      expect(request.signatureSchemes, contains(0x0807));
      expect(request.authorities, trust.certificateAuthorities);
      expect(request.authorities.single.first, 0x30);
      expect(() => request.authorities.single[0] = 0, throwsUnsupportedError);
      expect(server.peerCertificates, _chain(leaf: TestPki.clientLeaf));
      expect(client.peerCertificates, _chain());
    },
  );
}
