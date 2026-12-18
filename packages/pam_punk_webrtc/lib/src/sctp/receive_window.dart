// Ported from pion/sctp v1.12.3, receive_payload_queue.go and association.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import '../data_channel/message.dart';
import 'packet.dart';

part 'reassembly.dart';

typedef _Delivery = ({
  _ReceiveStream stream,
  SctpPayload payload,
  bool unordered,
  int? unorderedMid,
  int entries,
});

/// TSNs are association-wide. A message can be complete on one stream while
/// a missing TSN on a different stream is still holding up the SACK.
final class ReceiveWindow {
  ReceiveWindow(
    this.streamId,
    int firstTsn,
    this._deliver, {
    this.inboundStreams,
    this.interleaving = false,
    this.maxBufferSize = capacity,
    this.maxMessageSize = sctpMessageLimit,
    this.maxReassemblyQueueEntries = 0,
    this.mtu = sctpMtu,
    this.onMessage,
    this.onNewStream,
    this.applicationBufferedBytes,
    this.onInvalidStream,
  }) : _cumulative = firstTsn - 1,
       // Match Pion getMaxTSNOffset and its 64-bit rounding.
       _distance = ((maxBufferSize * 4 ~/ 500).clamp(2000, 40000) + 63) & ~63,
       _maxAckEntries = min(mtu - 28, 65535 - 16) ~/ 4 {
    RangeError.checkValueInInterval(streamId, 0, 65535, 'streamId');
    RangeError.checkValueInInterval(firstTsn, 0, 0xffffffff, 'firstTsn');
    RangeError.checkValueInInterval(
      maxBufferSize,
      1,
      0xffffffff,
      'maxBufferSize',
    );
    RangeError.checkValueInInterval(
      maxMessageSize,
      1,
      0xffffffff,
      'maxMessageSize',
    );
    RangeError.checkValueInInterval(
      maxReassemblyQueueEntries,
      0,
      0xffffffff,
      'maxReassemblyQueueEntries',
    );
    if (inboundStreams != null) {
      RangeError.checkValueInInterval(
        inboundStreams!,
        1,
        65535,
        'inboundStreams',
      );
    }
    if (mtu < 28) throw ArgumentError.value(mtu, 'mtu');
  }

  static const capacity = 256 * 1024;
  final int streamId;
  final int? inboundStreams;
  final bool interleaving;
  final int maxBufferSize, maxMessageSize, maxReassemblyQueueEntries, mtu;
  final void Function(SctpPayload) _deliver;
  final void Function(int id, SctpPayload payload, bool unordered)? onMessage;
  final bool Function(int id)? onNewStream;
  final void Function(int id)? onInvalidStream;
  final int Function()? applicationBufferedBytes;
  final int _distance, _maxAckEntries;

  // Store disjoint ranges of received TSNs above the cumulative ack. Unwrap
  // serial numbers relative to that ack before comparing range boundaries.
  int _cumulative;
  final _ranges = SplayTreeMap<int, int>();
  final _duplicates = <int>[];
  final _streams = <int, _ReceiveStream>{};
  final _unopened = <int, int>{};
  final _reset = <int>{};
  final _ready = Queue<_Delivery>();
  _Delivery? _deliveringMessage;
  int _buffered = 0;
  int _duplicatesSeen = 0, _dropped = 0;
  bool _delivering = false, _closed = false;

  int get cumulativeTsn => _cumulative.toUnsigned(32);
  int get duplicateTsns => _duplicatesSeen;
  int get droppedChunks => _dropped;
  bool get hasGaps => _ranges.isNotEmpty;
  int get bufferedBytes =>
      _buffered + max(0, applicationBufferedBytes?.call() ?? 0);
  int get receiverWindow => max(0, maxBufferSize - bufferedBytes);

  bool _validStream(int id) =>
      inboundStreams == null ? id == streamId : id < inboundStreams!;

