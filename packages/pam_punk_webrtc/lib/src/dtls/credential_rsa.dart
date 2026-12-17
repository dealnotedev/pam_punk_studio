// Portions ported from pion/dtls v3.1.16, crypto.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'credentials.dart';

bool _matchesRsaExponent(RSAPrivateKey key, BigInt e) {
  final d = key.privateExponent!;
  final p = key.p!, q = key.q!;
  if (p <= BigInt.two || q <= BigInt.two || p == q || d <= BigInt.one) {
    return false;
  }
  final product = d * e;
  return product % (p - BigInt.one) == BigInt.one &&
      product % (q - BigInt.one) == BigInt.one;
}

/// RFC 8446 section 4.2.3. Pion uses the message digest for MGF1
/// and exactly one digest's worth of random salt for RSA-PSS.
PSSSigner _pss(int scheme, AsymmetricKeyParameter key) {
  final digest = dtlsSignatureDigest(scheme);
  return PSSSigner(RSAEngine(), digest, dtlsSignatureDigest(scheme))..init(
    key is PrivateKeyParameter,
    ParametersWithSaltConfiguration(key, dtlsFortuna(), digest.digestSize),
  );
}

Uint8List _signRsa(RSAPrivateKey key, int scheme, Uint8List message) {
  final parameter = PrivateKeyParameter<RSAPrivateKey>(key);
  if (scheme >> 8 == 8) {
    return _pss(scheme, parameter).generateSignature(message).bytes;
  }
  final digest = dtlsSignatureDigest(scheme);
  final signer = Signer('${digest.algorithmName}/RSA')..init(true, parameter);
  return (signer.generateSignature(message) as RSASignature).bytes;
}

bool _verifyRsa(
  RSAPublicKey key,
  int scheme,
  Uint8List message,
  Uint8List signature,
) {
  final size = (key.modulus!.bitLength + 7) ~/ 8;
  if (signature.length != size) return false;
  final parameter = PublicKeyParameter<RSAPublicKey>(key);
  try {
    if (scheme >> 8 == 8) {
      return _pss(
        scheme,
        parameter,
      ).verifySignature(message, PSSSignature(signature));
    }

    // Compare the complete EMSA-PKCS1-v1_5 block. A permissive DigestInfo
    // decoder could accept an omitted NULL parameter or noncanonical padding.
    final digest = dtlsSignatureDigest(scheme).process(message);
    final digestInfo = [
      0x30,
      digest.length + 17,
      0x30,
      13,
      6,
      9,
      0x60,
      0x86,
      0x48,
      1,
      0x65,
      3,
      4,
      2,
      (scheme >> 8) - 3,
      5,
      0,
      4,
      digest.length,
      ...digest,
    ];
    final expected = Uint8List(size - 1);
    expected[0] = 1;
    final separator = expected.length - digestInfo.length - 1;
    expected.fillRange(1, separator, 0xff);
    expected.setAll(separator + 1, digestInfo);
    // RSAEngine strips the initial 00 octet on public-key verification.
    final engine = RSAEngine()..init(false, parameter);
    return dtlsEqual(engine.process(signature), expected);
  } on ArgumentError {
    // Representative >= modulus or invalid PSS encoded message length.
    return false;
  }
}
