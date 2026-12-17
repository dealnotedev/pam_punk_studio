import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import 'certificate_reader.dart';
import 'curve_tools.dart';
import 'curves.dart';

final _p256 = ECCurve_secp256r1();

AsymmetricKeyPair<ECPublicKey, ECPrivateKey> _keyPair() {
  final random = dtlsFortuna();
  final generator = ECKeyGenerator()
    ..init(ParametersWithRandom(ECKeyGeneratorParameters(_p256), random));
  return generator.generateKeyPair();
}

/// One ECDHE key pair per handshake, separate from the signing identity.
final class EphemeralKey {
  final _keys = DtlsKeyExchange(DtlsKeyExchange.p256);

  Uint8List get publicKey => _keys.publicKey;

  Uint8List sharedSecret(Uint8List peerKey) => _keys.sharedSecret(peerKey);
}

/// A session-local, self-signed ECDSA identity for the Pion DTLS profile.
final class DtlsIdentity {
  final _keys = _keyPair();
  late final Uint8List certificate = _certificate().asUnmodifiableView();
  late final String fingerprint = sha256
      .convert(certificate)
      .bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join(':')
      .toUpperCase();

  /// Signs the original input with ECDSA and RFC 6979 nonces.
  Uint8List sign(Uint8List message, {int scheme = 0x0403}) =>
      dtlsSignEcdsa(_keys.privateKey, scheme, message);

  Uint8List _certificate() {
    final now = DateTime.now().toUtc();
    final name = _sequence([
      ASN1Set(
        elements: [
          _sequence([
            ASN1ObjectIdentifier([2, 5, 4, 3]),
            ASN1PrintableString(stringValue: 'WebRTC'),
          ]),
        ],
      ),
    ]);
    final tbs = _sequence([
      _version(),
      ASN1Integer(dtlsUnsigned(dtlsRandom(16)) + BigInt.one),
      _signatureAlgorithm(),
      name,
      _sequence([
        _time(now.subtract(const Duration(days: 1))),
        _time(now.add(const Duration(days: 1))),
      ]),
      name,
      _sequence([
        _keyAlgorithm(),
        ASN1BitString(stringValues: _keys.publicKey.Q!.getEncoded(false)),
      ]),
    ]);
    return _sequence([
      tbs,
      _signatureAlgorithm(),
      ASN1BitString(stringValues: sign(tbs.encode())),
    ]).encode();
  }

  /// Pins the leaf DER to the SHA-256 digest from signaling, then verifies
  /// CertificateVerify over the raw DTLS transcript through ClientKeyExchange.
  /// The SDP fingerprint is the trust anchor. No CA path or hostname is used.
  static void verifyPeer({
    required Uint8List certificate,
    required Uint8List fingerprint,
    required Uint8List message,
    required Uint8List signature,
    bool selfSigned = true,
  }) {
    if (certificate.length > 8192 ||
        !dtlsEqual(sha256.convert(certificate).bytes, fingerprint)) {
      throw const FormatException('DTLS certificate fingerprint mismatch');
    }
    final leaf = DtlsDer.sequence(certificate);
    final signed = leaf.read(ASN1Tags.SEQUENCE, encoded: true);
    final certificateAlgorithm = leaf.read(ASN1Tags.SEQUENCE, encoded: true);
    if (selfSigned &&
        !dtlsEqual(certificateAlgorithm, _signatureAlgorithm().encode())) {
      throw const FormatException('Unsupported self-signature algorithm');
    }
    final selfSignature = leaf.bits();
    leaf.finish();

    final tbs = DtlsDer.sequence(signed);
    if (!dtlsEqual(tbs.read(0xa0, encoded: true), _version().encode())) {
      throw const FormatException('Expected a v3 certificate');
    }
    tbs.integer(20); // Serial number
    if (!dtlsEqual(
      tbs.read(ASN1Tags.SEQUENCE, encoded: true),
      certificateAlgorithm,
    )) {
      throw const FormatException('Mismatched certificate algorithms');
    }
    tbs.read(ASN1Tags.SEQUENCE); // Issuer
    tbs.read(ASN1Tags.SEQUENCE); // Validity
    tbs.read(ASN1Tags.SEQUENCE); // Subject
    final spki = DtlsDer(tbs.read(ASN1Tags.SEQUENCE));
    if (!dtlsEqual(spki.read(0x30, encoded: true), _keyAlgorithm().encode())) {
      throw const FormatException('Expected a P-256 certificate');
    }
    final public = decodeDtlsPoint(_p256, spki.bits());
    spki.finish();
    if (!tbs.done) tbs.read(0xa3); // Optional v3 extensions
    tbs.finish();

    // A CA-issued server leaf is authenticated by the configured pin or
    // certificate verifier. Its issuer's signature is not a self-signature.
    if (selfSigned) _verify(public, signed, selfSignature);
    _verify(public, message, signature);
  }

  static void _verify(ECPublicKey key, Uint8List message, Uint8List signature) {
    final der = DtlsDer.sequence(signature);
    final sig = ECSignature(der.integer(33), der.integer(33));
    der.finish();
    final verifier = ECDSASigner(SHA256Digest())
      ..init(false, PublicKeyParameter(key));
    if (!verifier.verifySignature(message, sig)) {
      throw const FormatException('Invalid ECDSA signature');
    }
  }
}

ASN1Sequence _sequence(List<ASN1Object> fields) =>
    ASN1Sequence(elements: fields);
ASN1Sequence _version() =>
    ASN1Sequence(tag: 0xa0, elements: [ASN1Integer(BigInt.two)]);
ASN1Sequence _signatureAlgorithm() => _sequence([
  ASN1ObjectIdentifier([1, 2, 840, 10045, 4, 3, 2]), // ecdsa-with-SHA256
]);
ASN1Sequence _keyAlgorithm() => _sequence([
  ASN1ObjectIdentifier([1, 2, 840, 10045, 2, 1]), // id-ecPublicKey
  ASN1ObjectIdentifier([1, 2, 840, 10045, 3, 1, 7]), // prime256v1
]);

ASN1Object _time(DateTime utc) {
  if (utc.year < 2050) return ASN1UtcTime(utc);
  final digits = utc
      .toIso8601String()
      .split('.')
      .first
      .replaceAll(RegExp(r'\D'), '');
  return ASN1Object(tag: ASN1Tags.GENERALIZED_TIME)
    ..valueBytes = Uint8List.fromList('${digits}Z'.codeUnits);
}
