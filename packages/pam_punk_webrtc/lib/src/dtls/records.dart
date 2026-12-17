// Portions ported from pion/dtls, pkg/crypto/ciphersuite and recordlayer.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:cipherlib/cipherlib.dart';
import 'package:crypto/crypto.dart';

const dtls12 = 0xfefd;
const _headerSize = 13;
const _maxPlaintext = 16384;
const _overhead = 8 + 16; // Explicit nonce and authentication tag.

// TLS 1.2 P_SHA256, RFC 5246 section 5.
Uint8List prf(List<int> secret, String label, List<int> seed, int size) {
  final mac = Hmac(sha256, secret);
  final input = [...ascii.encode(label), ...seed];
  var a = input;
  final output = BytesBuilder(copy: false);
  while (output.length < size) {
    a = mac.convert(a).bytes;
    output.add(mac.convert([...a, ...input]).bytes);
  }
  return output.takeBytes().sublist(0, size);
}

Uint8List _header(int type, int epoch, int sequence, int size) {
  if (sequence < 0 || sequence >= 1 << 48 || size > _maxPlaintext + _overhead) {
    throw StateError('DTLS record limit exceeded');
  }
  return (ByteData(_headerSize)
        ..setUint8(0, type)
        ..setUint16(1, dtls12)
        ..setUint64(3, epoch << 48 | sequence)
        ..setUint16(11, size))
      .buffer
      .asUint8List();
}

Uint8List plainRecord(int type, int sequence, Uint8List data) =>
    Uint8List.fromList([..._header(type, 0, sequence, data.length), ...data]);

typedef DtlsRecord = ({int type, int epoch, int sequence, Uint8List body});

/// A UDP datagram can contain several records, including a change of epoch.
/// Discard a malformed tail before authentication. It cannot be trusted
/// to terminate a working connection (RFC 6347 section 4.1.2.7).
Iterable<DtlsRecord> records(Uint8List datagram, {bool client = false}) sync* {
  final data = ByteData.sublistView(datagram);
  var offset = 0;
  while (offset < datagram.length) {
    if (datagram.length - offset < _headerSize) return;
    final version = data.getUint16(offset + 1);
    final type = data.getUint8(offset);
    final epoch = data.getUint16(offset + 3);
    final sequence = data.getUint64(offset + 3) & 0xffffffffffff;
    final length = data.getUint16(offset + 11);
    offset += _headerSize;
    if (length > _maxPlaintext + (epoch == 0 ? 0 : _overhead) ||
        length > datagram.length - offset) {
      return;
    }
    final body = Uint8List.sublistView(datagram, offset, offset + length);
    // A legacy ClientHello or HelloVerifyRequest can use the 1.0 envelope.
    // The hello itself must still offer 1.2. Never allow this for epoch 1.
    if (version != dtls12 &&
        !(version == 0xfeff &&
            type == 22 &&
            epoch == 0 &&
            length >= 12 &&
            body.first == (client ? 3 : 1) &&
            data.getUint16(offset + 4) == 0 &&
            body[9] == 0 &&
            data.getUint16(offset + 10) == length - 12)) {
      return;
    }
    yield (type: type, epoch: epoch, sequence: sequence, body: body);
    offset += length;
  }
}

Uint8List _aad(int type, int sequence, int size) =>
    (ByteData(13)
          ..setUint64(0, 1 << 48 | sequence)
          ..setUint8(8, type)
          ..setUint16(9, dtls12)
          ..setUint16(11, size))
        .buffer
        .asUint8List();

/// One direction of epoch 1. A fresh key and salt are used per direction.
final class RecordCipher {
  RecordCipher(Uint8List key, this._salt) : _aes = AES(key);

  final AES _aes;
  final Uint8List _salt;
  late final _gcm = _aes.gcm();
  int _next = 0;
  int _highest = -1;
  int _window = 0;

  Uint8List seal(int type, Uint8List data) {
    final sequence = _next++;
    final header = _header(type, 1, sequence, data.length + _overhead);
    final aad = _aad(type, sequence, data.length);
    final explicit = Uint8List.sublistView(aad, 0, 8);
    final sealed = _gcm.encrypt(data, nonce: [..._salt, ...explicit], aad: aad);
    return (BytesBuilder(copy: false)
          ..add(header)
          ..add(explicit)
          ..add(sealed))
        .takeBytes();
  }

  /// Discard replays and failed authentication without advancing the window.
  Uint8List? open(DtlsRecord record) {
    final body = record.body;
    final sequence = record.sequence;
    final behind = _highest - sequence;
    if (record.epoch != 1 ||
        body.length < _overhead ||
        behind >= 64 ||
        (behind >= 0 && (_window & (1 << behind)) != 0)) {
      return null;
    }
    final Uint8List clear;
    try {
      clear = _gcm.decrypt(
        Uint8List.sublistView(body, 8),
        nonce: [..._salt, ...Uint8List.sublistView(body, 0, 8)],
        aad: _aad(record.type, sequence, body.length - _overhead),
      );
    } on AuthenticationException {
      return null;
    }
    if (behind < 0) {
      _highest = sequence;
      _window = (behind <= -64 ? 0 : _window << -behind) | 1;
    } else {
      _window |= 1 << behind;
    }
    return clear;
  }

  void dispose() => _aes.dispose();
}
