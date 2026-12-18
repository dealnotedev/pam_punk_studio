// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'association.dart';

/// One complete user message. The receiver owns the payload snapshot.
typedef SctpMessage = ({int ppid, Uint8List bytes, bool unordered});

enum SctpStreamState { open, closing, closed }

/// An SCTP stream supports one pending read, ordered or unordered writes,
/// mutable deadlines, per-stream buffer notifications and a two-sided reset.
final class SctpStream {
  SctpStream._(this._association, this.id, this.defaultPayloadType);
  final SctpAssociation _association;
  SctpAssociation get association => _association;

  /// Optional synchronous protocol demultiplexer. Returning true consumes
  /// a message before it enters the application read queue.
  bool Function(SctpMessage)? interceptMessage;
  int get pendingMessages => _ordered.length + _unorderedQueue.length;

  /// Inbound EOF is independent of application reads. A stream protocol can
  /// reciprocate a reset even if its consumer is paused or has never read.
  Completer<void>? _incomingEnd;
  Future<void> get incomingDone {
    if (_error != null) return Future.error(_error!);
    if (_readClosed) return Future.value();
    return (_incomingEnd ??= Completer<void>()).future;
  }

  final int id;
  int defaultPayloadType;

  final _ordered = Queue<SctpMessage>(), _unorderedQueue = Queue<SctpMessage>();
  Iterable<SctpMessage> get _messages => _unorderedQueue.followedBy(_ordered);
  final _reads = _Deadline<SctpMessage?>('read');
  final _writes = _Deadline<void>('write');
  bool _resetConfirmed = false,
      _readClosed = false,
      _writeClosed = false,
      _above = false;
  Object? _error;
  Future<void>? _closing;
  int _threshold = 0, _priority = 1;
  int? _maxRetransmits;
  Duration? _maxLifetime;
  bool _unordered = false;
  void Function()? onBufferedAmountLow;

  SctpStreamState get state => _error != null || _readClosed && _writeClosed
      ? SctpStreamState.closed
      : _writeClosed || _readClosed
      ? SctpStreamState.closing
      : SctpStreamState.open;
  int get bufferedAmount => identical(_association._streams[id], this)
      ? _association._sender?.bufferedAmountFor(id) ?? 0
      : 0;
  int get bufferedAmountLowThreshold => _threshold;
  set bufferedAmountLowThreshold(int value) {
    _threshold = RangeError.checkNotNegative(value);
    _above = bufferedAmount > value;
  }

  int get priority => _priority;
  set priority(int value) =>
      _priority = RangeError.checkValueInInterval(value, 1, 65535);
  bool get unordered => _unordered;
  int? get maxRetransmits => _maxRetransmits;
  Duration? get maxLifetime => _maxLifetime;

  void setReliabilityParams({
    bool unordered = false,
    int? maxRetransmits,
    Duration? maxLifetime,
  }) {
    if (maxRetransmits != null && maxLifetime != null ||
        maxRetransmits != null &&
            (maxRetransmits < 0 || maxRetransmits > 0xffffffff) ||
        maxLifetime != null &&
            (maxLifetime.isNegative ||
                maxLifetime.inMilliseconds > 0xffffffff)) {
      throw ArgumentError('Invalid SCTP partial reliability options');
    }
    _unordered = unordered;
    _maxRetransmits = maxRetransmits;
    _maxLifetime = maxLifetime;
  }

  void setDeadline(DateTime? value) {
    setReadDeadline(value);
    setWriteDeadline(value);
  }

  /// Interrupt a pending read without discarding other queued messages.
  void cancelRead(Object reason) => _reads.fail(reason);

  void setReadDeadline(DateTime? value) => _reads.set(value);
  void setWriteDeadline(DateTime? value) => _writes.set(value);

