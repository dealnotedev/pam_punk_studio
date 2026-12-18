// Portions ported from pion/dtls v3.1.16, pkg/crypto/elliptic.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:pinenacl/tweetnacl.dart' show TweetNaCl;
import 'package:pointycastle/export.dart';

import 'curve_tools.dart';

/// A fresh ephemeral private key for one DTLS handshake. Retain the public
/// key and shared secret across flight retransmissions, never across peers.
final class DtlsKeyExchange {
  static const p256 = 23;
  static const p384 = 24;
  static const x25519 = 29;

  /// In the preference order of pion/dtls's defaultCurves.
  static const supportedGroups = [x25519, p256, p384];

  DtlsKeyExchange(this.group) {
    if (group == x25519) {
      final scalar = _scalar = dtlsRandom(32);
      publicKey = TweetNaCl.crypto_scalarmult_base(
        Uint8List(32),
        scalar,
      ).asUnmodifiableView();
    } else {
      final domain = switch (group) {
        p256 => ECCurve_secp256r1(),
        p384 => ECCurve_secp384r1(),
        _ => throw ArgumentError.value(
          group,
          'group',
          'Unsupported DTLS group',
        ),
      };
      final generator = ECKeyGenerator()
        ..init(
          ParametersWithRandom(ECKeyGeneratorParameters(domain), dtlsFortuna()),
        );
      final keys = generator.generateKeyPair();
      _private = keys.privateKey;
      publicKey = keys.publicKey.Q!.getEncoded(false).asUnmodifiableView();
    }
  }

  final int group;
  late final Uint8List publicKey;
  ECPrivateKey? _private;
  Uint8List? _scalar;

  Uint8List sharedSecret(Uint8List peer) {
    if (group == x25519) {
      final scalar = _scalar;
      if (scalar == null) throw StateError('Disposed DTLS key exchange');
      if (peer.length != 32) {
        throw const FormatException('Invalid X25519 key size');
      }
      // RFC 7748 section 6.1. NaCl box.before applies an extra HSalsa20
      // transform, whereas TLS uses the raw 32-byte Montgomery result.
      final secret = TweetNaCl.crypto_scalarmult(Uint8List(32), scalar, peer);
      if (dtlsEqual(secret, Uint8List(32))) {
        throw const FormatException('Low-order X25519 peer key');
      }
      return secret;
    }
    final key = _private;
    if (key == null) throw StateError('Disposed DTLS key exchange');
    final public = decodeDtlsPoint(key.parameters!, peer);
    final agreement = ECDHBasicAgreement()..init(key);
    // Keep leading zero bytes, per RFC 8422 section 5.10.
    return dtlsFixedInteger(
      agreement.calculateAgreement(public),
      agreement.getFieldSize(),
    );
  }

  void dispose() {
    _scalar?.fillRange(0, 32, 0);
    _scalar = null;
    _private = null;
  }
}