  /// Reopening a reset stream makes later FORWARD-TSN entries applicable.
  void openStream(int id) {
    if (_closed || !_validStream(id)) return;
    _reset.remove(id);
    _streams.putIfAbsent(
      id,
      () => _ReceiveStream(this, id, _unopened.remove(id) ?? 0),
    );
  }

  /// Adds one DATA or I-DATA chunk. True requests an immediate SACK.
  bool add(Chunk chunk) {
    if (_closed) return false;
    final header = interleaving ? 16 : 12;
    if (chunk.type != (interleaving ? Chunk.iData : Chunk.data) ||
        chunk.bytes.length <= header) {
      throw const FormatException('Invalid SCTP DATA type or payload length');
    }

    final tsn = chunk.fields.getUint32(0);
    final delta = (tsn - cumulativeTsn).toSigned(32);
    final position = _cumulative + delta;
    if (delta > _distance) {
      _dropped++;
      return true;
    }
    final lower = _ranges.lastKeyBefore(position + 1);
    if (delta <= 0 || lower != null && _ranges[lower]! >= position) {
      _duplicatesSeen++;
      if (_duplicates.length < _maxAckEntries) _duplicates.add(tsn);
      return true;
    }

    final id = chunk.fields.getUint16(4);
    if (!_validStream(id)) {
      if (inboundStreams == null) {
        throw const FormatException('Unexpected SCTP stream identifier');
      }
      // RFC 9260 section 6.5. Discard the payload but acknowledge its TSN.
      _record(position, lower);
      _dropped++;
      onInvalidStream?.call(id);
      return true;
    }

    final size = chunk.bytes.length - header;
    if (size > maxMessageSize) {
      throw const FormatException('SCTP message too large');
    }
    if (!_streams.containsKey(id)) {
      // Pion accepts a stream on its first fragment. If the accept queue
      // is full, leave this TSN missing so the sender can retry after T3.
      if (onNewStream?.call(id) == false) {
        _dropped++;
        return true;
      }
      if (_closed) return false;
      openStream(id);
    }
    final occupied = bufferedBytes;
    // Like Pion, accept a missing chunk below the highest reported TSN
    // even at a zero window. Limit the temporary overage to one message.
    if (occupied >= maxBufferSize &&
        (lower == _ranges.lastKey() ||
            occupied + size > maxBufferSize + maxMessageSize)) {
      _dropped++;
      return true;
    }
    _streams[id]!.add(chunk, position, header);
    final immediate = chunk.flags & 8 != 0 || delta > 1 || hasGaps;
    _record(position, lower);
    _dispatch();
    return immediate || receiverWindow == 0;
  }

  void _record(int value, int? lower) {
    final upper = _ranges.remove(value + 1) ?? value;
    if (value == _cumulative + 1) {
      _cumulative = upper;
    } else if (lower != null && _ranges[lower] == value - 1) {
      _ranges[lower] = upper;
    } else {
      _ranges[value] = upper;
    }
  }

  void _dispatch() {
    if (_delivering) return;
    _delivering = true;
    try {
      while (_ready.isNotEmpty) {
        final item = _ready.removeFirst();
        _deliveringMessage = item;
        _buffered -= item.payload.bytes.length;
        if (onMessage case final callback?) {
          callback(item.stream.id, item.payload, item.unordered);
        } else {
          _deliver(item.payload);
        }
      }
    } finally {
      _deliveringMessage = null;
      _delivering = false;
    }
  }

  /// Pion charges completed messages to the reassembly queue until read.
  /// A pending read receives a message directly and needs no retained entry.
  void retainMessage() {
    final item = _deliveringMessage!;
    if (maxReassemblyQueueEntries == 0 && item.unorderedMid == null) return;
    item.stream.retain(item);
  }

  /// Match by buffer identity so reading an old stream after a reset cannot
  /// release entries charged to a new stream with the same identifier.
  void consumeMessage(int id, Uint8List bytes) {
    if (maxReassemblyQueueEntries > 0 || interleaving) {
      _streams[id]?.consume(bytes);
    }
  }