  /// Returns null after draining complete messages on an incoming stream
  /// reset or graceful association shutdown.
  Future<SctpMessage?> read() async {
    if (_error != null) throw _error!;
    final queue = _unorderedQueue.isNotEmpty ? _unorderedQueue : _ordered;
    if (queue.isNotEmpty) {
      final next = queue.removeFirst();
      if (!_readClosed && identical(_association._streams[id], this)) {
        _association._receiver?.consumeMessage(id, next.bytes);
        _association._consumed(next.bytes.length);
      }
      return next;
    }
    if (_readClosed) return null;
    _reads.check();
    return _reads.wait();
  }

  Future<void> write(Uint8List bytes, {int? ppid}) async {
    final a = _association;
    final tx = a._sender;
    if (_error != null) throw _error!;
    if (!a.isEstablished ||
        _writeClosed ||
        tx == null ||
        id >= a.metadata!.outboundStreams) {
      throw StateError('SCTP stream is not writable');
    }
    _writes.check();
    while (!tx.isWritable) {
      final waiting = _writes.wait();
      final waiter = _writes.pending!;
      unawaited(
        tx.writable.then(
          (_) {
            if (_writes.pending == waiter) _writes.complete(null);
          },
          onError: (Object e) {
            if (_writes.pending == waiter) _writes.fail(e);
          },
        ),
      );
      await waiting;
      _writes.check();
      if (!identical(a._sender, tx) || !a.isEstablished || _writeClosed) {
        throw StateError('SCTP write interrupted');
      }
    }
    final sent = tx.send(
      (ppid: ppid ?? defaultPayloadType, bytes: bytes),
      streamId: id,
      unordered: _unordered,
      maxRetransmits: _maxRetransmits,
      maxLifetime: _maxLifetime,
      priority: _priority,
    );
    _above = bufferedAmount > _threshold;
    await sent;
  }

  /// Stop accepting new writes and request an outgoing SSN reset. The
  /// returned future completes on the peer's reconfiguration response.
  Future<void> close() {
    if (_closing != null) return _closing!;
    if (_error != null || !identical(_association._streams[id], this)) {
      return Future.value();
    }
    return _association.resetStream(id);
  }

  void _push(SctpMessage message) {
    if (_readClosed || _error != null) return;
    if (interceptMessage?.call(message) == true) return;
    if (_readClosed || _error != null) return;
    if (_reads.pending != null) {
      _reads.complete(message);
      return;
    }
    _association._applicationBytes += message.bytes.length;
    _association._receiver?.retainMessage();
    (message.unordered ? _unorderedQueue : _ordered).add(message);
  }

  void _progress() {
    if (_above && bufferedAmount <= _threshold) {
      _above = false;
      onBufferedAmountLow?.call();
    }
  }

  void _resetIncoming() {
    if (_readClosed) return;
    _readClosed = true;
    _incomingEnd?.complete();
    _reads.complete(null);
    // A reset detaches queued messages from the association window. The
    // application can still drain this handle without charging a new stream.
    if (_messages.isNotEmpty) {
      _association._consumed(
        _messages.fold<int>(0, (n, m) => n + m.bytes.length),
      );
    }
  }

  void _restart(Object reason) {
    _unorderedQueue.clear();
    _ordered.clear();
    _writes.fail(reason);
  }

  void _finish(Object reason) {
    if (!_readClosed) _incomingEnd?.complete();
    _readClosed = true;
    _writeClosed = true;
    _reads.complete(null);
    _writes.fail(reason);
  }

  void _terminate(Object reason) {
    if (!_readClosed) _incomingEnd?.completeError(reason);
    _error = reason;
    _unorderedQueue.clear();
    _ordered.clear();
    _reads.fail(reason);
    _writes.fail(reason);
  }
}

final class _Deadline<T> {
  _Deadline(this.name);
  final String name;
  DateTime? at;
  Timer? timer;
  Completer<T>? pending;

  void check() {
    if (pending != null) throw StateError('An SCTP $name is already pending');
    if (at?.isAfter(DateTime.now()) == false) {
      throw TimeoutException('SCTP $name deadline');
    }
  }

