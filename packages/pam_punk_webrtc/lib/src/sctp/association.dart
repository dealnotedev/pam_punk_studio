// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../data_channel/message.dart';
import 'packet.dart';
import 'receive_window.dart';
import 'send_window.dart';

part 'config.dart';
part 'init.dart';
part 'stream.dart';
part 'reconfig.dart';
part 'control.dart';

/// A single SCTP association. [transmit] receives complete datagrams, including
/// the common header. Feed the peer's datagrams back via [receive].
/// Use [openStream] and [acceptStream] for standalone SCTP or [onMessage] to
/// consume the negotiated WebRTC stream directly.
final class SctpAssociation {
  SctpAssociation({
    required this.transmit,
    this.onConnected,
    this.onMessage,
    this.onError,
    this.onStream,
    this.onRestart,
    this.onClosed,
    this.onPeerError,
    this.onStreamReset,
    this.streamId = 0,
    SctpConfig? config,
  }) : config =
           config ??
           (onMessage != null ? SctpConfig._channel(streamId) : SctpConfig()) {
    RangeError.checkValueInInterval(streamId, 0, 65534, 'streamId');
    _connected.future.ignore();
    _done.future.ignore();
    _maxMessageSize = this.config.maxMessageSize;
  }

  /// Local WebRTC DataChannel limit. Standalone associations have their own
  /// configurable [messageLimit].
  static const maxMessageSize = sctpMessageLimit;
  final SctpConfig config;
  final void Function(Uint8List) transmit;
  final void Function()? onConnected, onRestart, onClosed;
  final void Function(SctpPayload)? onMessage;
  final void Function(SctpStream)? onStream;
  final void Function(int)? onStreamReset;
  final void Function(Object)? onError;
  final void Function(SctpError)? onPeerError;
  final int streamId;

  final _connected = Completer<void>(), _done = Completer<void>();
  Future<void> get connected => _connected.future;
  Future<void> get done => _done.future;
  SctpState get state => _state;
  bool get isEstablished => _state == SctpState.established;
  bool get isClosed => _state == SctpState.closed;
  SctpMetadata? get metadata => _metadata;
  int get bufferedAmount => _sender?.bufferedAmount ?? 0;
  int get messageLimit => _maxMessageSize;
  int get mtu => config.mtu;
  int get bytesSent => _bytesSent;
  int get bytesReceived => _bytesReceived;
  SctpStats get stats => _finalStats ?? SctpStats._(this);

  void setMaxMessageSize(int bytes) {
    RangeError.checkValueInInterval(bytes, 1, 0xffffffff, 'bytes');
    _sender?.setMaxMessageSize(bytes);
    _maxMessageSize = bytes;
  }

  SctpState _state = SctpState.idle;
  SctpMetadata? _metadata;
  SctpStats? _finalStats;
  int _tag = _newTag(), _firstTsn = _random32();
  late int _maxMessageSize;
  _Init? _remote;
  _Challenge? _challenge;
  Hmac? _restartKey;
  final _clock = Stopwatch()..start();
  SendWindow? _sender;
  ReceiveWindow? _receiver;
  Timer? _control, _deadline, _ackTimer;
  bool _receiving = false, _writing = false, _completedShutdown = false;
  int _unacked = 0, _applicationBytes = 0;
  final _deferred = Queue<Uint8List>();
  final _streams = <int, SctpStream>{};
  final _accepted = Queue<SctpStream>();
  Completer<SctpStream>? _accept;
  final _resets = <int, _Reset>{};
  final _pendingResets = <int, _RemoteReset>{};
  final _recentResets = <int, int>{};
  late int _nextRsn;
  late int _peerRsn;
  final _probes = <int, _Probe>{};
  int _packetsSent = 0,
      _packetsReceived = 0,
      _bytesSent = 0,
      _bytesReceived = 0;
  int _sacksSent = 0, _sacksReceived = 0, _dataChunksReceived = 0;
  int _restarts = 0, _invalidPackets = 0, _controlRetries = 0, _ackTimeouts = 0;

  /// Wire-format INIT chunk for an authenticated, out-of-band SNAP exchange.
  /// Generate a new association for each token pair.
  Uint8List get localInit {
    if (_state != SctpState.idle) throw StateError('SCTP has already started');
    return _Init.local(config, _tag, _firstTsn).chunk().encode();
  }

