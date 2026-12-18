// Portions ported from pion/dtls v3.1.16, pkg/crypto/elliptic.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

Uint8List dtlsRandom(int size) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(size, (_) => random.nextInt(256)));
}

SecureRandom dtlsFortuna() =>
    FortunaRandom()..seed(KeyParameter(dtlsRandom(32)));

Digest dtlsSignatureDigest(int scheme) => switch (scheme) {
  0x0403 || 0x0804 || 0x0401 => SHA256Digest(),
  0x0503 || 0x0805 || 0x0501 => SHA384Digest(),
  0x0603 || 0x0806 || 0x0601 => SHA512Digest(),
  _ => throw const FormatException('Unsupported DTLS signature scheme'),
};

Uint8List dtlsSignEcdsa(ECPrivateKey key, int scheme, Uint8List message) {
  if (!const [0x0403, 0x0503, 0x0603].contains(scheme)) {
    throw const FormatException('Expected an ECDSA signature scheme');
  }
  final hmac = HMac(dtlsSignatureDigest(scheme), scheme == 0x0403 ? 64 : 128);
  final signer = ECDSASigner(dtlsSignatureDigest(scheme), hmac)
    ..init(true, PrivateKeyParameter(key));
  final signature = signer.generateSignature(message) as ECSignature;
  return ASN1Sequence(
    elements: [ASN1Integer(signature.r), ASN1Integer(signature.s)],
  ).encode();
}

/// SEC1 uncompressed encoding with fixed-width field elements, as in
/// crypto/ecdh.NewPublicKey. All supported prime curves have cofactor one.
ECPublicKey decodeDtlsPoint(ECDomainParameters domain, Uint8List bytes) {
  final curve = domain.curve;
  final width = (curve.fieldSize + 7) ~/ 8;
  if (bytes.length != 1 + 2 * width || bytes.first != 4) {
    throw const FormatException('Expected an uncompressed EC point');
  }
  final ECPoint point;
  try {
    // Pointy Castle checks field bounds, but accepts off-curve coordinates.
    point = curve.decodePoint(bytes)!;
  } on ArgumentError {
    throw const FormatException('EC coordinate outside the field');
  }
  final x = point.x!;
  final y = point.y!;
  if (y.square() != (x.square() + curve.a!) * x + curve.b!) {
    throw const FormatException('Invalid point on the negotiated curve');
  }
  return ECPublicKey(point, domain);
}

Uint8List dtlsFixedInteger(BigInt number, int width) {
  if (number.isNegative || number.bitLength > width * 8) {
    throw const FormatException('Integer does not fit the DTLS field');
  }
  final result = Uint8List(width);
  for (var i = width - 1; i >= 0; --i) {
    result[i] = number.toUnsigned(8).toInt();
    number >>= 8;
  }
  return result;
}

BigInt dtlsUnsigned(Uint8List bytes) =>
    bytes.fold(BigInt.zero, (n, byte) => (n << 8) | BigInt.from(byte));

bool dtlsEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}
