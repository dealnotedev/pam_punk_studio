// Development-only feasibility checks. Run the same vectors in tests and AOT.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cipherlib/cipherlib.dart' as cipherlib;
import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/export.dart';

final _curve = ECCurve_secp256r1();

Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

void _check(bool ok, String name) {
  // Keep these checks active in compiled executables.
  if (!ok) throw StateError('Failed $name');
}

void _checkBytes(Uint8List actual, Uint8List expected, String name) {
  _check(actual.length == expected.length, name);
  for (var i = 0; i < expected.length; i++) {
    _check(actual[i] == expected[i], name);
  }
}

void checkSha256() {
  // NIST SHA-256 example, message "abc".
  _check(
    sha256.convert(utf8.encode('abc')).toString() ==
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'SHA-256',
  );
}

Uint8List _pointyCastle(
  bool encrypt,
  AEADParameters parameters,
  Uint8List input,
) => (GCMBlockCipher(AESEngine())..init(encrypt, parameters)).process(input);

void checkAesGcm() {
  // NIST Block Cipher Modes of Operation, GCM-AES128 example 4.
  final parameters = AEADParameters(
    KeyParameter(_hex('feffe9928665731c6d6a8f9467308308')),
    128,
    _hex('cafebabefacedbaddecaf888'),
    _hex(
      '3ad77bb40d7a3660a89ecaf32466ef97f5d3d58503b9699de785895a96fdbaaf'
      '43b1cd7f598ece23881b00e3ed0306887b0c785e27e8ad3f8223207104725dd4',
    ),
  );
  final plain = _hex(
    'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
    '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255',
  );
  final sealed = _hex(
    '42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e'
    '21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091473f5985'
    '64c0232904af398a5b67c10b53a5024d',
  );
  _checkBytes(
    _pointyCastle(true, parameters, plain),
    sealed,
    'Pointy Castle seal',
  );
  _checkBytes(
    _pointyCastle(false, parameters, sealed),
    plain,
    'Pointy Castle open',
  );
  final aes = cipherlib.AES(parameters.parameters.key);
  final gcm = aes.gcm();
  final nonce = parameters.nonce;
  final aad = parameters.associatedData;
  _checkBytes(
    gcm.encrypt(plain, nonce: nonce, aad: aad),
    sealed,
    'cipherlib seal',
  );
  _checkBytes(
    gcm.decrypt(sealed, nonce: nonce, aad: aad),
    plain,
    'cipherlib open',
  );
  sealed.last ^= 1;
  try {
    gcm.decrypt(sealed, nonce: nonce, aad: aad);
    throw StateError('cipherlib accepted a modified authentication tag');
  } on cipherlib.AuthenticationException {
    // Expected authentication failure.
  } finally {
    aes.dispose();
  }
  try {
    _pointyCastle(false, parameters, sealed);
  } on InvalidCipherTextException {
    return;
  }
  throw StateError('Pointy Castle accepted a modified authentication tag');
}

void checkEcdh() {
  // RFC 5903 section 8.1, initiator's scalar and responder's public key.
  final scalar = BigInt.parse(
    'c88f01f510d9ac3f70a292daa2316de544e9aab8afe84049c62a9c57862d1433',
    radix: 16,
  );
  final point = _curve.curve.decodePoint(
    _hex(
      '04'
      'd12dfb5289c8d4f81208b70270398c342296970a0bccb74c736fc7554494bf63'
      '56fbf3ca366cc23e8157854c13c58d6aac23f046ada30f8353e74f33039872ab',
    ),
  );
  final agreement = ECDHBasicAgreement()..init(ECPrivateKey(scalar, _curve));
  final secret = agreement.calculateAgreement(ECPublicKey(point, _curve));
  _check(
    secret.toRadixString(16) ==
        'd6840f6b42f6edafd13116e0e12565202fef8e9ece7dce03812464d04b9442de',
    'P-256 ECDH',
  );
}

ECSignature _checkSignature(ECPrivateKey secret, ECPublicKey public) {
  final message = utf8.encode('sample');
  final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
    ..init(true, PrivateKeyParameter(secret));
  final signature = signer.generateSignature(message) as ECSignature;
  signer.init(false, PublicKeyParameter(public));
  _check(signer.verifySignature(message, signature), 'ECDSA verification');
  message[0] ^= 1;
  _check(!signer.verifySignature(message, signature), 'ECDSA tamper detection');
  return signature;
}

