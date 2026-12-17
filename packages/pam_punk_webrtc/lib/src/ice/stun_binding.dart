// Portions ported from pion/stun and pion/ice.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Short-term STUN credentials for a single ICE-lite loopback session.
final class StunBinding {
  static const _cookie = 0x2112a442;
  static const _username = 0x0006;
  static const _integrity = 0x0008;
  static const _priority = 0x0024;
  static const _useCandidate = 0x0025;
  static const _padding = 0x0026;
  static const _fingerprint = 0x8028;
  static const _controlled = 0x8029;
  static const _controlling = 0x802a;

  final Uint8List _expectedUser;
  final Hmac _mac;

  StunBinding({required String username, required String password})
    : _expectedUser = ascii.encode(username),
      _mac = Hmac(sha1, ascii.encode(password));

  /// Authenticate the entire check before interpreting USE-CANDIDATE.
  /// This profile silently drops unsupported and unauthenticated requests.
  ({Uint8List response, bool nominated})? answer(Uint8List bytes, int port) {
    final length = bytes.length;
    // A 20-byte STUN header followed by attributes, ending with the
    // 24-byte MESSAGE-INTEGRITY and the 8-byte FINGERPRINT.
    if (length < 52 || length > 2048 || length % 4 != 0) return null;
    final data = ByteData.sublistView(bytes);
    final integrity = length - 32;
    if (data.getUint16(0) != 0x0001 ||
        data.getUint16(2) != length - 20 ||
        data.getUint32(4) != _cookie ||
        data.getUint32(integrity) != (_integrity << 16 | 20) ||
        data.getUint32(length - 8) != (_fingerprint << 16 | 4) ||
        data.getUint32(length - 4) != _checksum(bytes) ||
        !_matches(bytes, integrity + 4, _hmac(bytes, integrity))) {
      return null;
    }

    final seen = <int>{};
    for (int start = 20; start < integrity;) {
      final type = data.getUint16(start);
      final size = data.getUint16(start + 2);
      final value = start + 4;
      if (value + size > integrity || !seen.add(type)) return null;
      final valid = switch (type) {
        _username =>
          size == _expectedUser.length && _matches(bytes, value, _expectedUser),
        _priority => size == 4 && data.getUint32(value) != 0,
        _controlling => size == 8,
        _useCandidate => size == 0,
        _padding => true,
        _controlled || _fingerprint => false,
        _ =>
          type >= 0x8000, // Ignore unknown comprehension-optional attributes.
      };
      if (!valid) return null;
      start = value + ((size + 3) & ~3);
    }
    if (!seen.contains(_username) ||
        !seen.contains(_controlling) ||
        !seen.contains(_priority)) {
      return null;
    }
    return (
      response: _success(bytes, port),
      nominated: seen.contains(_useCandidate),
    );
  }

  Uint8List _success(Uint8List request, int port) {
    final bytes = Uint8List(64)..setRange(4, 20, request, 4);
    final data = ByteData.sublistView(bytes)
      ..setUint16(0, 0x0101)
      ..setUint16(2, bytes.length - 20)
      ..setUint32(20, 0x00200008) // XOR-MAPPED-ADDRESS
      ..setUint16(24, 1) // IPv4
      ..setUint16(26, port ^ (_cookie >> 16))
      ..setUint32(28, 0x7f000001 ^ _cookie)
      ..setUint32(32, _integrity << 16 | 20)
      ..setUint32(56, _fingerprint << 16 | 4);
    bytes.setRange(36, 56, _hmac(bytes, 32));
    data.setUint32(60, _checksum(bytes));
    return bytes;
  }

  // The HMAC excludes its own attribute, but the header length counts it.
  List<int> _hmac(Uint8List bytes, int offset) {
    final input = bytes.sublist(0, offset);
    ByteData.sublistView(input).setUint16(2, offset + 24 - 20);
    return _mac.convert(input).bytes;
  }

  static bool _matches(Uint8List bytes, int offset, List<int> expected) {
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= bytes[offset + i] ^ expected[i];
    }
    return diff == 0;
  }

  // FINGERPRINT uses IEEE CRC-32, distinct from SCTP's CRC-32C.
  static int _checksum(Uint8List bytes) {
    var crc = 0xffffffff;
    for (var i = 0; i < bytes.length - 8; i++) {
      crc ^= bytes[i];
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
      }
    }
    return crc ^ 0xffffffff ^ 0x5354554e;
  }
}
