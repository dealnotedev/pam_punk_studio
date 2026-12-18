import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/dtls/certificate_reader.dart';
import 'package:pam_punk_webrtc/src/dtls/credentials.dart';
import 'package:pam_punk_webrtc/src/dtls/identity.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

import 'support/dtls_credentials.dart';

Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

final _message = Uint8List.fromList(List.generate(1537, (i) => i & 255));

DtlsDer _spki(Uint8List leaf) {
  final tbs = DtlsDer(DtlsDer.sequence(leaf).read(0x30));
  tbs.read(0xa0);
  tbs.read(2);
  for (var i = 0; i < 4; i++) {
    tbs.read(0x30);
  }
  return DtlsDer(tbs.read(0x30));
}

void _check(DtlsCredentials identity) {
  final leaf = identity.chain.first;
  final schemes = identity.signatureSchemes;
  expect(DtlsCredentials.peerCertificateType(leaf), identity.certificateType);
  expect(DtlsCredentials.peerSignatureSchemes(leaf), schemes);
  for (final scheme in schemes) {
    final signature = identity.sign(scheme, _message);
    DtlsCredentials.verify(leaf, scheme, _message, signature);
    final tampered = Uint8List.fromList(signature)..[0] ^= 1;
    for (final invalid in [
      tampered,
      signature.sublist(1),
      Uint8List(signature.length),
    ]) {
      expect(
        () => DtlsCredentials.verify(leaf, scheme, _message, invalid),
        throwsFormatException,
      );
    }
    expect(
      () =>
          DtlsCredentials.verify(leaf, scheme, _message.sublist(1), signature),
      throwsFormatException,
    );
    for (final other in DtlsCredentials.supportedSchemes.where(
      (s) => s != scheme,
    )) {
      expect(
        () => DtlsCredentials.verify(leaf, other, _message, signature),
        throwsFormatException,
      );
    }
  }
}

