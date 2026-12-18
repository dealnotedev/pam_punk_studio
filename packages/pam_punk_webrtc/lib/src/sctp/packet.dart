// Portions ported from pion/sctp.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

const sctpMtu = 1152;
const sctpMessageLimit = 16 * 1024;
const _port = 5000;

// Reflected CRC-32C (Castagnoli). In contrast to the other fields, SCTP
// writes the reflected checksum in little-endian byte order.
final _table = Uint32List.fromList(
  List.generate(256, (index) {
    var c = index;
    for (var i = 0; i < 8; i++) {
      c = (c >>> 1) ^ (c.isOdd ? 0x82f63b78 : 0);
    }
    return c;
  }),
);

int _checksum(Uint8List bytes) {
  var crc = 0xffffffff;
  for (var i = 0; i < bytes.length; i++) {
    final byte = i >= 8 && i < 12 ? 0 : bytes[i];
    crc = _table[(crc ^ byte) & 255] ^ (crc >>> 8);
  }
  return crc ^ 0xffffffff;
}

/// A chunk owns its contents on construction. Parsed chunks view the packet.
final class Chunk {
  static const data = 0;
  static const init = 1;
  static const initAck = 2;
  static const sack = 3;
  static const heartbeat = 4;
  static const heartbeatAck = 5;
  static const abort = 6;
  static const shutdown = 7;
  static const shutdownAck = 8;
  static const cookieEcho = 10;
  static const cookieAck = 11;
  static const error = 9;
  static const shutdownComplete = 14;
  static const iData = 64;
  static const reconfig = 130;
  static const forwardTsn = 192;
  static const iForwardTsn = 194;

  Chunk(this.type, [int length = 0, this.flags = 0])
    : bytes = Uint8List(length);

  Chunk._(this.type, this.flags, this.bytes);

  final int type;
  final int flags;
  final Uint8List bytes;
  late final fields = ByteData.sublistView(bytes);

  int get paddedSize => (bytes.length + 7) & ~3;

  Uint8List encode({bool padded = false}) {
    final raw = Uint8List(padded ? paddedSize : bytes.length + 4);
    _write(raw, 0);
    return raw;
  }

  void _write(Uint8List raw, int offset) {
    RangeError.checkValueInInterval(bytes.length, 0, 65531);
    ByteData.sublistView(raw)
      ..setUint8(offset, type)
      ..setUint8(offset + 1, flags)
      ..setUint16(offset + 2, bytes.length + 4);
    raw.setAll(offset + 4, bytes);
  }

  Uint8List packet(
    int tag, {
    int sourcePort = _port,
    int destinationPort = _port,
    bool zeroChecksum = false,
  }) => bundle(
    [this],
    tag,
    sourcePort: sourcePort,
    destinationPort: destinationPort,
    zeroChecksum: zeroChecksum,
  );

  static bool _requiresChecksum(int type, int flags) =>
      type == init ||
      type == cookieEcho ||
      type == shutdownComplete && flags & 1 != 0;

  static Uint8List bundle(
    List<Chunk> chunks,
    int tag, {
    int sourcePort = _port,
    int destinationPort = _port,
    bool zeroChecksum = false,
  }) {
    if (chunks.isEmpty) throw ArgumentError('Expected at least one SCTP chunk');
    final size = chunks.fold<int>(12, (sum, c) => sum + c.paddedSize);
    final packet = Uint8List(size);
    final fields = ByteData.sublistView(packet)
      ..setUint16(0, sourcePort)
      ..setUint16(2, destinationPort)
      ..setUint32(4, tag);
    var offset = 12;
    for (final chunk in chunks) {
      chunk._write(packet, offset);
      offset += chunk.paddedSize;
    }
    if (!zeroChecksum ||
        _requiresChecksum(chunks.first.type, chunks.first.flags)) {
      fields.setUint32(8, _checksum(packet), Endian.little);
    }
    return packet;
  }

  /// Validate an entire packet before exposing any of its chunks. Zero
  /// checksums require an authenticated underlying transport (RFC 9653).
  static List<Chunk> parse(
    Uint8List packet,
    int localTag, {
    int sourcePort = _port,
    int destinationPort = _port,
    int? peerTag,
    bool allowRestartEcho = false,
    bool zeroChecksum = false,
  }) {
    if (packet.length < 16 || packet.length > 65535 || packet.length % 4 != 0) {
      return const [];
    }
    final fields = ByteData.sublistView(packet);
    final tag = fields.getUint32(4);
    final crc = fields.getUint32(8, Endian.little);
    if (fields.getUint16(0) != sourcePort ||
        fields.getUint16(2) != destinationPort ||
        ((crc != 0 ||
                !zeroChecksum ||
                _requiresChecksum(packet[12], packet[13])) &&
            crc != _checksum(packet))) {
      return const [];
    }
    final chunks = <Chunk>[];
    for (var offset = 12; offset < packet.length;) {
      final type = packet[offset], flags = packet[offset + 1];
      final size = fields.getUint16(offset + 2);
      final next = offset + ((size + 3) & ~3);
      if (size < 4 || next > packet.length) return const [];
      if ((type == init || type == initAck || type == shutdownComplete) &&
          (offset != 12 || next != packet.length)) {
        return const [];
      }
      if (type == cookieEcho && offset != 12) return const [];
      final reflected =
          (type == abort || type == shutdownComplete) && flags & 1 != 0;
      final expected = type == init
          ? 0
          : reflected
          ? peerTag
          : packet[12] == cookieEcho && allowRestartEcho
          // The caller authenticates the echoed cookie and its tag before
          // dispatching *any* chunk in a restart packet.
          ? tag
          : localTag;
      if (tag != expected) return const [];
      chunks.add(
        Chunk._(
          type,
          flags,
          Uint8List.sublistView(packet, offset + 4, offset + size),
        ),
      );
      offset = next;
    }
    return chunks;
  }
}

/// A parameter's length excludes its own padding. Outer chunk lengths
/// include alignment between parameters, but exclude final alignment bytes.
final class SctpParameter {
  SctpParameter(this.type, this.value);
  final int type;
  final Uint8List value;

  Uint8List encode() {
    final length = value.length + 4;
    RangeError.checkValueInInterval(length, 4, 65535);
    final result = Uint8List(length);
    ByteData.sublistView(result)
      ..setUint16(0, type)
      ..setUint16(2, length);
    return result..setAll(4, value);
  }

  static Uint8List pack(Iterable<SctpParameter> parameters) {
    final out = BytesBuilder(copy: false);
    for (final parameter in parameters) {
      out.add(Uint8List((-out.length) & 3));
      out.add(parameter.encode());
    }
    return out.takeBytes();
  }

  static List<SctpParameter> parse(Uint8List bytes, {int offset = 0}) {
    final params = <SctpParameter>[];
    final fields = ByteData.sublistView(bytes);
    while (offset < bytes.length) {
      if (offset + 4 > bytes.length) {
        throw const FormatException('Truncated SCTP parameter');
      }
      final length = fields.getUint16(offset + 2);
      if (length < 4 || offset + length > bytes.length) {
        throw const FormatException('Invalid SCTP parameter size');
      }
      params.add(
        SctpParameter(
          fields.getUint16(offset),
          Uint8List.sublistView(bytes, offset + 4, offset + length),
        ),
      );
      offset += length;
      if (offset != bytes.length) {
        offset = (offset + 3) & ~3;
        if (offset > bytes.length) {
          throw const FormatException('Partial SCTP parameter padding');
        }
      }
    }
    return params;
  }
}
