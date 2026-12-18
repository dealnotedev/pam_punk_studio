// Portions ported from pion/dtls v3.1.16, crypto.go and pkg/crypto/signaturehash.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:pinenacl/ed25519.dart' as ed;
import 'package:pointycastle/export.dart';

import 'certificate_reader.dart';
import 'curve_tools.dart';
import 'identity.dart';

part 'credential_der.dart';
part 'credential_rsa.dart';

/// A DTLS signing identity. Certificates are DER, leaf first. The signer's
/// input is the original handshake transcript or key exchange parameters,
/// before hashing. A signer can keep its private key outside the Dart heap.
final class DtlsCredentials {
  static const maxCertificateSize = 8192;
  static const maxChainLength = 8;

  /// Pion's DTLS 1.2 preference order. The 0x08xx schemes are encoded as
  /// complete 16-bit IDs rather than a negotiated hash/signature pair.
  static const supportedSchemes = [
    0x0403,
    0x0503,
    0x0603,
    0x0807,
    0x0804,
    0x0805,
    0x0806,
    0x0401,
    0x0501,
    0x0601,
  ];

  factory DtlsCredentials({
    required List<Uint8List> chain,
    required List<int> signatureSchemes,
    required Uint8List Function(int scheme, Uint8List data) sign,
  }) {
    final certificates = _copyChain(chain);
    final public = _CertificateKey(certificates.first);
    if (signatureSchemes.isEmpty ||
        signatureSchemes.length != signatureSchemes.toSet().length ||
        !signatureSchemes.every(public.schemes.contains)) {
      throw ArgumentError('Signature schemes must match the DTLS leaf key');
    }
    return DtlsCredentials._(
      certificates,
      List.unmodifiable(signatureSchemes),
      public,
      sign,
    );
  }

  DtlsCredentials._(
    this.chain,
    this.signatureSchemes,
    this._public,
    this._sign,
  );

  /// Session-local self-signed P-256 certificate or an existing WebRTC identity.
  factory DtlsCredentials.selfSigned([DtlsIdentity? identity]) {
    final local = identity ?? DtlsIdentity();
    return DtlsCredentials(
      chain: [local.certificate],
      signatureSchemes: const [0x0403, 0x0503, 0x0603],
      sign: (scheme, data) => local.sign(data, scheme: scheme),
    );
  }

  factory DtlsCredentials.ecdsa({
    required List<Uint8List> chain,
    required ECPrivateKey privateKey,
  }) {
    final certificates = _copyChain(chain);
    final public = _CertificateKey(certificates.first);
    final key = public.key;
    final d = privateKey.d;
    if (key is! ECPublicKey ||
        d == null ||
        d <= BigInt.zero ||
        d >= key.parameters!.n ||
        privateKey.parameters?.n != key.parameters!.n ||
        key.parameters!.G * d != key.Q) {
      throw ArgumentError('ECDSA private key does not match the DTLS leaf');
    }
    final local = ECPrivateKey(d, key.parameters);
    return DtlsCredentials._(
      certificates,
      public.schemes,
      public,
      (scheme, data) => dtlsSignEcdsa(local, scheme, data),
    );
  }

  /// Standard RSA (rsaEncryption SPKI) with RSA-PSS or PKCS#1 v1.5.
  factory DtlsCredentials.rsa({
    required List<Uint8List> chain,
    required RSAPrivateKey privateKey,
  }) {
    final certificates = _copyChain(chain);
    final public = _CertificateKey(certificates.first);
    final key = public.key;
    // RFC 8017 permits d to be the inverse of e modulo lcm(p-1,q-1).
    // Pointy Castle derives the public exponent modulo (p-1)(q-1), which
    // need not produce the e carried by a valid imported certificate.
    if (key is! RSAPublicKey ||
        key.modulus != privateKey.modulus ||
        !_matchesRsaExponent(privateKey, key.publicExponent!)) {
      throw ArgumentError('RSA private key does not match the DTLS leaf');
    }
    return DtlsCredentials._(
      certificates,
      public.schemes,
      public,
      (scheme, data) => _signRsa(privateKey, scheme, data),
    );
  }

  /// RFC 8032 Ed25519 with a 32-byte seed, no prehash and no context.
  factory DtlsCredentials.ed25519({
    required List<Uint8List> chain,
    required Uint8List seed,
  }) {
    if (seed.length != 32) {
      throw ArgumentError('Expected a 32-byte Ed25519 seed');
    }
    final certificates = _copyChain(chain);
    final public = _CertificateKey(certificates.first);
    final key = public.key;
    final local = ed.SigningKey.fromSeed(seed);
    if (key is! Uint8List || !dtlsEqual(key, local.verifyKey.asTypedList)) {
      throw ArgumentError('Ed25519 private key does not match the DTLS leaf');
    }
    return DtlsCredentials._(
      certificates,
      public.schemes,
      public,
      (_, data) => local.sign(data).signature.asTypedList,
    );
  }

