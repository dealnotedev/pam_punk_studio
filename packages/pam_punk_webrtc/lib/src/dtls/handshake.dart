// Ported from pion/dtls, pkg/protocol/handshake.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

List<int> u16(int value) {
  if (value < 0 || value > 0xffff) {
    throw const FormatException('DTLS uint16 overflow');
  }
  return [value >> 8, value & 255];
}

List<int> u24(int value) {
  if (value < 0 || value > 0xffffff) {
    throw const FormatException('DTLS uint24 overflow');
  }
  return [value >> 16, (value >> 8) & 255, value & 255];
}

List<int> vector16(List<int> data) => [...u16(data.length), ...data];
List<int> vector24(List<int> data) => [...u24(data.length), ...data];

final class Reader {
  Reader(this.data);
  final Uint8List data;
  int _offset = 0;
  bool get done => _offset == data.length;

  Uint8List take(int size) {
    final start = _offset;
    if (size < 0 || size > data.length - start) {
      throw const FormatException('Invalid DTLS handshake field length');
    }
    _offset += size;
    return Uint8List.sublistView(data, start, _offset);
  }

  int byte() => take(1).first;
  int short() => byte() << 8 | byte();
  int uint24() => byte() << 16 | short();
  Uint8List vector8() => take(byte());
  Uint8List vector16() => take(short());
  Uint8List vector24() => take(uint24());

  void finish() {
    if (!done) throw const FormatException('Unexpected DTLS handshake data');
  }
}

/// Canonical handshake transcript entry with offset zero (RFC 6347 §4.2.6).
Uint8List handshake(int type, int sequence, List<int> body) {
  if (type < 0 || type > 255) {
    throw const FormatException('DTLS handshake type overflow');
  }
  final length = u24(body.length);
  final seq = u16(sequence);
  return Uint8List(12 + body.length)
    ..[0] = type
    ..setAll(1, length)
    ..setAll(4, seq)
    ..setAll(9, length)
    ..setAll(12, body);
}
