// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'association.dart';

Chunk _parameterChunk(int type, SctpParameter parameter) {
  final bytes = parameter.encode();
  return Chunk(type, bytes.length)..bytes.setAll(0, bytes);
}

final class _Probe {
  final clock = Stopwatch()..start();
  final result = Completer<Duration>();
  late final Timer timer;
}

extension SctpControl on SctpAssociation {
  /// Measure the round trip with a fresh, opaque Heartbeat Info value.
  Future<Duration> heartbeat({Duration? timeout}) {
    if (!isEstablished || _probes.length >= 16) {
      return Future.error(StateError('SCTP heartbeat unavailable'));
    }
    final deadline = timeout ?? _sender!.rto;
    if (deadline <= Duration.zero) {
      return Future.error(ArgumentError('Invalid SCTP heartbeat timeout'));
    }
    var token = (_random32() << 32) | _random32();
    while (_probes.containsKey(token)) {
      token++;
    }
    final probe = _Probe();
    _probes[token] = probe;
    probe.timer = Timer(deadline, () {
      _probes.remove(token);
      probe.result.completeError(TimeoutException('SCTP heartbeat expired'));
    });
    final bytes = (ByteData(8)..setInt64(0, token)).buffer.asUint8List();
    _emit(_parameterChunk(Chunk.heartbeat, SctpParameter(1, bytes)));
    return probe.result.future;
  }

  void _heartbeat(Chunk chunk) {
    if (chunk.bytes.length < 4 ||
        chunk.bytes.length > config.mtu - 16 ||
        chunk.fields.getUint16(0) != 1 ||
        chunk.fields.getUint16(2) != chunk.bytes.length) {
      return;
    }
    if (chunk.type == Chunk.heartbeat) {
      _emit(
        Chunk(Chunk.heartbeatAck, chunk.bytes.length)
          ..bytes.setAll(0, chunk.bytes),
      );
    } else if (chunk.bytes.length == 12) {
      final probe = _probes.remove(chunk.fields.getInt64(4));
      if (probe == null) return;
      probe.timer.cancel();
      final elapsed = probe.clock.elapsed;
      _sender!.updateRtt(elapsed);
      probe.result.complete(elapsed);
    }
  }

  Chunk _cause(int type, int code, List<int> data) {
    final value = Uint8List.fromList(data.take(config.mtu - 20).toList());
    return _parameterChunk(type, SctpParameter(code, value));
  }

  void _errors(Chunk chunk, {required bool fatal}) {
    final List<SctpParameter> causes;
    try {
      causes = SctpParameter.parse(chunk.bytes);
    } on FormatException {
      _invalidPackets++;
      return;
    }
    if (fatal) {
      final first = causes.firstOrNull;
      _fail(SctpError(first?.type ?? 0, first?.value ?? const []));
      return;
    }
    for (final cause in causes) {
      if (cause.type == 3 && _state == SctpState.cookieEchoed) {
        _state = SctpState.cookieWait;
        _remote = null;
        _handshake(_Init.local(config, _tag, _firstTsn).chunk());
      }
      onPeerError?.call(SctpError(cause.type, cause.value));
    }
  }

  void _protocolError(int code, List<int> bytes) {
    _emit(_cause(Chunk.abort, code, bytes));
    _fail(SctpError(code, bytes));
  }

  /// Send a user-initiated ABORT and discard pending data.
  void abort([String reason = '']) {
    if (isClosed) return;
    if (_remote != null) _emit(_cause(Chunk.abort, 12, utf8.encode(reason)));
    close();
  }

  /// Gracefully drain accepted writes, then exchange SHUTDOWN, ACK and
  /// COMPLETE. New writes are rejected as soon as shutdown begins.
  Future<void> shutdown({Duration timeout = const Duration(seconds: 30)}) {
    if (isClosed ||
        _state == SctpState.shutdownPending ||
        _state == SctpState.shutdownSent ||
        _state == SctpState.shutdownAckSent ||
        _state == SctpState.shutdownReceived) {
      return done;
    }
    if (!isEstablished) {
      return Future.error(StateError('SCTP is not established'));
    }
    if (timeout <= Duration.zero) {
      return Future.error(ArgumentError('Invalid SCTP shutdown timeout'));
    }
    _state = SctpState.shutdownPending;
    _shutdownDeadline(timeout);
    _advanceShutdown();
    return done;
  }

