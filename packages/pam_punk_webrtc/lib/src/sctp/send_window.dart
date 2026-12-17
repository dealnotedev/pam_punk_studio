// Portions ported from pion/sctp.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import '../data_channel/message.dart';
import 'packet.dart';

final class _InFlight {
  _InFlight(this.chunk);
  final Chunk chunk;
  bool gapAcked = false;
  int missingReports = 0;
  int get size => chunk.bytes.length - 12;
}

/// Bounded loopback sender. Keep selectively acknowledged DATA until its
/// cumulative ACK arrives, as the peer may discard out-of-order chunks.
final class SendWindow {
  SendWindow(this.streamId, int firstTsn, this._credit, this._emit, this._fail)
    : _nextTsn = firstTsn,
      _cumulative = (firstTsn - 1).toUnsigned(32);

  static const _fragment = sctpMtu - 12 - 16;
  static const _maxChunks = 128;
  static const _reserve = (sctpMessageLimit + _fragment - 1) ~/ _fragment;
  final int streamId;
  final void Function(Chunk) _emit;
  final void Function(Object) _fail;
  final _pending = Queue<Chunk>();
  final _sent = <_InFlight>[];
  int _nextTsn;
  int _cumulative;
  int _sequence = 0;
  int _credit;
  int _window = 4;
  int _timeouts = 0;
  Timer? _timer;
  Completer<void>? _capacity;
  bool _pumping = false;
  Object? _closeReason;
  bool get _closed => _closeReason != null;

  int get _queued => _pending.length + _sent.length;

  Future<void> send(SctpPayload payload) {
    final bytes = payload.bytes;
    if (bytes.isEmpty || bytes.length > sctpMessageLimit) {
      return Future.error(ArgumentError('Invalid SCTP message size'));
    }
    if (_closed) return Future.error(_closeReason!);
    if (_capacity != null) {
      return Future.error(StateError('SCTP send queue full'));
    }
    for (var start = 0; start < bytes.length; start += _fragment) {
      final end = min(start + _fragment, bytes.length);
      // Request an immediate SACK for the last fragment of each message.
      final flags = (start == 0 ? 2 : 0) | (end == bytes.length ? 9 : 0);
      final chunk = Chunk(Chunk.data, 12 + end - start, flags);
      chunk.fields
        ..setUint32(0, _nextTsn)
        ..setUint16(4, streamId)
        ..setUint16(6, _sequence)
        ..setUint32(8, payload.ppid);
      chunk.bytes.setRange(12, chunk.bytes.length, bytes, start);
      _pending.add(chunk);
      _nextTsn = (_nextTsn + 1).toUnsigned(32);
    }
    _sequence = (_sequence + 1).toUnsigned(16);
    _pump();
    // A synchronous DTLS write failure closes the association inside _emit.
    if (_closed) return Future.error(_closeReason!);
    if (_queued > _maxChunks - _reserve) {
      _capacity = Completer<void>();
      return _capacity!.future;
    }
    return Future.value();
  }

  int get _outstanding {
    var total = 0;
    for (final item in _sent) {
      if (!item.gapAcked) total += item.size;
    }
    return total;
  }

  void _pump() {
    if (_closed || _pumping) return;
    _pumping = true;
    try {
      while (_pending.isNotEmpty && _sent.length < _window) {
        if (_pending.first.bytes.length - 12 > _credit - _outstanding) break;
        final chunk = _pending.removeFirst();
        _sent.add(_InFlight(chunk));
        _emit(chunk);
      }
      if (_queued > 0) {
        // Also arm the timer when blocked on a zero receive window.
        _timer ??= Timer(
          Duration(milliseconds: 250 << min(3, _timeouts)),
          _retry,
        );
      }
      if (_queued <= _maxChunks ~/ 2) {
        _capacity?.complete();
        _capacity = null;
      }
    } finally {
      _pumping = false;
    }
  }

  void _retry() {
    _timer = null;
    if (++_timeouts > 7) {
      _fail(TimeoutException('SCTP DATA acknowledgement timed out'));
      return;
    }
    _window = 1;
    if (_sent.isEmpty) _sent.add(_InFlight(_pending.removeFirst()));
    _emit(_sent.first.chunk);
    _pump();
  }

  void acknowledge(Chunk sack) {
    if (sack.bytes.length < 12 || _closed) return;
    final fields = sack.fields;
    final cumulative = fields.getUint32(0);
    final advance = (cumulative - _cumulative).toSigned(32);
    final gaps = fields.getUint16(8);
    final duplicates = fields.getUint16(10);
    if (advance < 0 ||
        advance > _sent.length ||
        sack.bytes.length != 12 + 4 * (gaps + duplicates)) {
      return;
    }
    // Validate all ranges before changing sender state. Gap offsets start
    // at one relative to the new cumulative acknowledgement.
    final acked = Uint8List(_sent.length - advance);
    var last = 0;
    for (var i = 0; i < gaps; i++) {
      final start = fields.getUint16(12 + 4 * i);
      final end = fields.getUint16(14 + 4 * i);
      if (start <= last || start > end || end > acked.length) return;
      acked.fillRange(start - 1, end, 1);
      last = end;
    }
    _credit = fields.getUint32(4);
    if (advance > 0) {
      _cumulative = cumulative;
      _sent.removeRange(0, advance);
      _timer?.cancel();
      _timer = null;
      _timeouts = 0;
      _window = min(24, _window + 1);
    }
    // Three reports of a new higher TSN trigger an early retransmission.
    var newHigher = false;
    final retry = <Chunk>[];
    for (var i = _sent.length - 1; i >= 0; i--) {
      final item = _sent[i];
      if (acked[i] == 1) {
        if (!item.gapAcked) newHigher = true;
        item.gapAcked = true;
      } else {
        item.gapAcked = false;
        if (newHigher && ++item.missingReports == 3) retry.add(item.chunk);
      }
    }
    if (retry.isNotEmpty) {
      _window = max(4, _window ~/ 2);
      for (final chunk in retry.reversed) {
        _emit(chunk);
      }
    }
    _pump();
  }

  void close([Object? error]) {
    _closeReason ??= error ?? StateError('SCTP send queue closed');
    _timer?.cancel();
    _pending.clear();
    _sent.clear();
    _capacity?.completeError(_closeReason!);
    _capacity = null;
  }
}