  static List<Uint8List> _copyChain(List<Uint8List> chain) {
    if (chain.isEmpty ||
        chain.length > maxChainLength ||
        chain.any((cert) => cert.isEmpty || cert.length > maxCertificateSize)) {
      throw ArgumentError('Invalid DTLS certificate chain length');
    }
    return List.unmodifiable([
      for (final cert in chain) Uint8List.fromList(cert).asUnmodifiableView(),
    ]);
  }

  final List<Uint8List> chain;
  final List<int> signatureSchemes;
  final _CertificateKey _public;
  final Uint8List Function(int, Uint8List) _sign;

  /// TLS client certificate type. Ed25519 uses ECDSA suites in Pion.
  int get certificateType => _public.type;

  static int peerCertificateType(Uint8List leaf) => _CertificateKey(leaf).type;

  /// TLS signature_algorithms_cert identifier for the certificate's issuer
  /// signature. This is independent of the leaf's SubjectPublicKeyInfo.
  static int certificateSignatureScheme(Uint8List der) {
    if (der.length > maxCertificateSize) {
      throw const FormatException('DTLS certificate too large');
    }
    final certificate = DtlsDer.sequence(der);
    final tbs = DtlsDer(certificate.read(0x30));
    final algorithm = certificate.read(0x30);
    certificate.bits();
    certificate.finish();
    if (tbs.has(0xa0)) tbs.read(0xa0);
    tbs.integer(20, allowZero: true);
    if (!dtlsEqual(tbs.read(0x30), algorithm)) {
      throw const FormatException('Inconsistent X.509 signature algorithm');
    }
    return _certificateSignature(DtlsDer(algorithm));
  }

  static List<int> peerSignatureSchemes(Uint8List leaf) =>
      _CertificateKey(leaf).schemes;

  Uint8List sign(int scheme, Uint8List data) {
    if (!signatureSchemes.contains(scheme)) {
      throw const FormatException(
        'Signature scheme unavailable for the local key',
      );
    }
    final signature = Uint8List.fromList(
      _sign(scheme, data.asUnmodifiableView()),
    );
    // Check the output before releasing it, including custom signer results.
    _verify(_public, scheme, data, signature);
    return signature;
  }

  /// Verifies proof of private key possession. The handshake must separately
  /// authenticate the certificate chain or verify a trusted leaf fingerprint.
  static void verify(
    Uint8List leaf,
    int scheme,
    Uint8List data,
    Uint8List signature,
  ) {
    _verify(_CertificateKey(leaf), scheme, data, signature);
  }

  static void _verify(
    _CertificateKey public,
    int scheme,
    Uint8List data,
    Uint8List signature,
  ) {
    if (!public.schemes.contains(scheme)) {
      throw const FormatException(
        'Signature scheme incompatible with certificate',
      );
    }
    final valid = switch (public.key) {
      ECPublicKey key => _verifyEc(key, scheme, data, signature),
      RSAPublicKey key => _verifyRsa(key, scheme, data, signature),
      Uint8List key => _verifyEd(key, data, signature),
      _ => false,
    };
    if (!valid) throw const FormatException('Invalid DTLS handshake signature');
  }
}

bool _verifyEc(
  ECPublicKey key,
  int scheme,
  Uint8List data,
  Uint8List signature,
) {
  final der = DtlsDer.sequence(signature);
  final width = (key.parameters!.n.bitLength + 7) ~/ 8;
  final pair = ECSignature(der.integer(width + 1), der.integer(width + 1));
  der.finish();
  final verifier = ECDSASigner(dtlsSignatureDigest(scheme))
    ..init(false, PublicKeyParameter(key));
  return verifier.verifySignature(data, pair);
}

final _order =
    (BigInt.one << 252) +
    BigInt.parse('27742317777372353535851937790883648493');
final _prime = (BigInt.one << 255) - BigInt.from(19);
// y-coordinate shared by two of the order-eight points, the others have -y.
final _orderEightY = BigInt.parse(
  '2707385501144840649318225287225658788936804267575313519463743609750303402022',
);

void _checkEdKey(Uint8List key) {
  // Reject noncanonical encodings and the eight low-order points before
  // accepting this key for a handshake or local signing callback.
  if (key.length != 32) {
    throw const FormatException('Invalid Ed25519 public key size');
  }
  final encoded = Uint8List.fromList(key.reversed.toList())..[0] &= 0x7f;
  final y = dtlsUnsigned(encoded);
  if (y <= BigInt.one ||
      y >= _prime - BigInt.one ||
      y == _orderEightY ||
      y == _prime - _orderEightY) {
    throw const FormatException('Invalid Ed25519 public key');
  }
}

bool _verifyEd(Uint8List key, Uint8List data, Uint8List signature) {
  if (signature.length != 64) return false;
  // TweetNaCl verifies the group equation but does not require S < L.
  final s = dtlsUnsigned(
    Uint8List.fromList(signature.sublist(32).reversed.toList()),
  );
  if (s >= _order) return false;
  try {
    return ed.VerifyKey(key)
        .verify(signature: ed.Signature(signature), message: data);
  } on Exception {
    return false;
  }
}