  void _shutdownDeadline(Duration limit) {
    _deadline?.cancel();
    _deadline = Timer(
      limit,
      () => _fail(TimeoutException('SCTP shutdown timed out')),
    );
    for (final stream in _streams.values) {
      stream._writes.fail(StateError('SCTP shutdown in progress'));
    }
  }

  void _advanceShutdown() {
    if (_state != SctpState.shutdownPending &&
        _state != SctpState.shutdownReceived) {
      return;
    }
    if (!_sender!.isDrained || _resets.isNotEmpty) return;
    _state = _state == SctpState.shutdownPending
        ? SctpState.shutdownSent
        : SctpState.shutdownAckSent;
    _sendShutdown();
  }

  void _sendShutdown([int retries = 0]) {
    _control?.cancel();
    if (isClosed) return;
    if (retries > 0) _controlRetries++;
    _control = Timer(_backoff(retries), () => _sendShutdown(retries + 1));
    if (_state == SctpState.shutdownSent) {
      final chunk = Chunk(Chunk.shutdown, 4);
      chunk.fields.setUint32(0, _receiver!.cumulativeTsn);
      _emit(chunk);
    } else {
      _emit(Chunk(Chunk.shutdownAck));
    }
  }

  // A transport may stay open after the final packet is lost. Answer a
  // retransmitted SHUTDOWN ACK as an out-of-the-blue packet (RFC 9260 §8.4).
  void _repeatComplete(Uint8List packet) {
    if (_writing || packet.length != 16 || packet[12] != Chunk.shutdownAck) {
      return;
    }
    final chunks = Chunk.parse(
      packet,
      _tag,
      sourcePort: config.remotePort,
      destinationPort: config.localPort,
      zeroChecksum: config.enableZeroChecksum,
    );
    if (chunks.length != 1 || chunks.single.bytes.isNotEmpty) return;
    _writing = true;
    try {
      transmit(
        Chunk.bundle(
          [Chunk(Chunk.shutdownComplete, 0, 1)],
          _tag,
          sourcePort: config.localPort,
          destinationPort: config.remotePort,
        ),
      );
    } catch (_) {
      // The transport can already be gone. Never reopen or fail a closed
      // association because the best-effort response could not be sent.
      _completedShutdown = false;
    } finally {
      _writing = false;
    }
  }

  void _handleShutdown(Chunk c) {
    switch (c.type) {
      case Chunk.shutdown:
        if (c.bytes.length != 4) return;
        if (_state == SctpState.shutdownSent ||
            _state == SctpState.shutdownAckSent) {
          _state = SctpState.shutdownAckSent;
          _sendShutdown();
          return;
        }
        final cumulative = c.fields.getUint32(0);
        final tx = _sender!;
        if ((cumulative - tx.lastTsn).toSigned(32) > 0 ||
            (cumulative - tx.cumulativeTsn).toSigned(32) < 0) {
          return;
        }
        if (isEstablished) _shutdownDeadline(config.handshakeTimeout);
        _state = SctpState.shutdownReceived;
        tx.acknowledgeShutdown(cumulative);
        _advanceShutdown();
      case Chunk.shutdownAck:
        if (c.bytes.isNotEmpty ||
            _state != SctpState.shutdownSent &&
                _state != SctpState.shutdownAckSent) {
          return;
        }
        _emit(Chunk(Chunk.shutdownComplete));
        _completedShutdown = !isClosed;
        _close(null, graceful: true);
      case Chunk.shutdownComplete:
        if (c.bytes.isEmpty && _state == SctpState.shutdownAckSent) {
          _close(null, graceful: true);
        }
    }
  }
}