void checkEcdsa() {
  // RFC 6979 appendix A.2.5, P-256 with SHA-256 and message "sample".
  final scalar = BigInt.parse(
    'c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721',
    radix: 16,
  );
  final point = _curve.curve.decodePoint(
    _hex(
      '04'
      '60fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6'
      '7903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299',
    ),
  );
  final signature = _checkSignature(
    ECPrivateKey(scalar, _curve),
    ECPublicKey(point, _curve),
  );
  _check(
    signature.r.toRadixString(16) ==
            'efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716' &&
        signature.s.toRadixString(16) ==
            'f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8',
    'P-256 deterministic ECDSA',
  );
}

void main(List<String> args) {
  if (args.isNotEmpty && (args.length != 1 || args.single != '--profile')) {
    stderr.writeln('Usage: crypto_probe [--profile]');
    exitCode = 64;
    return;
  }
  checkSha256();
  checkAesGcm();
  checkEcdh();
  checkEcdsa();
  stdout.writeln('SHA-256, AES-128-GCM, P-256 ECDH and ECDSA vectors passed.');
  stdout.writeln('Dart ${Platform.version}');

  final source = Random.secure();
  final random = FortunaRandom()
    ..seed(
      KeyParameter(
        Uint8List.fromList(List.generate(32, (_) => source.nextInt(256))),
      ),
    );
  final generator = ECKeyGenerator()
    ..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), random));
  const pairs = 16;
  final timer = Stopwatch()..start();
  final keys = List.generate(pairs, (_) => generator.generateKeyPair());
  timer.stop();
  _checkSignature(keys.last.privateKey, keys.last.publicKey);
  final mean = timer.elapsedMicroseconds / pairs / 1000;
  stdout.writeln(
    'P-256 key generation ($pairs pairs) ${mean.toStringAsFixed(2)} ms/pair',
  );

  const size = 1152;
  for (final engine in _Engine.values) {
    // Use more records for the faster implementation to reduce timer noise.
    final count = engine == _Engine.cipherlib ? 65536 : 4096;
    final elapsed = _measureGcm(
      engine,
      random,
      count,
      payload: size,
      aadLength: 13,
    );
    final mbps = count * size * 8 / elapsed.inMicroseconds;
    stdout.writeln(
      '${engine.name} AES-128-GCM seal ($count x $size bytes) '
      '${elapsed.inMilliseconds} ms, ${mbps.toStringAsFixed(2)} Mbit/s',
    );
    if (args.contains('--profile')) {
      // Baseline for setup and tag generation, then authenticate the same
      // volume as a full record with no payload encryption.
      for (final length in [13, 13 + size]) {
        final time = _measureGcm(
          engine,
          random,
          count,
          payload: 0,
          aadLength: length,
        );
        stdout.writeln(
          '${engine.name} GCM control ($count x $length bytes of AAD, empty payload) '
          '${time.inMilliseconds} ms',
        );
      }
    }
  }
}

enum _Engine { pointyCastle, cipherlib }

Duration _measureGcm(
  _Engine engine,
  SecureRandom random,
  int count, {
  required int payload,
  required int aadLength,
}) {
  // Simulate DTLS 1.2 application data. A fresh key and salt per run,
  // followed by epoch 1 and a unique 48-bit sequence for every record.
  final key = KeyParameter(random.nextBytes(16));
  final aes = cipherlib.AES(key.key);
  final gcm = aes.gcm();
  final nonce = random.nextBytes(12);
  final packet = payload == 0 ? Uint8List(0) : random.nextBytes(payload);
  final aad = random.nextBytes(aadLength);
  final header = ByteData.sublistView(aad)
    ..setUint8(8, 23)
    ..setUint16(9, 0xfefd)
    ..setUint16(11, packet.length);
  const warmup = 64;
  final timer = Stopwatch();
  late Uint8List last;
  for (var sequence = 0; sequence < warmup + count; sequence++) {
    if (sequence == warmup) timer.start();
    header.setUint64(0, (1 << 48) | sequence);
    nonce.setRange(4, 12, aad);
    last = engine == _Engine.cipherlib
        ? gcm.encrypt(packet, nonce: nonce, aad: aad)
        : _pointyCastle(true, AEADParameters(key, 128, nonce, aad), packet);
  }
  timer.stop();
  // Have the other library authenticate the last packet outside the timer.
  final parameters = AEADParameters(key, 128, nonce, aad);
  final opened = engine == _Engine.pointyCastle
      ? gcm.decrypt(last, nonce: nonce, aad: aad)
      : _pointyCastle(false, parameters, last);
  aes.dispose();
  _checkBytes(opened, packet, 'final packet');
  return timer.elapsed;
}
