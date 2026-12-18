// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'association.dart';

final class _Reset {
  _Reset(this.sequence, this.id) {
    result.future.ignore();
  }
  final int sequence, id;
  final result = Completer<void>();
  Timer? timer;
  Chunk? chunk;
  int retries = 0;
}

typedef _RemoteReset = ({int lastTsn, List<int> ids});

/// RFC 6525 outgoing SSN resets. Keep only one request on the wire. A
/// retransmitted request must receive the same answer without resetting a
/// freshly reopened stream a second time.
extension SctpReconfiguration on SctpAssociation {
  Future<void> resetStream(int id) {
    if (!isEstablished || _metadata?.streamReset != true) {
      return Future.error(StateError('SCTP stream reset unavailable'));
    }
    final stream = _streams[id];
    if (stream == null || id >= _metadata!.outboundStreams) {
      return Future.error(StateError('Unknown outgoing SCTP stream'));
    }
    if (stream._closing != null) return stream._closing!;
    final request = _Reset(_nextRsn, id);
    _nextRsn = (_nextRsn + 1).toUnsigned(32);
    _resets[request.sequence] = request;
    stream._writeClosed = true;
    stream._writes.fail(StateError('SCTP stream closing'));
    stream._closing = request.result.future;
    _flushResets();
    return request.result.future;
  }

  void _flushResets() {
    if (_resets.isEmpty || isClosed) return;
    final reset = _resets.values.first;
    if (reset.chunk != null || !_sender!.isStreamDrained(reset.id)) return;
    final value = Uint8List(14);
    ByteData.sublistView(value)
      ..setUint32(0, reset.sequence)
      ..setUint32(4, (_peerRsn - 1).toUnsigned(32))
      ..setUint32(8, _sender!.lastTsn)
      ..setUint16(12, reset.id);
    reset.chunk = _parameterChunk(Chunk.reconfig, SctpParameter(13, value));
    _armReset(reset);
    _emit(reset.chunk!);
  }

  void _armReset(_Reset reset, {bool inProgress = false}) {
    reset.timer?.cancel();
    reset.timer = Timer(_backoff(reset.retries), () {
      if (isClosed || !_resets.containsKey(reset.sequence)) return;
      if (!inProgress && ++reset.retries > config.maxControlRetransmissions) {
        _fail(TimeoutException('SCTP stream reset timed out'));
        return;
      }
      _controlRetries++;
      _armReset(reset);
      _emit(reset.chunk!);
    });
  }

  void _reconfigure(Chunk chunk) {
    final List<SctpParameter> params;
    try {
      params = SctpParameter.parse(chunk.bytes);
    } on FormatException {
      _invalidPackets++;
      return;
    }
    if (params.isEmpty ||
        params.length > 2 ||
        params.any(
          (p) =>
              p.type == 13 && (p.value.length < 12 || p.value.length.isOdd) ||
              p.type == 16 && p.value.length != 8 && p.value.length != 16,
        )) {
      _invalidPackets++;
      return;
    }
    for (final p in params) {
      final f = ByteData.sublistView(p.value);
      if (p.type == 13) {
        final seq = f.getUint32(0), last = f.getUint32(8);
        if (_recentResets.containsKey(seq)) {
          _replyReset(seq, _recentResets[seq]!);
          continue;
        }
        if (_pendingResets.containsKey(seq)) {
          _replyReset(seq, 6);
          continue;
        }
        if (seq != _peerRsn) {
          _replyReset(seq, 5);
          continue;
        }
        if (_pendingResets.length >= 16) {
          _replyReset(seq, 4);
          continue;
        }
        final ids = <int>{
          for (var i = 12; i < p.value.length; i += 2) f.getUint16(i),
        }.toList();
        _peerRsn = (_peerRsn + 1).toUnsigned(32);
        _pendingResets[seq] = (lastTsn: last, ids: ids);
        _processResets();
        if (_pendingResets.containsKey(seq)) _replyReset(seq, 6);
      } else if (p.type == 16) {
        final seq = f.getUint32(0), result = f.getUint32(4);
        final reset = _resets[seq];
        if (reset == null || reset.chunk == null) continue;
        if (result == 6) {
          _armReset(reset, inProgress: true);
          continue;
        }
        reset.timer?.cancel();
        _resets.remove(seq);
        final stream = _streams[reset.id];
        if (result == 1 || result == 0) {
          _sender!.resetStream(reset.id);
          if (stream != null) {
            stream._resetConfirmed = true;
            _forgetIfClosed(stream);
          }
          reset.result.complete();
        } else {
          if (stream != null) {
            stream._writeClosed = false;
            stream._closing = null;
          }
          reset.result.completeError(
            StateError('SCTP reset rejected ($result)'),
          );
        }
        _flushResets();
        _advanceShutdown();
      } else if (p.value.length >= 4) {
        _replyReset(f.getUint32(0), 2);
      }
    }
  }

  void _forgetIfClosed(SctpStream s) {
    if (s._readClosed && s._resetConfirmed && identical(_streams[s.id], s)) {
      _streams.remove(s.id);
      _accepted.remove(s);
    }
  }

  void _processResets() {
    while (_pendingResets.isNotEmpty && !isClosed) {
      final seq = _pendingResets.keys.first;
      final pending = _pendingResets[seq]!;
      if ((pending.lastTsn - _receiver!.cumulativeTsn).toSigned(32) > 0) return;
      _pendingResets.remove(seq);
      if (_recentResets.length >= 32) {
        _recentResets.remove(_recentResets.keys.first);
      }
      _recentResets[seq] = 1;
      _receiver!.resetStreams(pending.ids);
      final ids = pending.ids.isEmpty ? _streams.keys.toList() : pending.ids;
      for (final id in ids) {
        final s = _streams[id];
        if (s != null) {
          s._resetIncoming();
          _forgetIfClosed(s);
        }
        onStreamReset?.call(id);
      }
      _replyReset(seq, 1);
    }
  }

  void _replyReset(int seq, int result) {
    final bytes = Uint8List(8);
    ByteData.sublistView(bytes)
      ..setUint32(0, seq)
      ..setUint32(4, result);
    _emit(_parameterChunk(Chunk.reconfig, SctpParameter(16, bytes)));
  }
}