void main() {
  for (final (leaf, scheme) in [
    (testP384Credentials().chain.first, 0x0503),
    (testP521Credentials().chain.first, 0x0603),
    (testEd25519Credentials().chain.first, 0x0807),
    (testRsaCredentials().chain.first, 0x0401),
    (testRsaPssLeaf(), 0x0805),
  ]) {
    test(
      'OpenSSL signature over TBSCertificate for 0x${scheme.toRadixString(16)}',
      () {
        expect(DtlsCredentials.certificateSignatureScheme(leaf), scheme);
        final envelope = DtlsDer.sequence(leaf);
        final tbs = envelope.read(0x30, encoded: true);
        envelope.read(0x30);
        final signature = envelope.bits();
        envelope.finish();
        DtlsCredentials.verify(leaf, scheme, tbs, signature);
        final modified = Uint8List.fromList(signature)
          ..[signature.length - 1] ^= 1;
        expect(
          () => DtlsCredentials.verify(leaf, scheme, tbs, modified),
          throwsFormatException,
        );
      },
    );
  }

  test('P-256 WebRTC identity negotiates all Pion DTLS 1.2 ECDSA hashes', () {
    final old = DtlsIdentity();
    final credentials = DtlsCredentials.selfSigned(old);
    expect(credentials.chain.single, old.certificate);
    expect(credentials.signatureSchemes, [0x0403, 0x0503, 0x0603]);
    expect(credentials.certificateType, 64);
    expect(credentials.sign(0x0403, _message), old.sign(_message));
    expect(() => old.sign(_message, scheme: 0x0401), throwsFormatException);
    _check(credentials);
  });

  for (final (credentials, domain) in [
    (testP384Credentials(), ECCurve_secp384r1()),
    (testP521Credentials(), ECCurve_secp521r1()),
  ]) {
    test(
      'ECDSA ${domain.domainName} uses the leaf curve and negotiated hash',
      () {
        _check(credentials);
        expect(
          () => DtlsCredentials.ecdsa(
            chain: credentials.chain,
            privateKey: ECPrivateKey(BigInt.two, domain),
          ),
          throwsArgumentError,
        );
      },
    );
  }

  test('RSAE supports PSS with digest-sized salt and PKCS#1 v1.5', () {
    final identity = testRsaCredentials();
    expect(identity.signatureSchemes, [
      0x0804,
      0x0805,
      0x0806,
      0x0401,
      0x0501,
      0x0601,
    ]);
    expect(identity.certificateType, 1);
    _check(identity);
    final a = identity.sign(0x0804, _message);
    expect(identity.sign(0x0804, _message), isNot(a));
    expect(() => identity.sign(0x0809, _message), throwsFormatException);
    expect(() => identity.sign(0x0201, _message), throwsFormatException);
    final envelope = DtlsDer.sequence(identity.chain.first);
    final tbs = envelope.read(0x30, encoded: true);
    envelope.read(0x30);
    expect(identity.sign(0x0401, tbs), envelope.bits());
  });

  test(
    'RSA-PSS enforces RSAE SPKI, canonical signature width and salt length',
    () {
      final identity = testRsaCredentials();
      final leaf = Uint8List.fromList(identity.chain.single);
      final signature = identity.sign(0x0804, _message);
      final key = PrivateKeyParameter<RSAPrivateKey>(testRsaPrivateKey());
      final signer = PSSSigner(RSAEngine(), SHA256Digest(), SHA256Digest())
        ..init(true, ParametersWithSalt(key, Uint8List(16)));
      for (final invalid in [
        signer.generateSignature(_message).bytes,
        Uint8List.fromList([0, ...signature]),
        Uint8List(256)..fillRange(0, 256, 255),
      ]) {
        expect(
          () => DtlsCredentials.verify(leaf, 0x0804, _message, invalid),
          throwsFormatException,
        );
      }
      final oid = DtlsDer(_spki(leaf).read(0x30)).read(6);
      oid[oid.length - 1] = 10; // id-RSASSA-PSS is not an RSAE key.
      expect(
        () => DtlsCredentials.verify(leaf, 0x0804, _message, signature),
        throwsFormatException,
      );
    },
  );

  test('ECDSA rejects trailing DER fields and zero integers', () {
    final identity = testP384Credentials();
    final signature = identity.sign(0x0503, _message);
    for (final invalid in [
      Uint8List.fromList([...signature, 0]),
      Uint8List.fromList([...signature, 5, 0])..[1] += 2,
      _hex('3006020100020101'),
      _hex('300702020001020101'),
      _hex('3006020101020180'),
    ]) {
      expect(
        () => DtlsCredentials.verify(
          identity.chain.single,
          0x0503,
          _message,
          invalid,
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'RFC 8032 Ed25519 test 1 signs the raw message, including empty input',
    () {
      final identity = testEd25519Credentials();
      final leaf = Uint8List.fromList(identity.chain.single);
      expect(identity.signatureSchemes, [0x0807]);
      expect(identity.certificateType, 64);
      _check(identity);
      final signature = identity.sign(0x0807, Uint8List(0));
      expect(
        signature,
        _hex(
          'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155'
          '5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b',
        ),
      );
      expect(
        () => DtlsCredentials.ed25519(chain: [leaf], seed: Uint8List(32)),
        throwsArgumentError,
      );
    },
  );

  test('Ed25519 rejects noncanonical S and low-order public keys', () {
    final identity = testEd25519Credentials();
    final leaf = Uint8List.fromList(identity.chain.single);
    final signature = identity.sign(0x0807, _message);
    final order = _hex(
      'edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010',
    );
    var carry = 0;
    for (var i = 0; i < 32; i++) {
      final sum = order[i] + signature[32 + i] + carry;
      signature[32 + i] = sum & 255;
      carry = sum >> 8;
    }
    expect(
      () => DtlsCredentials.verify(leaf, 0x0807, _message, signature),
      throwsFormatException,
    );

    final spki = _spki(leaf)..read(0x30);
    final public = spki.bits();
    public.setAll(0, Uint8List(32)..[0] = 1);
    final invalid = Uint8List(64)..[0] = 1;
    expect(
      () => DtlsCredentials.verify(leaf, 0x0807, _message, invalid),
      throwsFormatException,
    );
    for (final y in [
      '26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05',
      'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a',
      'edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
    ]) {
      public.setAll(0, _hex(y));
      expect(
        () => DtlsCredentials.peerCertificateType(leaf),
        throwsFormatException,
      );
    }
  });

  test('external signer is bound to immutable leaf, scheme and transcript', () {
    final identity = DtlsIdentity();
    final copy = Uint8List.fromList(identity.certificate);
    final credentials = DtlsCredentials(
      chain: [copy, testRsaCredentials().chain.first],
      signatureSchemes: [0x0503],
      sign: (scheme, data) => identity.sign(data, scheme: scheme),
    );
    copy[0] ^= 1;
    expect(credentials.chain.first, identity.certificate);
    expect(() => credentials.chain.first[0] ^= 1, throwsUnsupportedError);
    expect(() => credentials.chain.clear(), throwsUnsupportedError);
    expect(
      () => credentials.signatureSchemes.add(0x0403),
      throwsUnsupportedError,
    );
    expect(() => credentials.sign(0x0403, _message), throwsFormatException);
    final sig = credentials.sign(0x0503, _message);
    DtlsCredentials.verify(identity.certificate, 0x0503, _message, sig);
    final invalid = DtlsCredentials(
      chain: [identity.certificate],
      signatureSchemes: [0x0503],
      sign: (_, data) => identity.sign(data),
    );
    expect(() => invalid.sign(0x0503, _message), throwsFormatException);
  });

  test('DER and certificate chain limits fail closed', () {
    final leaf = testRsaCredentials().chain.first;
    for (var i = 0; i < leaf.length; i++) {
      expect(
        () => DtlsCredentials.peerCertificateType(leaf.sublist(0, i)),
        throwsFormatException,
      );
    }
    expect(
      () =>
          DtlsCredentials.peerCertificateType(Uint8List.fromList([...leaf, 1])),
      throwsFormatException,
    );
    for (final chain in <List<Uint8List>>[
      [],
      [Uint8List(8193)],
      List.filled(9, leaf),
    ]) {
      expect(
        () => DtlsCredentials(
          chain: chain,
          signatureSchemes: [0x0401],
          sign: (_, data) => data,
        ),
        throwsArgumentError,
      );
    }
    for (final schemes in <List<int>>[
      [],
      [0x0401, 0x0401],
      [0x0403],
      [0x0807],
      [0x0809],
    ]) {
      expect(
        () => DtlsCredentials(
          chain: [leaf],
          signatureSchemes: schemes,
          sign: (_, data) => data,
        ),
        throwsArgumentError,
      );
    }
  });
}