  /// Apply an RFC 3758 or RFC 8260 skip. A large jump only visits ranges
  /// actually held by this receiver, never each TSN in the skipped interval.
  void forward(Chunk chunk) {
    if (_closed) return;
    final stride = interleaving ? 8 : 4;
    if (chunk.type != (interleaving ? Chunk.iForwardTsn : Chunk.forwardTsn) ||
        chunk.bytes.length < 4 ||
        (chunk.bytes.length - 4) % stride != 0) {
      throw const FormatException('Invalid SCTP forward TSN');
    }
    final delta = (chunk.fields.getUint32(0) - cumulativeTsn).toSigned(32);
    if (delta <= 0) return;
    final target = _cumulative + delta;
    final bits = interleaving ? 32 : 16;
    final highest = <(int, bool), int>{};
    for (var i = 4; i < chunk.bytes.length; i += stride) {
      final id = chunk.fields.getUint16(i);
      if (!_validStream(id) || _reset.contains(id)) continue;
      final unordered = interleaving && chunk.fields.getUint16(i + 2) & 1 != 0;
      final sequence = interleaving
          ? chunk.fields.getUint32(i + 4)
          : chunk.fields.getUint16(i + 2);
      final key = (id, unordered);
      final last = highest[key];
      if (last == null || (sequence - last).toSigned(bits) > 0) {
        highest[key] = sequence;
      }
    }
    _cumulative = target;
    while (_ranges.isNotEmpty && _ranges.firstKey()! <= _cumulative + 1) {
      _cumulative = max(_cumulative, _ranges.remove(_ranges.firstKey())!);
    }
    for (final entry in highest.entries) {
      final (id, unordered) = entry.key;
      final stream = _streams[id];
      if (stream != null) {
        stream.forward(entry.value, unordered);
      } else if (!unordered) {
        // A stream may lose its first messages before the first DATA arrives.
        // Forwarding alone must not create an accepted stream.
        final next = _unopened[id] ?? 0;
        if ((entry.value - next).toSigned(bits) >= 0) {
          _unopened[id] = (entry.value + 1).toUnsigned(bits);
        }
      }
    }
    if (!interleaving) {
      for (final stream in _streams.values) {
        stream.discardUnorderedThrough(target);
      }
    }
    _dispatch();
  }

  /// The association calls this after the reset request's last TSN has been
  /// acknowledged. An empty list targets every inbound stream (RFC 6525).
  void resetStreams(Iterable<int> ids) {
    final selected = ids.isEmpty ? {..._streams.keys, ..._unopened.keys} : ids;
    for (final id in selected) {
      _unopened.remove(id);
      _buffered -= _streams.remove(id)?.bytes ?? 0;
      _reset.add(id);
    }
  }

  Chunk acknowledgement() {
    final gaps = min(_ranges.length, _maxAckEntries);
    final duplicates = min(_duplicates.length, _maxAckEntries - gaps);
    final sack = Chunk(Chunk.sack, 12 + 4 * (gaps + duplicates));
    final fields = sack.fields
      ..setUint32(0, cumulativeTsn)
      ..setUint32(4, receiverWindow)
      ..setUint16(8, gaps)
      ..setUint16(10, duplicates);
    var offset = 12;
    for (final gap in _ranges.entries.take(gaps)) {
      fields.setUint16(offset, gap.key - _cumulative);
      fields.setUint16(offset + 2, gap.value - _cumulative);
      offset += 4;
    }
    for (final tsn in _duplicates.take(duplicates)) {
      fields.setUint32(offset, tsn);
      offset += 4;
    }
    _duplicates.clear();
    return sack;
  }

  void close() {
    _closed = true;
    _ranges.clear();
    _duplicates.clear();
    _streams.clear();
    _unopened.clear();
    _reset.clear();
    _ready.clear();
    _buffered = 0;
  }
}
