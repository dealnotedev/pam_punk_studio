import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

final _p256 = ECCurve_secp256r1();

Uint8List _randomBytes(int count) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(count, (_) => random.nextInt(256)));
}

AsymmetricKeyPair<ECPublicKey, ECPrivateKey> _keyPair() {
  final random = FortunaRandom()..seed(KeyParameter(_randomBytes(32)));
  final generator = ECKeyGenerator()
    ..init(ParametersWithRandom(ECKeyGeneratorParameters(_p256), random));
  return generator.generateKeyPair();
}

ECPublicKey _publicKey(Uint8List bytes) {
  if (bytes.length != 65 || bytes.first != 4) {
    throw const FormatException('Expected an uncompressed P-256 point');
  }
  final curve = _p256.curve;
  final ECPoint point;
  try {
    point = curve.decodePoint(bytes)!;
  } on ArgumentError {
    throw const FormatException('P-256 coordinate outside the field');
  }
  // Pointy Castle checks field bounds during decoding. RFC 8422 section
  // 5.11 also requires the curve equation before any scalar multiplication.
  final x = point.x!;
  final y = point.y!;
  if (y.square() != (x.square() + curve.a!) * x + curve.b!) {
    throw const FormatException('Point outside P-256');
  }
  return ECPublicKey(point, _p256);
}

/// One ECDHE key pair per handshake, separate from the signing identity.
final class EphemeralKey {
  final _keys = _keyPair();

  Uint8List get publicKey => _keys.publicKey.Q!.getEncoded(false);

  Uint8List sharedSecret(Uint8List peerKey) {
    final agreement = ECDHBasicAgreement()..init(_keys.privateKey);
    var x = agreement.calculateAgreement(_publicKey(peerKey));
    // The TLS premaster secret retains all leading zero bytes.
    final secret = Uint8List(32);
    for (var i = secret.length - 1; i >= 0; i--) {
      secret[i] = x.toUnsigned(8).toInt();
      x >>= 8;
    }
    return secret;
  }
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

  /// Signs the original input with ECDSA/SHA-256 and RFC 6979 nonces.
  Uint8List sign(Uint8List message) {
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(true, PrivateKeyParameter(_keys.privateKey));
    final sig = signer.generateSignature(message) as ECSignature;
    return _sequence([ASN1Integer(sig.r), ASN1Integer(sig.s)]).encode();
  }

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
      ASN1Integer(_unsigned(_randomBytes(16)) + BigInt.one),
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
        !_equal(sha256.convert(certificate).bytes, fingerprint)) {
      throw const FormatException('DTLS certificate fingerprint mismatch');
    }
    final leaf = _Der.sequence(certificate);
    final signed = leaf.read(ASN1Tags.SEQUENCE, encoded: true);
    final certificateAlgorithm = leaf.read(ASN1Tags.SEQUENCE, encoded: true);
    if (selfSigned &&
        !_equal(certificateAlgorithm, _signatureAlgorithm().encode())) {
      throw const FormatException('Unsupported self-signature algorithm');
    }
    final selfSignature = leaf.bits();
    leaf.finish();

    final tbs = _Der.sequence(signed);
    tbs.expect(_version());
    tbs.positiveInteger(20); // Serial number
    if (!_equal(
      tbs.read(ASN1Tags.SEQUENCE, encoded: true),
      certificateAlgorithm,
    )) {
      throw const FormatException('Mismatched certificate algorithms');
    }
    tbs.read(ASN1Tags.SEQUENCE); // Issuer
    tbs.read(ASN1Tags.SEQUENCE); // Validity
    tbs.read(ASN1Tags.SEQUENCE); // Subject
    final spki = _Der(tbs.read(ASN1Tags.SEQUENCE));
    spki.expect(_keyAlgorithm());
    final public = _publicKey(spki.bits());
    spki.finish();
    if (!tbs.done) tbs.read(0xa3); // Optional v3 extensions
    tbs.finish();

    // A CA-issued server leaf is authenticated by the configured pin or
    // certificate verifier. Its issuer's signature is not a self-signature.
    if (selfSigned) _verify(public, signed, selfSignature);
    _verify(public, message, signature);
  }

  static void _verify(ECPublicKey key, Uint8List message, Uint8List signature) {
    final der = _Der.sequence(signature);
    final sig = ECSignature(der.positiveInteger(33), der.positiveInteger(33));
    der.finish();
    final verifier = ECDSASigner(SHA256Digest())
      ..init(false, PublicKeyParameter(key));
    if (!verifier.verifySignature(message, sig)) {
      throw const FormatException('Invalid ECDSA signature');
    }
  }
}

BigInt _unsigned(Uint8List bytes) =>
    bytes.fold(BigInt.zero, (n, b) => (n << 8) | BigInt.from(b));

bool _equal(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var diff = 0;
  for (var i = 0; i < left.length; i++) {
    diff |= left[i] ^ right[i];
  }
  return diff == 0;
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

/// Reads the fixed-depth certificate and signature envelopes only. Opaque
/// names and extensions cannot trigger recursive parsing of untrusted input.
final class _Der {
  _Der(this.bytes);
  final Uint8List bytes;
  int _at = 0;

  factory _Der.sequence(Uint8List bytes) {
    final outer = _Der(bytes);
    final inner = outer.read(ASN1Tags.SEQUENCE);
    outer.finish();
    return _Der(inner);
  }

  bool get done => _at == bytes.length;

  void finish() {
    if (!done) throw const FormatException('Unexpected trailing DER data');
  }

  int _byte() {
    if (done) throw const FormatException('Truncated DER header');
    return bytes[_at++];
  }

  Uint8List read(int tag, {bool encoded = false}) {
    final start = _at;
    if (_byte() != tag) throw const FormatException('Unexpected DER tag');
    var length = _byte();
    if (length >= 128) {
      final count = length & 127;
      if (count != 1 && count != 2) {
        throw const FormatException('Unsupported DER length');
      }
      length = count == 1 ? _byte() : (_byte() << 8) | _byte();
      if (length < 128 || (count == 2 && length < 256)) {
        throw const FormatException('Non-minimal DER length');
      }
    }
    final value = _at;
    _at += length;
    if (_at > bytes.length) throw const FormatException('Truncated DER value');
    return Uint8List.sublistView(bytes, encoded ? start : value, _at);
  }

  void expect(ASN1Object expected) {
    if (!_equal(read(expected.tag!, encoded: true), expected.encode())) {
      throw const FormatException(
        'Unsupported certificate version or algorithm',
      );
    }
  }

  Uint8List bits() {
    final content = read(ASN1Tags.BIT_STRING);
    if (content.length < 2 || content.first != 0) {
      throw const FormatException('Invalid DER bit string');
    }
    return Uint8List.sublistView(content, 1);
  }

  BigInt positiveInteger(int maxBytes) {
    final value = read(ASN1Tags.INTEGER);
    if (value.isEmpty ||
        value.length > maxBytes ||
        value.first >= 128 ||
        (value.first == 0 && (value.length == 1 || value[1] < 128))) {
      throw const FormatException('Expected a positive DER integer');
    }
    return _unsigned(value);
  }
}