  Future<T> wait() {
    final c = pending = Completer<T>();
    set(at);
    return c.future;
  }

  void set(DateTime? value) {
    timer?.cancel();
    at = value;
    if (value == null || pending == null) return;
    final remaining = value.difference(DateTime.now()).inMicroseconds;
    timer = Timer(Duration(milliseconds: (remaining + 999) ~/ 1000), () {
      if (value.isAfter(DateTime.now())) {
        set(value);
      } else {
        fail(TimeoutException('SCTP $name deadline'));
      }
    });
  }

  void complete(T value) {
    timer?.cancel();
    pending?.complete(value);
    pending = null;
  }

  void fail(Object cause) {
    timer?.cancel();
    pending?.completeError(cause);
    pending = null;
  }
}

extension SctpStreams on SctpAssociation {
  SctpStream openStream(int id, {int defaultPayloadType = 0}) {
    if (!isEstablished) throw StateError('SCTP is not established');
    RangeError.checkValueInInterval(
      id,
      0,
      _metadata!.outboundStreams - 1,
      'id',
    );
    RangeError.checkValueInInterval(
      defaultPayloadType,
      0,
      0xffffffff,
      'defaultPayloadType',
    );
    if (onMessage != null && id == streamId) {
      throw StateError('Stream already owned by onMessage');
    }
    final existing = _currentStream(id);
    if (existing != null) {
      if (existing._writeClosed) throw StateError('SCTP stream is closing');
      // As in Pion, a late out-of-band open can adopt an inbound stream.
      // Leave its notification queued for Accept(existingChannels).
      existing.defaultPayloadType = defaultPayloadType;
      return existing;
    }
    _receiver!.openStream(id);
    return _streams[id] = SctpStream._(this, id, defaultPayloadType);
  }

  Future<SctpStream> acceptStream() async {
    if (onStream != null) {
      throw StateError('Incoming streams belong to onStream');
    }
    if (_accepted.isNotEmpty) return _accepted.removeFirst();
    if (isClosed) throw StateError('SCTP association closed');
    if (_accept != null) throw StateError('An accept is already pending');
    return (_accept = Completer<SctpStream>()).future;
  }

  void _consumed(int count) {
    final rx = _receiver;
    if (rx == null) return;
    final before = rx.receiverWindow;
    _applicationBytes = max(0, _applicationBytes - count);
    if (_dataState &&
        before < config.mtu &&
        (before == 0 || rx.receiverWindow >= config.mtu)) {
      _sack();
    }
  }

  // An incoming reset ends the old reader. Keep its handle until the
  // application responds with close() or either endpoint reuses the ID.
  // A reset already on the wire must finish before starting a new epoch.
  SctpStream? _currentStream(int id) {
    final stream = _streams[id];
    if (stream == null || !stream._readClosed || stream._writeClosed) {
      return stream;
    }
    stream._writeClosed = true;
    stream._writes.fail(StateError('SCTP stream replaced after reset'));
    _streams.remove(id);
    return null;
  }

  bool _acceptIncoming(int id) {
    if (id == streamId && onMessage != null) return true;
    final existing = _currentStream(id);
    if (existing != null) return !existing._readClosed;
    if (_accepted.length >= config.acceptBacklog &&
        onStream == null &&
        _accept == null) {
      return false;
    }
    final stream = _streams[id] = SctpStream._(this, id, 0);
    if (onStream != null) {
      onStream!(stream);
    } else if (_accept != null) {
      _accept!.complete(stream);
      _accept = null;
    } else {
      _accepted.add(stream);
    }
    return true;
  }

  void _deliver(int id, SctpPayload payload, bool unordered) {
    if (id == streamId && onMessage != null) {
      onMessage!(payload);
      return;
    }
    _streams[id]!._push((
      bytes: payload.bytes,
      ppid: payload.ppid,
      unordered: unordered,
    ));
  }
}
