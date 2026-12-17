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

/// One chunk per outbound DTLS record. Inbound packets can bundle chunks.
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
  static const shutdownComplete = 14;

  Chunk(this.type, [int length = 0, this.flags = 0])
    : bytes = Uint8List(length);

  Chunk._(this.type, this.flags, this.bytes);

  final int type;
  final int flags;
  final Uint8List bytes;
  late final fields = ByteData.sublistView(bytes);

  Uint8List packet(int tag) {
    final packet = Uint8List((16 + bytes.length + 3) & ~3);
    final header = ByteData.sublistView(packet)
      ..setUint16(0, _port)
      ..setUint16(2, _port)
      ..setUint32(4, tag)
      ..setUint8(12, type)
      ..setUint8(13, flags)
      ..setUint16(14, 4 + bytes.length);
    packet.setAll(16, bytes);
    header.setUint32(8, _checksum(packet), Endian.little);
    return packet;
  }

  /// Check the complete packet before processing any of its chunks.
  static List<Chunk> parse(Uint8List packet, int localTag) {
    if (packet.length < 16 || packet.length > 16384 || packet.length % 4 != 0) {
      return const [];
    }
    final fields = ByteData.sublistView(packet);
    if (fields.getUint16(0) != _port ||
        fields.getUint16(2) != _port ||
        fields.getUint32(4) != (packet[12] == init ? 0 : localTag) ||
        fields.getUint32(8, Endian.little) != _checksum(packet)) {
      return const [];
    }
    final chunks = <Chunk>[];
    for (var offset = 12; offset < packet.length;) {
      final type = packet[offset];
      final size = fields.getUint16(offset + 2);
      final next = offset + ((size + 3) & ~3);
      if (size < 4 || next > packet.length) return const [];
      if ((type == init || type == initAck || type == shutdownComplete) &&
          (offset != 12 || next != packet.length)) {
        return const [];
      }
      if (type == cookieEcho && offset != 12) return const [];
      chunks.add(
        Chunk._(
          type,
          packet[offset + 1],
          Uint8List.sublistView(packet, offset + 4, offset + size),
        ),
      );
      offset = next;
    }
    return chunks;
  }
}
