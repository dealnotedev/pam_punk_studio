// Portions ported from pion/sctp.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import '../data_channel/message.dart';
import 'packet.dart';

/// Reassemble one ordered stream. Without interleaving, fragments of a
/// message occupy consecutive TSNs, even when the datagrams arrive out of order.
final class ReceiveWindow {
  ReceiveWindow(this.streamId, int firstTsn, this._deliver)
    : _cumulative = (firstTsn - 1).toUnsigned(32);

  static const capacity = 256 * 1024;
  final int streamId;
  final void Function(SctpPayload) _deliver;
  final _ahead = <int, Chunk>{};
  final _duplicates = <int>[];
  final _partial = BytesBuilder();
  int _buffered = 0;
  int _cumulative;
  int _sequence = 0;
  int? _ppid;

  void add(Chunk chunk) {
    if (chunk.bytes.length <= 12 ||
        chunk.flags & 4 != 0 ||
        chunk.fields.getUint16(4) != streamId) {
      throw const FormatException(
        'Expected ordered SCTP DATA on the negotiated stream',
      );
    }
    final tsn = chunk.fields.getUint32(0);
    final offset = (tsn - _cumulative).toSigned(32);
    if (offset <= 0 || _ahead.containsKey(tsn)) {
      if (_duplicates.length < 16) _duplicates.add(tsn);
      return;
    }
    if (offset > 1) {
      // Reserve space for the missing head and cap even tiny fragments.
      if (offset > 256 ||
          _buffered + chunk.bytes.length > capacity - sctpMessageLimit) {
        return;
      }
      _ahead[tsn] = Chunk(Chunk.data, chunk.bytes.length, chunk.flags)
        ..bytes.setAll(0, chunk.bytes);
      _buffered += chunk.bytes.length;
      return;
    }
    _append(chunk);
    while (_ahead.isNotEmpty) {
      final next = _ahead.remove((_cumulative + 1).toUnsigned(32));
      if (next == null) break;
      _buffered -= next.bytes.length;
      _append(next);
    }
  }

  void _append(Chunk chunk) {
    final ppid = chunk.fields.getUint32(8);
    final first = chunk.flags & 2 != 0;
    if (first != (_ppid == null) ||
        (!first && _ppid != ppid) ||
        chunk.fields.getUint16(6) != _sequence ||
        _partial.length + chunk.bytes.length - 12 > sctpMessageLimit) {
      throw const FormatException(
        'Invalid SCTP DATA fragment sequence or size',
      );
    }
    _cumulative = chunk.fields.getUint32(0);
    _ppid = ppid;
    _partial.add(Uint8List.sublistView(chunk.bytes, 12));
    if (chunk.flags & 1 != 0) {
      _ppid = null;
      _sequence = (_sequence + 1).toUnsigned(16);
      _deliver((ppid: ppid, bytes: _partial.takeBytes()));
    }
  }

  Chunk acknowledgement() {
    final offsets =
        _ahead.keys.map((tsn) => (tsn - _cumulative).toUnsigned(32)).toList()
          ..sort();
    final gaps = <(int, int)>[];
    for (var i = 0; i < offsets.length; i++) {
      final start = offsets[i];
      while (i + 1 < offsets.length && offsets[i + 1] == offsets[i] + 1) {
        i++;
      }
      gaps.add((start, offsets[i]));
    }
    final sack = Chunk(Chunk.sack, 12 + 4 * (gaps.length + _duplicates.length));
    final fields = sack.fields
      ..setUint32(0, _cumulative)
      ..setUint32(4, capacity - _buffered - _partial.length)
      ..setUint16(8, gaps.length)
      ..setUint16(10, _duplicates.length);
    var offset = 12;
    for (final (start, end) in gaps) {
      fields.setUint16(offset, start);
      fields.setUint16(offset + 2, end);
      offset += 4;
    }
    for (final tsn in _duplicates) {
      fields.setUint32(offset, tsn);
      offset += 4;
    }
    _duplicates.clear();
    return sack;
  }
}
