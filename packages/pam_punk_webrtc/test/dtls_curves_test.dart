import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/dtls/curves.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

void main() {
  test('Pion group preference and unsupported group rejection', () {
    expect(DtlsKeyExchange.supportedGroups, [29, 23, 24]);
    expect(() => DtlsKeyExchange(25), throwsArgumentError);
  });

  for (final (group, size) in [(23, 32), (24, 48), (29, 32)]) {
    test('group $group exchanges fresh fixed-width secrets', () {
      final a = DtlsKeyExchange(group);
      final b = DtlsKeyExchange(group);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      expect(a.publicKey, isNot(b.publicKey));
      expect(() => a.publicKey[0] = 1, throwsUnsupportedError);
      final secret = a.sharedSecret(b.publicKey);
      expect(secret, hasLength(size));
      expect(secret, isNot(Uint8List(size)));
      expect(b.sharedSecret(a.publicKey), secret);
      expect(a.sharedSecret(b.publicKey), secret);
      expect(
        () => a.sharedSecret(b.publicKey.sublist(1)),
        throwsFormatException,
      );
      a.dispose();
      expect(() => a.sharedSecret(b.publicKey), throwsStateError);
    });
  }

  for (final (group, domain) in [
    (23, ECCurve_secp256r1()),
    (24, ECCurve_secp384r1()),
  ]) {
    test('group $group accepts only checked uncompressed points', () {
      final local = DtlsKeyExchange(group);
      addTearDown(local.dispose);
      final generator = domain.G.getEncoded(false);
      final size = (generator.length - 1) ~/ 2;
      expect(local.publicKey.first, 4);
      expect(local.publicKey.length, generator.length);
      expect(
        local.sharedSecret(generator),
        local.publicKey.sublist(1, size + 1),
      );
      for (final invalid in [
        Uint8List(1),
        Uint8List(generator.length)..[0] = 4,
        domain.G.getEncoded(true),
        Uint8List.fromList(generator)..[0] = 6,
        Uint8List.fromList(generator)..[size] ^= 1,
        Uint8List.fromList(generator)..fillRange(1, size + 1, 255),
        Uint8List.fromList(generator)
          ..fillRange(size + 1, generator.length, 255),
      ]) {
        expect(() => local.sharedSecret(invalid), throwsFormatException);
      }
    });
  }

  test(
    'X25519 uses the raw RFC 7748 u-coordinate and rejects zero outputs',
    () {
      final local = DtlsKeyExchange(DtlsKeyExchange.x25519);
      addTearDown(local.dispose);
      expect(local.publicKey, hasLength(32));
      final base = Uint8List(32)..[0] = 9;
      expect(local.sharedSecret(base), local.publicKey);
      // RFC 7748 mandates masking the high bit of the incoming u-coordinate.
      expect(local.sharedSecret(base..[31] |= 128), local.publicKey);
      for (final lowOrder in [
        Uint8List(32),
        Uint8List(32)..[0] = 1,
        for (final first in [0xec, 0xed, 0xee])
          Uint8List(32)
            ..[0] = first
            ..fillRange(1, 31, 255)
            ..[31] = 0x7f,
      ]) {
        expect(() => local.sharedSecret(lowOrder), throwsFormatException);
      }
    },
  );
}
