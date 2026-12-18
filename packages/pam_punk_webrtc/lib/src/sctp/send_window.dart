// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import '../data_channel/message.dart';
import 'packet.dart';

part 'congestion.dart';
part 'send_recovery.dart';
part 'send_scheduler.dart';
part 'sender_options.dart';

/// A single association's pending and flight queues. Payload storage remains
/// bounded even when the peer gap-acks data but never advances its cumulative
/// TSN. Retaining selectively acknowledged fragments allows SACK reneging.
final class SendWindow {
  SendWindow(
    this.streamId,
    int firstTsn,
    this._credit,
    this._emit,
    this._fail, {
    this.mtu = sctpMtu,
    int maxMessageSize = sctpMessageLimit,
    this.interleaving = false,
    this.forwardTsn = false,
    this.options = const SctpSenderOptions.legacy(),
    this.emitBatch,
    this.onProgress,
    this._monotonicMicros,
    Timer Function(Duration, void Function())? createTimer,
  }) : _timer = createTimer ?? Timer.new,
       _nextTsn = firstTsn,
       _cumulative = (firstTsn - 1).toUnsigned(32),
       _minRttTsn = firstTsn,
       _maxMessageSize = maxMessageSize {
    options.validate();
    RangeError.checkValueInInterval(streamId, 0, 65534, 'streamId');
    RangeError.checkValueInInterval(mtu, 36, 65532, 'mtu');
    RangeError.checkValueInInterval(firstTsn, 0, 0xffffffff, 'firstTsn');
    setMaxMessageSize(maxMessageSize);
    _cc = _Congestion(options, mtu, _credit);
    _rack = _Rack(options);
    _pending = _Pending(interleaving, options);
  }

  final int streamId, mtu;
  final bool interleaving, forwardTsn;
  final SctpSenderOptions options;
  final void Function(Chunk) _emit;
  final void Function(Object) _fail;
  final void Function(List<Chunk>)? emitBatch;
  final void Function()? onProgress;

  final _clock = Stopwatch()..start();
  // Deterministic simulations advance both the clock and timers together.
  final int Function()? _monotonicMicros;
  final Timer Function(Duration, void Function()) _timer;
  int get _now => _monotonicMicros?.call() ?? _clock.elapsedMicroseconds;
  late final _Congestion _cc;
  late final _Rack _rack;
  final _tail = _TailRecovery();
  late final _Pending _pending;
  final _sent = <_Fragment>[];
  final _timed = <_Message>{};
  final _sequences = <int, int>{};
  final _perStream = <int, int>{}, _counts = <int, int>{};

  int _nextTsn, _cumulative, _minRttTsn, _maxMessageSize;
  int _credit, _outstanding = 0, _buffered = 0, _retained = 0;
  int _cumulativeAckedBytes = 0;
  int _timeouts = 0, _strikes = 0, _fast = 0, _rackRetries = 0, _probes = 0;
  int _retransmissions = 0, _abandoned = 0;
  Timer? _t3, _probeTimer, _rackTimer, _expiryTimer;
  int? _expiry;
  bool _pumping = false, _pumpAgain = false, _sendForward = false;
  Object? _error;
  Completer<void>? _capacity;

  int get cumulativeTsn => _cumulative;
  int get lastTsn => (_nextTsn - 1).toUnsigned(32);
  bool get isDrained => _sent.isEmpty && _pending.isEmpty;
  bool isStreamDrained(int id) => !_counts.containsKey(id);
  int get bufferedAmount => _buffered;
  int bufferedAmountFor(int id) => _perStream[id] ?? 0;
  SctpSenderStats get stats => SctpSenderStats._(this);
  int get _gapAckedBytes {
    var bytes = 0;
    for (final f in _sent) {
      if (f.acked && !f.message.abandoned) bytes += f.size;
    }
    return bytes;
  }

  int get cwnd => _cc.cwnd;
  int get rwnd => max(0, _credit - _outstanding);
  Duration get rto => Duration(microseconds: _cc.rto);
  Duration get srtt => Duration(microseconds: _cc.srtt);
  bool get isWritable => _capacity == null && _error == null;
  Future<void> get writable => _error == null
      ? _capacity?.future ?? Future.value()
      : Future.error(_error!);

  void setMaxMessageSize(int bytes) {
    _maxMessageSize = RangeError.checkValueInInterval(
      bytes,
      1,
      0xffffffff,
      'maxMessageSize',
    );
  }