  /// Active endpoints support simultaneous open. Pass [passive] for a
  /// listening peer or supply both serialized INIT chunks through SNAP.
  void start({
    bool passive = false,
    Uint8List? remoteInit,
    Uint8List? localInit,
  }) {
    if (_state != SctpState.idle) throw StateError('SCTP has already started');
    if (remoteInit != null) {
      final local = localInit == null
          ? _Init.local(config, _tag, _firstTsn)
          : _Init.token(localInit);
      final remote = _Init.token(remoteInit);
      final policy = _Init.local(config, local.tag, local.tsn);
      if (local.inbound > policy.inbound ||
          local.outbound > policy.outbound ||
          local.credit != policy.credit ||
          local.zeroChecksum != policy.zeroChecksum ||
          !policy.extensions.containsAll(local.extensions)) {
        throw ArgumentError('SCTP token conflicts with local options');
      }
      _remote = remote;
      _tag = local.tag;
      _firstTsn = local.tsn;
      _establish(local: local);
      return;
    }
    if (localInit != null) throw ArgumentError('Missing remote SCTP token');
    _state = passive ? SctpState.listening : SctpState.cookieWait;
    _deadline = Timer(
      config.handshakeTimeout,
      () => _fail(TimeoutException('SCTP connection timed out')),
    );
    if (!passive) _handshake(_Init.local(config, _tag, _firstTsn).chunk());
  }

  void _establish({bool reply = false, bool restart = false, _Init? local}) {
    _control?.cancel();
    _deadline?.cancel();
    final remote = _remote!;
    final negotiated = _metadata =
        (local ?? _Init.local(config, _tag, _firstTsn)).negotiate(remote);
    if (onMessage != null &&
        (streamId >= negotiated.inboundStreams ||
            streamId >= negotiated.outboundStreams)) {
      _fail(StateError('SCTP stream was not negotiated'));
      return;
    }
    _nextRsn = _firstTsn;
    _peerRsn = remote.tsn;
    _sender = SendWindow(
      streamId,
      _firstTsn,
      remote.credit,
      _emit,
      _fail,
      mtu: config.dataMtu,
      maxMessageSize: _maxMessageSize,
      options: config.sender,
      interleaving: negotiated.interleaving,
      forwardTsn: negotiated.partialReliability != SctpPartialReliability.none,
      onProgress: _progress,
      emitBatch: _emitBatch,
    );
    _receiver = ReceiveWindow(
      streamId,
      remote.tsn,
      (_) {},
      inboundStreams: negotiated.inboundStreams,
      interleaving: negotiated.interleaving,
      maxBufferSize: config.maxReceiveBufferSize,
      maxMessageSize: onMessage == null
          ? config.maxReceiveBufferSize
          : min(_maxMessageSize, config.maxReceiveBufferSize),
      mtu: config.mtu,
      maxReassemblyQueueEntries: config.maxReassemblyQueueEntries,
      onMessage: _deliver,
      onNewStream: _acceptIncoming,
      applicationBufferedBytes: () => _applicationBytes,
      onInvalidStream: (id) =>
          _emit(_cause(Chunk.error, 1, [id >> 8, id & 255, 0, 0])),
    );
    _state = SctpState.established;
    if (reply) _emit(Chunk(Chunk.cookieAck));
    if (!isEstablished) return;
    if (restart) {
      for (final stream in _streams.values.toList()) {
        if (stream.id >= negotiated.inboundStreams ||
            stream.id >= negotiated.outboundStreams) {
          _streams.remove(stream.id);
          _accepted.remove(stream);
          stream._terminate(StateError('SCTP restart removed the stream'));
        } else {
          _receiver!.openStream(stream.id);
          stream._progress();
        }
      }
      onRestart?.call();
    } else {
      _connected.complete();
      onConnected?.call();
    }
  }

  Duration _backoff(int retries) {
    final base = _sender?.rto ?? config.sender.initialRto;
    return Duration(
      microseconds: min(
        base.inMicroseconds << min(retries, 20),
        config.sender.maxRto.inMicroseconds,
      ),
    );
  }

  void _emit(Chunk chunk, {int? tag}) => _write([chunk], tag: tag);

  void _emitBatch(List<Chunk> chunks) {
    var size = 12;
    final batch = <Chunk>[];
    for (final c in chunks) {
      if (size + c.paddedSize > config.dataMtu && batch.isNotEmpty) {
        _write(batch);
        size = 12;
        batch.clear();
      }
      size += c.paddedSize;
      batch.add(c);
    }
    if (batch.isNotEmpty) _write(batch);
  }

