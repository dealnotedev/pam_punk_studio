// Ported from pion/dtls v3.1.16, cipher_suite.go and internal/ciphersuite.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crypto/crypto.dart';

enum DtlsExchange { ecdheEcdsa, ecdheRsa, psk, ecdhePsk }

enum DtlsRecordMode { gcm, ccm, ccm8, cbc, chacha }

/// A negotiable TLS 1.2 suite. All sizes are in bytes.
sealed class DtlsSuite {
  int get id;
  DtlsExchange get exchange;
  bool get isPsk;
  bool get isEcdhe;
  bool get isRsa;
  bool get isSha384;

  /// PRF and handshake transcript hash, independent of the record MAC.
  Hash get hash;
  int get keyLength;
  int get ivLength;
  int get macLength;

  /// Maximum expansion on send, excluding the record header and CID framing.
  int get overhead;
}

mixin _SuiteProperties {
  DtlsExchange get exchange;
  Hash get hash;
  bool get isPsk =>
      exchange == DtlsExchange.psk || exchange == DtlsExchange.ecdhePsk;
  bool get isEcdhe => exchange != DtlsExchange.psk;
  bool get isRsa => exchange == DtlsExchange.ecdheRsa;
  bool get isSha384 => hash == sha384;
}

/// Authenticated header fields for a single record in one direction.
abstract interface class DtlsRecordContext {
  int get epoch;
  int get sequence;

  /// Outer content type. When using a CID, the real type is encrypted.
  int get type;
  Uint8List get connectionId;

  /// TLS 1.2 additional data, including the CID when negotiated (RFC 9146 §5).
  /// The plaintext length includes any encrypted content type and CID padding.
  Uint8List additionalData(int plaintextLength);
}

/// One direction of a private suite. Implementations must authenticate
/// [DtlsRecordContext.additionalData] and use unique nonces for each key.
abstract interface class DtlsRecordProtection {
  /// Return the encrypted wire body including any explicit nonce and tag.
  Uint8List encrypt(DtlsRecordContext record, Uint8List plaintext);

  /// Return null for malformed or unauthenticated input. Never release
  /// plaintext before successful authentication.
  Uint8List? decrypt(DtlsRecordContext record, Uint8List ciphertext);

  /// Erase any retained keys, including expanded cipher state.
  void dispose();
}

/// Create a fresh instance for each direction with private key-block copies.
/// These buffers remain valid until [DtlsRecordProtection.dispose] returns.
typedef DtlsRecordProtectionFactory = DtlsRecordProtection Function(
  Uint8List key,
  Uint8List iv,
  Uint8List macKey,
);

/// A private-use cipher suite negotiated explicitly by both peers.
///
/// DTLS handles the handshake, key expansion, CID framing, sequence numbers
/// and replay detection. The supplied protection is responsible for record
/// encryption and authentication. The encrypted body must expand the inner
/// plaintext by 1 through [overhead] bytes in each direction. Private suites
/// are never enabled by default.
final class DtlsCustomCipherSuite with _SuiteProperties implements DtlsSuite {
  DtlsCustomCipherSuite({
    required this.id,
    required this.exchange,
    required this.keyLength,
    required this.ivLength,
    this.macLength = 0,
    this.hash = sha256,
    required this.overhead,
    required this.createProtection,
  }) {
    RangeError.checkValueInInterval(id, 0xff00, 0xffff, 'id');
    RangeError.checkValueInInterval(keyLength, 1, 65535, 'keyLength');
    RangeError.checkValueInInterval(ivLength, 0, 65535, 'ivLength');
    RangeError.checkValueInInterval(macLength, 0, 65535, 'macLength');
    RangeError.checkValueInInterval(overhead, 1, 2048, 'overhead');
    if (hash != sha256 && hash != sha384) {
      throw ArgumentError('Expected SHA-256 or SHA-384 for the DTLS PRF');
    }
  }

  @override
  final int id;
  @override
  final DtlsExchange exchange;
  @override
  final int keyLength;
  @override
  final int ivLength;
  @override
  final int macLength;
  @override
  final Hash hash;
  @override
  final int overhead;
  final DtlsRecordProtectionFactory createProtection;
}

