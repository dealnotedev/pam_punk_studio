// Ported from pion/dtls v3.1.16, pkg/crypto/ciphersuite.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'records.dart';

final class _RecordContext implements DtlsRecordContext {
  const _RecordContext(this.type, this.sequence, this.connectionId);

  @override
  final int type;
  @override
  int get epoch => 1;
  @override
  final int sequence;
  @override
  final Uint8List connectionId;

  @override
  Uint8List additionalData(int length) {
    RangeError.checkValueInInterval(length, 0, 65535, 'plaintextLength');
    if (connectionId.isEmpty) {
      return (ByteData(13)
            ..setUint64(0, epoch << 48 | sequence)
            ..setUint8(8, type)
            ..setUint16(9, dtls12)
            ..setUint16(11, length))
          .buffer
          .asUint8List();
    }
    // RFC 9146 §5 separates the CID format using an all-ones placeholder.
    final aad =
        (ByteData(23 + connectionId.length)
              ..setUint64(0, 0xffffffffffffffff)
              ..setUint8(8, _cidType)
              ..setUint8(9, connectionId.length)
              ..setUint8(10, _cidType)
              ..setUint16(11, dtls12)
              ..setUint64(13, epoch << 48 | sequence)
              ..setUint16(21 + connectionId.length, length))
            .buffer
            .asUint8List();
    return aad..setAll(21, connectionId);
  }
}

/// DTLS 1.2 record formatting around cipherlib's cryptographic primitives.
final class _RecordProtection implements DtlsRecordProtection {
  _RecordProtection(this.suite, Uint8List key, Uint8List iv, Uint8List? macKey)
    : _iv = Uint8List.fromList(iv),
      _macKey = Uint8List.fromList(macKey ?? const []) {
    _aes = suite.mode == DtlsRecordMode.chacha ? null : AES(key);
    _aead = switch (suite.mode) {
      DtlsRecordMode.gcm => _aes!.gcm(),
      DtlsRecordMode.ccm => _aes!.ccm(),
      DtlsRecordMode.ccm8 => _aes!.ccm(tagSize: 8),
      DtlsRecordMode.cbc => null,
      DtlsRecordMode.chacha => ChaCha20Poly1305(key),
    };
  }

  final DtlsCipherSuite suite;
  final Uint8List _iv, _macKey;
  late final AES? _aes;
  late final AEAD? _aead;
  late final _cbc = _aes!.cbc(padding: Padding.none);
  late final _random = Random.secure();

  @override
  void dispose() {
    _aes?.dispose();
    if (_aead case final ChaCha20Poly1305 chacha) chacha.dispose();
    _iv.fillRange(0, _iv.length, 0);
    _macKey.fillRange(0, _macKey.length, 0);
  }

  Uint8List _nonce(int sequence) {
    final nonce = Uint8List(12)..setAll(0, _iv);
    final bytes = ByteData.sublistView(nonce);
    // In RFC 7905 the full 12-byte IV is XORed with the padded epoch/sequence.
    // For GCM/CCM only the first four bytes are fixed and the rest start at 0.
    bytes.setUint64(4, bytes.getUint64(4) ^ (1 << 48 | sequence));
    return nonce;
  }

  @override
  Uint8List encrypt(DtlsRecordContext record, Uint8List data) {
    final aead = _aead;
    if (aead == null) return _encryptCbc(record, data);
    final nonce = _nonce(record.sequence);
    final sealed = aead.encrypt(
      data,
      nonce: nonce,
      aad: record.additionalData(data.length),
    );
    if (suite.mode == DtlsRecordMode.chacha) return sealed;
    return Uint8List(8 + sealed.length)
      ..setRange(0, 8, nonce, 4)
      ..setAll(8, sealed);
  }

  @override
  Uint8List? decrypt(DtlsRecordContext record, Uint8List body) {
    final aead = _aead;
    if (aead == null) return _decryptCbc(record, body);
    final size = body.length - suite.overhead;
    if (size < 0 || size > _maxPlaintext) return null;
    var sealed = body;
    final Uint8List nonce;
    if (suite.mode == DtlsRecordMode.chacha) {
      nonce = _nonce(record.sequence);
    } else {
      // The peer can choose a different explicit nonce construction.
      nonce = Uint8List(12)
        ..setAll(0, _iv)
        ..setRange(4, 12, sealed);
      sealed = Uint8List.sublistView(sealed, 8);
    }
    return aead.decrypt(sealed, nonce: nonce, aad: record.additionalData(size));
  }

  List<int> _mac(DtlsRecordContext record, Uint8List data) {
    final mac = Hmac(suite.macLength == 20 ? sha1 : sha256, _macKey);
    return mac.convert([
      ...record.additionalData(data.length),
      ...data,
      // Pion v3.1.16 CBC.hmacCID writes the inner plaintext a second time.
      // This CBC-only compatibility behavior differs from RFC 9146 §5.1.
      if (record.connectionId.isNotEmpty) ...data,
    ]).bytes;
  }

  Uint8List _encryptCbc(DtlsRecordContext record, Uint8List data) {
    final mac = _mac(record, data);
    final size = data.length + mac.length;
    final padded = Uint8List(size + 16 - size % 16)
      ..setAll(0, data)
      ..setAll(data.length, mac);
    // TLS padding stores the number of bytes preceding the length byte.
    padded.fillRange(size, padded.length, padded.length - size - 1);
    final result = Uint8List(16 + padded.length);
    final iv = Uint8List.sublistView(result, 0, 16);
    for (var i = 0; i < iv.length; i++) {
      iv[i] = _random.nextInt(256);
    }
    return result..setAll(16, _cbc.encrypt(padded, iv: iv));
  }

  Uint8List? _decryptCbc(DtlsRecordContext record, Uint8List body) {
    final macSize = suite.macLength;
    if (body.length % 16 != 0 || body.length < 16 + macSize + 1) {
      return null;
    }
    final padded = _cbc.decrypt(
      Uint8List.sublistView(body, 16),
      iv: Uint8List.sublistView(body, 0, 16),
    );

    // Scan all possible padding positions and always check a full MAC, even
    // on invalid padding. The Dart runtime gives no constant-time guarantee.
    final count = padded.last + 1;
    var invalid = (padded.length - macSize - count) >> 31;
    for (var i = 0; i < min(padded.length, 256); i++) {
      final mask = (i - count) >> 31;
      invalid |= mask & (padded[padded.length - 1 - i] ^ padded.last);
    }
    // Use one byte of padding on failure so the MAC slice stays in bounds.
    final validMask = ((invalid & 255) - 1) >> 31;
    final end = padded.length - macSize - 1 - (padded.last & validMask);
    final data = Uint8List.sublistView(padded, 0, end);
    final mac = _mac(record, data);
    for (var i = 0; i < macSize; i++) {
      invalid |= mac[i] ^ padded[end + i];
    }
    return invalid == 0 ? data : null;
  }
}