  void _write(List<Chunk> chunks, {int? tag}) {
    if (isClosed) return;
    try {
      final vtag = tag ?? (chunks.first.type == Chunk.init ? 0 : _remote!.tag);
      final packet = Chunk.bundle(
        chunks,
        vtag,
        sourcePort: config.localPort,
        destinationPort: config.remotePort,
        zeroChecksum: _remote?.zeroChecksum == true && vtag == _remote?.tag,
      );
      _packetsSent++;
      _bytesSent += packet.length;
      _writing = true;
      transmit(packet);
    } catch (e) {
      _fail(e);
    } finally {
      _writing = false;
    }
  }

  /// When a synchronous transport immediately replies, defer that datagram
  /// until the current flight has finished mutating its queues.
  void receive(Uint8List packet) {
    if (isClosed) {
      if (_completedShutdown) _repeatComplete(packet);
      return;
    }
    if (_state == SctpState.idle) return;
    if (_writing || _receiving || _deferred.isNotEmpty) {
      if (_deferred.length >= 256) {
        _invalidPackets++;
        return;
      }
      if (_deferred.isEmpty && !_receiving) scheduleMicrotask(_drain);
      _deferred.add(Uint8List.fromList(packet));
      return;
    }
    _drain(packet);
  }

  void _drain([Uint8List? first]) {
    _receiving = true;
    try {
      if (first != null) _handlePacket(first);
      while (!isClosed && _deferred.isNotEmpty) {
        _handlePacket(_deferred.removeFirst());
      }
    } catch (e) {
      _fail(e);
    } finally {
      _receiving = false;
    }
  }

  void _handlePacket(Uint8List packet) {
    _bytesReceived += packet.length;
    _packetsReceived++;
    final chunks = Chunk.parse(
      packet,
      _tag,
      sourcePort: config.remotePort,
      destinationPort: config.localPort,
      zeroChecksum: config.enableZeroChecksum,
      peerTag: _remote?.tag,
      allowRestartEcho: _restartKey != null,
    );
    if (chunks.isEmpty) {
      _invalidPackets++;
      return;
    }
    final packetTag = ByteData.sublistView(packet).getUint32(4);
    var ack = false, immediate = false;
    for (final chunk in chunks) {
      if (isClosed) return;
      final bytes = chunk.bytes;
      switch (chunk.type) {
        case Chunk.init || Chunk.initAck:
          _handleInit(chunk);
        case Chunk.cookieEcho:
          if (!_handleEcho(packetTag, chunk) || !isEstablished) return;
        case Chunk.cookieAck:
          if (bytes.isNotEmpty) return;
          if (_state == SctpState.cookieEchoed) _establish();
        case Chunk.abort:
          _errors(chunk, fatal: true);
          return;
        case Chunk.error:
          _errors(chunk, fatal: false);
        case Chunk.data || Chunk.iData:
          if (!_dataState) return;
          _dataChunksReceived++;
          final header = chunk.type == Chunk.iData ? 16 : 12;
          if (bytes.length < header) {
            _invalidPackets++;
            return;
          }
          if (bytes.length == header) {
            if (chunks.any((c) => c.type == Chunk.abort)) continue;
            _protocolError(9, bytes.sublist(0, 4));
            return;
          }
          try {
            immediate = _receiver!.add(chunk) || immediate;
          } on FormatException catch (e) {
            _protocolError(13, utf8.encode(e.message));
            return;
          }
          ack = true;
        case Chunk.sack:
          if (_sender != null) {
            _sacksReceived++;
            _sender!.acknowledge(chunk);
          }
        case Chunk.heartbeat || Chunk.heartbeatAck:
          if (_metadata != null) _heartbeat(chunk);
        case Chunk.forwardTsn || Chunk.iForwardTsn:
          if (!_dataState) return;
          final expected = chunk.type == Chunk.forwardTsn
              ? SctpPartialReliability.forwardTsn
              : SctpPartialReliability.iForwardTsn;
          if (_metadata!.partialReliability != expected) {
            if (chunk.type == Chunk.iForwardTsn || _metadata!.interleaving) {
              _protocolError(
                13,
                utf8.encode('Unexpected SCTP forward TSN format'),
              );
              return;
            }
            _emit(_cause(Chunk.error, 6, chunk.encode()));
            continue;
          }
          try {
            _receiver!.forward(chunk);
          } on FormatException catch (e) {
            _protocolError(13, utf8.encode(e.message));
            return;
          }
          immediate = ack = true;
        case Chunk.reconfig:
          if (_metadata?.streamReset == true) _reconfigure(chunk);
        case Chunk.shutdown || Chunk.shutdownAck || Chunk.shutdownComplete:
          if (_metadata != null) _handleShutdown(chunk);
        default:
          if (chunk.type & 0x40 != 0 && _remote != null) {
            _emit(_cause(Chunk.error, 6, chunk.encode()));
          }
          if (chunk.type & 0x80 == 0) return;
      }
    }
    if (ack && _dataState) {
      _processResets();
      if (_state == SctpState.shutdownSent) {
        _sack();
        _sendShutdown();
      } else {
        _scheduleAck(immediate);
      }
    }
  }