  void updateRtt(Duration sample) {
    if (sample.isNegative || _error != null) return;
    _cc.sample(sample.inMicroseconds);
    if (options.rack) _rack.sample(_now, max(1, sample.inMicroseconds));
  }

  void resetStream(int id) {
    if (!isStreamDrained(id)) {
      throw StateError('SCTP stream $id is still draining');
    }
    _sequences.remove(id);
    _sequences.remove(id | 0x10000);
  }

  int get _header => interleaving ? 16 : 12;
  int get _fragment => (mtu - 16 - _header) & ~3;
  int get _queued => _pending.length + _sent.length;
  int get _chunkLimit =>
      options.transportChunkLimit?.call().clamp(1, options.maxBufferedChunks) ??
      options.maxBufferedChunks;
  bool get _full {
    if (options.blockWrite && _pending.isNotEmpty) return true;
    if (options._legacy) {
      final reserve = (_maxMessageSize + _fragment - 1) ~/ _fragment;
      return _queued > max(0, 128 - reserve);
    }
    return _retained >= options.maxBufferedBytes || _queued >= _chunkLimit;
  }

  void _releaseCapacity() {
    if (_capacity == null || options.blockWrite && _pending.isNotEmpty) return;
    final drained = options._legacy
        ? _queued <= 64
        : _retained <= options.maxBufferedBytes ~/ 2 &&
              _queued <= _chunkLimit ~/ 2;
    if (drained || options.blockWrite && !_full) {
      _capacity?.complete();
      _capacity = null;
    }
  }

  /// Admission copies the payload before the first transmit callback. The
  /// future signals capacity for the next write, never remote delivery.
  Future<void> send(
    SctpPayload payload, {
    int? streamId,
    bool unordered = false,
    int? maxRetransmits,
    Duration? maxLifetime,
    int priority = 1,
  }) {
    final bytes = payload.bytes;
    final id = streamId ?? this.streamId;
    if (bytes.isEmpty || bytes.length > _maxMessageSize) {
      return Future.error(ArgumentError('Invalid SCTP message size'));
    }
    if (id < 0 ||
        id > 65534 ||
        payload.ppid < 0 ||
        payload.ppid > 0xffffffff ||
        maxRetransmits != null &&
            (maxRetransmits < 0 ||
                maxRetransmits > 0xffffffff ||
                maxLifetime != null) ||
        maxLifetime != null &&
            (maxLifetime.isNegative ||
                maxLifetime.inMilliseconds > 0xffffffff) ||
        priority < 0 ||
        priority > 65535) {
      return Future.error(ArgumentError('Invalid SCTP send options'));
    }
    if (_error != null) return Future.error(_error!);
    if (_capacity != null) {
      return Future.error(StateError('SCTP send queue full'));
    }

    // DCEP always uses reliable, ordered delivery (RFC 8832).
    if (payload.ppid == 50) unordered = false;
    final partial = forwardTsn && payload.ppid != 50;
    final key = interleaving && unordered ? id | 0x10000 : id;
    final sequence = _sequences[key] ?? 0;
    if (interleaving || !unordered) {
      _sequences[key] = (sequence + 1).toUnsigned(interleaving ? 32 : 16);
    }
    final message = _Message(
      id,
      sequence,
      priority,
      unordered,
      partial ? maxRetransmits : null,
      partial ? maxLifetime?.inMicroseconds : null,
    );
    var count = 0;
    for (var offset = 0; offset < bytes.length; offset += _fragment) {
      final end = min(offset + _fragment, bytes.length);
      final flags =
          (unordered ? 4 : 0) |
          (offset == 0 ? 2 : 0) |
          (end == bytes.length ? (options._legacy ? 9 : 1) : 0);
      final chunk = Chunk(
        interleaving ? Chunk.iData : Chunk.data,
        _header + end - offset,
        flags,
      );
      chunk.fields.setUint16(4, id);
      if (interleaving) {
        chunk.fields
          ..setUint32(8, sequence)
          ..setUint32(12, count == 0 ? payload.ppid : count);
      } else {
        chunk.fields
          ..setUint16(6, sequence)
          ..setUint32(8, payload.ppid);
      }
      chunk.bytes.setRange(_header, chunk.bytes.length, bytes, offset);
      _pending.add(_Fragment(message, chunk, end - offset));
      count++;
    }
    _counts[id] = (_counts[id] ?? 0) + count;
    _retain(message.stream, bytes.length);
    _retained += bytes.length;
    _pump();
    if (_error != null) return Future.error(_error!);
    if (_full) _capacity ??= Completer<void>();
    return writable;
  }

