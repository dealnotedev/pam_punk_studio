import 'dart:typed_data';

import 'package:cipherlib/cipherlib.dart' as cipherlib;
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

import '../tool/crypto_probe.dart' as probe;

void main() {
  test('SHA-256 matches NIST abc', probe.checkSha256);
  test('AES-128-GCM matches NIST and rejects a bad tag', probe.checkAesGcm);
  test(
    'Both GCM implementations agree on short tails and authenticate the header',
    () {
      // Public, deterministic test material. Give each record its own nonce.
      final key = Uint8List.fromList(List.generate(16, (i) => i));
      final aes = cipherlib.AES(key);
      addTearDown(aes.dispose);
      final gcm = aes.gcm();
      for (final size in [0, 1, 15, 16, 17, 1151, 1152]) {
        final nonce = Uint8List(12);
        ByteData.sublistView(nonce).setUint32(8, size);
        final header = ByteData(13)
          ..setUint64(0, size)
          ..setUint8(8, 23)
          ..setUint16(9, 0xfefd)
          ..setUint16(11, size);
        final aad = header.buffer.asUint8List();
        final bytes = Uint8List.fromList(List.generate(size, (i) => i & 255));
        final pc = GCMBlockCipher(AESEngine())
          ..init(true, AEADParameters(KeyParameter(key), 128, nonce, aad));
        final sealed = pc.process(bytes);
        expect(gcm.encrypt(bytes, nonce: nonce, aad: aad), sealed);
        expect(gcm.decrypt(sealed, nonce: nonce, aad: aad), bytes);
        aad[8] ^= 1;
        expect(
          () => gcm.decrypt(sealed, nonce: nonce, aad: aad),
          throwsA(isA<cipherlib.AuthenticationException>()),
        );
      }
    },
  );
  test('P-256 ECDH matches RFC 5903', probe.checkEcdh);
  test('P-256 ECDSA matches RFC 6979 and rejects tampering', probe.checkEcdsa);
}