/// DTLS 1.2 suites supported by Pion. All sizes are in bytes.
enum DtlsCipherSuite with _SuiteProperties implements DtlsSuite {
  ecdheEcdsaAes128Ccm(0xc0ac, DtlsExchange.ecdheEcdsa, DtlsRecordMode.ccm, 16),
  ecdheEcdsaAes128Ccm8(
    0xc0ae,
    DtlsExchange.ecdheEcdsa,
    DtlsRecordMode.ccm8,
    16,
  ),
  ecdheEcdsaAes128GcmSha256(
    0xc02b,
    DtlsExchange.ecdheEcdsa,
    DtlsRecordMode.gcm,
    16,
  ),
  ecdheRsaAes128GcmSha256(
    0xc02f,
    DtlsExchange.ecdheRsa,
    DtlsRecordMode.gcm,
    16,
  ),
  ecdheEcdsaAes256GcmSha384(
    0xc02c,
    DtlsExchange.ecdheEcdsa,
    DtlsRecordMode.gcm,
    32,
  ),
  ecdheRsaAes256GcmSha384(
    0xc030,
    DtlsExchange.ecdheRsa,
    DtlsRecordMode.gcm,
    32,
  ),
  ecdheEcdsaAes256CbcSha(
    0xc00a,
    DtlsExchange.ecdheEcdsa,
    DtlsRecordMode.cbc,
    32,
    20,
  ),
  ecdheRsaAes256CbcSha(
    0xc014,
    DtlsExchange.ecdheRsa,
    DtlsRecordMode.cbc,
    32,
    20,
  ),
  pskAes128Ccm(0xc0a4, DtlsExchange.psk, DtlsRecordMode.ccm, 16),
  pskAes128Ccm8(0xc0a8, DtlsExchange.psk, DtlsRecordMode.ccm8, 16),
  pskAes256Ccm8(0xc0a9, DtlsExchange.psk, DtlsRecordMode.ccm8, 32),
  pskAes128GcmSha256(0x00a8, DtlsExchange.psk, DtlsRecordMode.gcm, 16),
  pskAes128CbcSha256(0x00ae, DtlsExchange.psk, DtlsRecordMode.cbc, 16, 32),
  ecdhePskAes128CbcSha256(
    0xc037,
    DtlsExchange.ecdhePsk,
    DtlsRecordMode.cbc,
    16,
    32,
  ),
  ecdheEcdsaChacha20Poly1305Sha256(
    0xcca9,
    DtlsExchange.ecdheEcdsa,
    DtlsRecordMode.chacha,
    32,
  ),
  ecdheRsaChacha20Poly1305Sha256(
    0xcca8,
    DtlsExchange.ecdheRsa,
    DtlsRecordMode.chacha,
    32,
  ),
  pskChacha20Poly1305Sha256(
    0xccab,
    DtlsExchange.psk,
    DtlsRecordMode.chacha,
    32,
  ),
  ecdhePskChacha20Poly1305Sha256(
    0xccac,
    DtlsExchange.ecdhePsk,
    DtlsRecordMode.chacha,
    32,
  );

  const DtlsCipherSuite(
    this.id,
    this.exchange,
    this.mode,
    this.keyLength, [
    this.macLength = 0,
  ]);

  /// Pion's preference order for certificate authentication.
  static const defaults = [
    ecdheEcdsaAes128GcmSha256,
    ecdheRsaAes128GcmSha256,
    ecdheEcdsaChacha20Poly1305Sha256,
    ecdheRsaChacha20Poly1305Sha256,
    ecdheEcdsaAes256CbcSha,
    ecdheRsaAes256CbcSha,
    ecdheEcdsaAes256GcmSha384,
    ecdheRsaAes256GcmSha384,
  ];

  static DtlsCipherSuite? fromId(int id) {
    for (final suite in values) {
      if (suite.id == id) return suite;
    }
    return null;
  }

  @override
  final int id;
  @override
  final DtlsExchange exchange;
  final DtlsRecordMode mode;
  @override
  final int keyLength;
  @override
  final int macLength;

  @override
  Hash get hash =>
      mode == DtlsRecordMode.gcm && keyLength == 32 ? sha384 : sha256;

  @override
  int get ivLength => switch (mode) {
    DtlsRecordMode.chacha => 12,
    DtlsRecordMode.cbc => 16,
    _ => 4,
  };

  @override
  int get overhead => switch (mode) {
    DtlsRecordMode.chacha || DtlsRecordMode.ccm8 => 16,
    DtlsRecordMode.cbc => 16 + macLength + 16,
    _ => 8 + 16,
  };
}