  void _retain(int id, int delta) {
    _buffered += delta;
    final size = bufferedAmountFor(id) + delta;
    if (size == 0) {
      _perStream.remove(id);
    } else {
      _perStream[id] = size;
    }
  }

  void _forget(_Fragment f) {
    if (f.message.partial) f.message.inFlight.remove(f);
    if (f.message.lifetime != null && f.chunk.flags & 1 != 0) {
      _timed.remove(f.message);
    }
    _retained -= f.size;
    final id = f.message.stream;
    final count = _counts[id]! - 1;
    if (count == 0) {
      _counts.remove(id);
    } else {
      _counts[id] = count;
    }
  }

  void _pump() {
    if (_error != null) return;
    if (_pumping) {
      _pumpAgain = true;
      return;
    }
    _pumping = true;
    try {
      do {
        _pumpAgain = false;
        final chunks = _gather(_now);
        _armTimers(chunks.isNotEmpty);
        if (chunks.isNotEmpty) {
          if (emitBatch != null) {
            emitBatch!(chunks);
          } else {
            for (final chunk in chunks) {
              if (_error != null) break;
              _emit(chunk);
            }
          }
        }
        _releaseCapacity();
      } while (_pumpAgain && _error == null);
    } catch (error) {
      _failWith(error);
    } finally {
      _pumping = false;
    }
  }

  void _failWith(Object error) {
    if (_error != null) return;
    close(error);
    _fail(error);
  }

  bool _haveRetries = false, _probed = false;
  int _legacyPackets = 4;

  List<Chunk> _gather(int now) {
    final chunks = <Chunk>[];
    final limit = options._legacy ? _legacyPackets : _chunkLimit;
    var budget = _tail.budget(now, mtu);
    var packetSize = 0;
    bool fits(_Fragment f) {
      final header = packetSize == 0 || packetSize + f.wireSize > mtu;
      final cost = f.wireSize + (header ? 12 : 0);
      if (chunks.isNotEmpty && budget < cost) return false;
      budget -= cost;
      packetSize = header ? cost : packetSize + cost;
      return true;
    }

    if (_haveRetries) {
      _haveRetries = false;
      var allowance = min(cwnd, rwnd);
      var fastWindow = max(mtu, options.fastRetransmitWindow) - 12;
      for (final f in _sent) {
        final retry = f.retry;
        if (retry == null || f.acked || f.message.abandoned) continue;
        // The fast retransmission budget is independent of cwnd. The
        // oldest lost DATA must also cross a zero receiver window.
        if (options.transportChunkLimit != null && chunks.length >= limit ||
            retry == _Retry.fast && fastWindow < f.wireSize ||
            retry != _Retry.fast && chunks.isNotEmpty && allowance < f.size ||
            !fits(f)) {
          _haveRetries = true;
          break;
        }
        if (retry == _Retry.fast) {
          _fast++;
          fastWindow -= f.wireSize;
        } else {
          if (retry == _Retry.rack) _rackRetries++;
          allowance -= f.size;
        }
        f.retry = null;
        f.sends++;
        f.sentAt = now;
        _retransmissions++;
        chunks.add(f.chunk);
      }
    }

    // Forward progress must not depend on credit for an abandoned message.
    if (_sendForward) {
      _sendForward = false;
      final control = _forwardChunk();
      if (control != null) chunks.add(control);
    }

    while (_pending.isNotEmpty && _sent.length < limit) {
      final f = _pending.first;
      final probe = _sent.isEmpty && (!options._legacy || _strikes > 0);
      if (_outstanding + f.size > cwnd ||
          (!probe && f.size > rwnd) ||
          !fits(f)) {
        break;
      }
      _pending.pop();
      f.chunk.fields.setUint32(0, _nextTsn);
      _nextTsn = (_nextTsn + 1).toUnsigned(32);
      f.sentAt = now;
      f.sends = 1;
      _outstanding += f.size;
      _sent.add(f);
      if (f.message.partial) f.message.inFlight.add(f);
      if (f.message.lifetime != null && f.message.expires == null) {
        _timed.add(f.message);
        f.message.expires = now + f.message.lifetime!;
        _scheduleExpiry(f.message.expires!);
      }
      chunks.add(f.chunk);
    }
    return chunks;
  }