  bool get _dataState =>
      isEstablished ||
      _state == SctpState.shutdownPending ||
      _state == SctpState.shutdownSent;

  void _scheduleAck(bool immediate) {
    if (isClosed) return;
    _unacked++;
    if (config.ackMode == SctpAckMode.immediate || immediate || _unacked >= 2) {
      _sack();
      return;
    }
    _ackTimer ??= Timer(config.ackDelay, () {
      _ackTimeouts++;
      _sack();
    });
  }

  void _sack() {
    _ackTimer?.cancel();
    _ackTimer = null;
    _unacked = 0;
    if (_receiver == null || isClosed) return;
    _sacksSent++;
    _emit(_receiver!.acknowledgement());
  }

  Future<void> send(SctpPayload payload) {
    if (!isEstablished) {
      return Future.error(StateError('SCTP is not established'));
    }
    if (streamId >= _metadata!.outboundStreams ||
        _streams[streamId]?._writeClosed == true) {
      return Future.error(StateError('SCTP stream not writable'));
    }
    return _sender!.send(payload);
  }

  void _progress() {
    if (isClosed) return;
    for (final stream in _streams.values.toList()) {
      stream._progress();
    }
    _flushResets();
    _advanceShutdown();
  }

  void _fail(Object error) {
    if (isClosed) return;
    _close(error);
    onError?.call(error);
  }

  /// Immediately stop all local timers and operations without sending a
  /// packet. Use [shutdown] to drain outstanding writes and notify the peer.
  void close() => _close(null);

  /// Notify SCTP that the underlying transport has ended. A clean EOF
  /// preserves already delivered messages. A transport error interrupts
  /// all readers and writers with the original cause.
  void transportClosed([Object? error]) =>
      _close(error, graceful: error == null);

  void _close(Object? error, {bool graceful = false}) {
    if (isClosed) return;
    _finalStats = SctpStats._(this);
    _state = SctpState.closed;
    final cause = error ?? StateError('SCTP association closed');
    _release(cause, graceful: graceful);
    _deferred.clear();
    _challenge = null;
    _restartKey = null;
    _remote = null;
    if (!_connected.isCompleted) _connected.completeError(cause);
    if (error == null) {
      _done.complete();
    } else {
      _done.completeError(error);
    }
    onClosed?.call();
  }

  void _release(Object reason, {bool restart = false, bool graceful = false}) {
    _control?.cancel();
    _deadline?.cancel();
    _ackTimer?.cancel();
    _ackTimer = null;
    _unacked = 0;
    for (final probe in _probes.values) {
      probe.timer.cancel();
      probe.result.completeError(reason);
    }
    _probes.clear();
    for (final reset in _resets.values) {
      reset.timer?.cancel();
      reset.result.completeError(reason);
    }
    _resets.clear();
    _pendingResets.clear();
    _recentResets.clear();
    for (final stream in _streams.values.toList()) {
      if (graceful) {
        // AcceptStream can still drain the bounded queue after shutdown.
        // Complete messages belong to the stream even when the TCB is gone.
        stream._finish(reason);
        _streams.remove(stream.id);
      } else if (restart && stream.state == SctpStreamState.open) {
        stream._restart(reason);
      } else {
        stream._terminate(reason);
        _streams.remove(stream.id);
        _accepted.remove(stream);
      }
    }
    _applicationBytes = 0;
    if (!restart) {
      _accept?.completeError(reason);
      _accept = null;
    }
    _sender?.close(reason);
    _sender = null;
    _receiver?.close();
    _receiver = null;
    _metadata = null;
  }
}
