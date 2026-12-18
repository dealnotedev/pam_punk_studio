// Portions ported from pion/dtls v3.1.16, crypto.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'credentials.dart';

int _certificateSignature(DtlsDer algorithm) {
  final oid = algorithm.read(6);
  final int scheme;
  switch (oid) {
    case [0x2b, 0x65, 0x70]:
      scheme = 0x0807;
    case [0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, final hash]
        when hash >= 2 && hash <= 4:
      scheme = ((hash + 2) << 8) | 3;
    case [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, final hash]
        when hash >= 11 && hash <= 13:
      _optionalNull(algorithm);
      scheme = ((hash - 7) << 8) | 1;
    case [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 10]:
      // RSASSA-PSS-params defaults to SHA-1 and a 20-byte salt. TLS
      // requires an explicit SHA-2 hash, matching MGF1 and salt length.
      final params = DtlsDer(algorithm.read(0x30));
      final hash = _pssHash(DtlsDer.sequence(params.read(0xa0)));
      final mgf = DtlsDer.sequence(params.read(0xa1));
      if (!dtlsEqual(mgf.read(6), const [
            0x2a,
            0x86,
            0x48,
            0x86,
            0xf7,
            0x0d,
            1,
            1,
            8,
          ]) ||
          _pssHash(DtlsDer(mgf.read(0x30))) != hash) {
        throw const FormatException('Unsupported RSA-PSS mask generation');
      }
      mgf.finish();
      final salt = DtlsDer(params.read(0xa2));
      if (salt.integer(1).toInt() != const [32, 48, 64][hash - 1]) {
        throw const FormatException('Invalid RSA-PSS salt length');
      }
      salt.finish();
      params.finish(); // Only the default trailer field is supported.
      scheme = 0x0803 + hash;
    default:
      throw const FormatException('Unsupported X.509 signature scheme');
  }
  algorithm.finish();
  return scheme;
}

void _optionalNull(DtlsDer algorithm) {
  if (algorithm.has(5) && algorithm.read(5).isNotEmpty) {
    throw const FormatException('Invalid X.509 algorithm parameters');
  }
}

int _pssHash(DtlsDer algorithm) {
  final oid = algorithm.read(6);
  _optionalNull(algorithm);
  algorithm.finish();
  return switch (oid) {
    [0x60, 0x86, 0x48, 1, 0x65, 3, 4, 2, final hash]
        when hash >= 1 && hash <= 3 =>
      hash,
    _ => throw const FormatException('Unsupported RSA-PSS hash'),
  };
}

final class _CertificateKey {
  _CertificateKey._(this.key, this.schemes);

  final Object key;
  final List<int> schemes;
  int get type => key is RSAPublicKey ? 1 : 64;

  factory _CertificateKey(Uint8List leaf) {
    if (leaf.length > DtlsCredentials.maxCertificateSize) {
      throw const FormatException('DTLS certificate too large');
    }
    final certificate = DtlsDer.sequence(leaf);
    final tbs = DtlsDer(certificate.read(0x30));
    final algorithm = certificate.read(0x30);
    certificate.bits();
    certificate.finish();

    var version = 0;
    if (tbs.has(0xa0)) {
      final explicitVersion = DtlsDer(tbs.read(0xa0));
      version = explicitVersion.integer(1).toInt();
      explicitVersion.finish();
      if (version > 2) throw const FormatException('Unsupported X.509 version');
    }
    tbs.integer(20, allowZero: true); // Serial
    if (algorithm.isEmpty || !dtlsEqual(tbs.read(0x30), algorithm)) {
      throw const FormatException('Inconsistent X.509 signature algorithm');
    }
    tbs.read(0x30); // Issuer
    tbs.read(0x30); // Validity
    tbs.read(0x30); // Subject
    final spki = DtlsDer(tbs.read(0x30));
    if (version > 0 && tbs.has(0x81)) tbs.read(0x81);
    if (version > 0 && tbs.has(0x82)) tbs.read(0x82);
    if (version == 2 && tbs.has(0xa3)) tbs.read(0xa3);
    tbs.finish();

    final identifier = DtlsDer(spki.read(0x30));
    final oid = identifier.read(6);
    final publicKey = spki.bits();
    spki.finish();

    if (dtlsEqual(oid, const [0x2b, 0x65, 0x70])) {
      // Ed25519
      identifier.finish(); // RFC 8410 requires absent parameters.
      _checkEdKey(publicKey);
      return _CertificateKey._(publicKey, const [0x0807]);
    }
    if (dtlsEqual(oid, const [0x2a, 0x86, 0x48, 0xce, 0x3d, 2, 1])) {
      final curve = identifier.read(6);
      identifier.finish();
      final domain = switch (curve) {
        [0x2b, 0x81, 4, 0, 0x21] => ECCurve_secp224r1(),
        [0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7] => ECCurve_secp256r1(),
        [0x2b, 0x81, 4, 0, 0x22] => ECCurve_secp384r1(),
        [0x2b, 0x81, 4, 0, 0x23] => ECCurve_secp521r1(),
        _ => throw const FormatException('Unsupported EC certificate curve'),
      };
      return _CertificateKey._(decodeDtlsPoint(domain, publicKey), const [
        0x0403,
        0x0503,
        0x0603,
      ]);
    }
    // Only rsaEncryption (RSAE) keys support Pion's PSS_RSAE schemes.
    if (dtlsEqual(oid, const [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 1])) {
      if (identifier.read(5).isNotEmpty) {
        throw const FormatException('Expected RSA NULL parameters');
      }
      identifier.finish();
      final rsa = DtlsDer.sequence(publicKey);
      final modulus = rsa.integer(1025);
      final exponent = rsa.integer(4);
      rsa.finish();
      if (modulus.bitLength < 1024 ||
          modulus.bitLength > 8192 ||
          modulus.isEven ||
          exponent.isEven ||
          exponent < BigInt.from(3)) {
        throw const FormatException('Unsupported RSA public key');
      }
      // PSS requires at least 2*hLen+2 bytes at saltLength == hLen.
      return _CertificateKey._(
        RSAPublicKey(modulus, exponent),
        List.unmodifiable([
          0x0804,
          0x0805,
          if (modulus.bitLength >= 1034) 0x0806,
          0x0401,
          0x0501,
          0x0601,
        ]),
      );
    }
    throw const FormatException('Unsupported certificate public key algorithm');
  }
}