  /// A SHUTDOWN carries a cumulative acknowledgement but no gap reports
  /// or change of advertised receiver credit.
  void acknowledgeShutdown(int cumulativeTsn) {
    _ack(cumulativeTsn, null, null, false);
  }

  void acknowledge(Chunk sack) {
    if (_error != null || sack.bytes.length < 12) return;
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

    // Validate the entire SACK before changing timers, counters or credit.
    final acked = Uint8List(_sent.length - advance);
    var last = 0;
    for (var i = 0; i < gaps; i++) {
      final start = fields.getUint16(12 + 4 * i);
      final end = fields.getUint16(14 + 4 * i);
      if (start <= last || start > end || end > acked.length) return;
      acked.fillRange(start - 1, end, 1);
      last = end;
    }
    _ack(cumulative, fields.getUint32(4), acked, duplicates != 0);
  }

  void _ack(int cumulative, int? credit, Uint8List? gaps, bool duplicates) {
    if (_error != null) return;
    final advance = (cumulative - _cumulative).toSigned(32);
    if (advance < 0 || advance > _sent.length) return;
    _credit = credit ?? _credit;
    final now = _now;
    _Fragment? newest;
    var ackBytes = 0;
    var highest = cumulative;
    var highestGap = cumulative;
    var firstOutstanding = true;
    var restart = false;

    for (var i = 0; i < _sent.length; i++) {
      final f = _sent[i];
      final ack =
          i < advance || (gaps == null ? f.acked : gaps[i - advance] != 0);
      if (ack && i >= advance) highestGap = f.tsn;
      if (!f.acked && !f.message.abandoned && firstOutstanding) {
        firstOutstanding = false;
        restart = ack;
      }
      if (ack != f.acked && !f.message.abandoned) {
        f.retry = null;
        final delta = ack ? -f.size : f.size;
        _outstanding += delta;
        _retain(f.message.stream, delta);
        if (ack) {
          ackBytes += f.size;
          if (i >= advance) highest = f.tsn;
          if (newest == null || newest.sentAt < f.sentAt) newest = f;
          // Karn's algorithm. Sample at most once per flight.
          if (f.sends == 1 && (f.tsn - _minRttTsn).toSigned(32) >= 0) {
            _minRttTsn = _nextTsn;
            updateRtt(Duration(microseconds: now - f.sentAt));
          }
        }
      }
      f.acked = ack;
      if (i < advance) {
        if (!f.message.abandoned) _cumulativeAckedBytes += f.size;
        _forget(f);
      }
    }
    if (restart || advance > 0) {
      _t3?.cancel();
      _t3 = null;
      _strikes = 0;
    }
    if (advance > 0) {
      _cumulative = cumulative;
      _sent.removeRange(0, advance);
      _cc.advance(cumulative, ackBytes, backlogged: _pending.isNotEmpty);
      _legacyPackets = min(24, _legacyPackets + 1);
      if (forwardTsn && _sent.isNotEmpty && _sent.first.message.abandoned) {
        _sendForward = true;
      }
    }
    if (gaps != null) {
      _detectFastLoss(now, highest, highestGap, advance > 0);
    }
    if (options.rack) {
      _rack.delivered(
        now,
        newest,
        _cc.srtt,
        duplicates: duplicates,
        recovering: _cc.recovering,
        hasFlight: _sent.isNotEmpty,
      );
      _checkRack(now);
    }
    if (advance > 0 || newest != null) {
      _tail.acknowledge(cumulative);
      _probed = false;
      _probeTimer?.cancel();
      _probeTimer = null;
    }
    _pump();
    _notifyProgress();
  }

  void _notifyProgress() {
    if (_error != null) return;
    try {
      onProgress?.call();
    } catch (error) {
      _failWith(error);
    }
  }

  void close([Object? error]) {
    if (_error != null) return;
    _error = error ?? StateError('SCTP send queue closed');
    _t3?.cancel();
    _probeTimer?.cancel();
    _rackTimer?.cancel();
    _expiryTimer?.cancel();
    _clock.stop();
    _pending.clear();
    _sent.clear();
    _timed.clear();
    _counts.clear();
    _perStream.clear();
    _sequences.clear();
    _outstanding = _buffered = _retained = 0;
    _capacity?.completeError(_error!);
    _capacity = null;
  }
}
