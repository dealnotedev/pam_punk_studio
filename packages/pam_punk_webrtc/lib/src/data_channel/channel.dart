// Portions ported from pion/datachannel v1.6.4.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../peer.dart';
import '../sctp/association.dart';
import 'dcep.dart';
import 'message.dart';

/// A complete user payload, preserving raw bytes even for text PPIDs.
typedef DataChannelPayload = ({Uint8List bytes, bool isString});

enum DataChannelState { connecting, open, closing, closed }

/// A bidirectional DataChannel mapped to a single SCTP stream.
///
/// Use [dial] and [accept] on an association, or [client] and [server] on
/// an existing stream. The opening side can write before [opened] completes.
/// Until ACK the sender uses reliable ordered delivery. Standalone channels
/// follow Pion by treating unknown user PPIDs as binary. Set strict to
/// reject unsupported PPIDs and unexpected control traffic on this channel.
final class RtcDataChannel implements DataChannel {
  RtcDataChannel._(
    this._stream,
    this.config,
    this._opener,
    this._outboundLimit,
    this._receiveLimit,
    this._queueLimit,
    this._strict,
  ) {
    if (_owners[_stream] != null || _stream.interceptMessage != null) {
      throw StateError('SCTP stream already in use');
    }
    if ((_outboundLimit != null && _outboundLimit < 1) ||
        (_receiveLimit != null && _receiveLimit < 1) ||
        (_queueLimit != null && _queueLimit < 1)) {
      throw ArgumentError('Invalid DataChannel limits');
    }
    if (_queueLimit != null && _stream.pendingMessages > _queueLimit) {
      throw StateError('DataChannel consumer too slow');
    }
    _owners[_stream] = this;
    _opened.future.ignore();
    _done.future.ignore();
    _stream.defaultPayloadType = DataChannelPpid.binary;
    _stream.priority = config.priority == 0 ? 1 : config.priority;
    _stream.interceptMessage = _intercept;
    unawaited(_stream.incomingDone.then((_) => _eof(), onError: _fail));
  }

  static final _owners = Expando<RtcDataChannel>('DataChannel owner');

  final SctpStream _stream;
  final DataChannelConfig config;
  final bool _opener, _strict;
  final int? _outboundLimit, _receiveLimit, _queueLimit;
  final _opened = Completer<void>(), _done = Completer<void>();
  bool _acked = false, _notified = false, _remoteClosed = false;
  bool _usingStream = false, _usingReader = false;
  Future<void>? _closing;
  Object? _failure;
  void Function()? _onOpen;
  int _messagesSent = 0,
      _messagesReceived = 0,
      _bytesSent = 0,
      _bytesReceived = 0;
  DataChannelState _state = DataChannelState.connecting;

  DataChannelState get state => _state;
  int get id => _stream.id;
  int get streamIdentifier => id;
  int get messagesSent => _messagesSent;
  int get messagesReceived => _messagesReceived;
  int get bytesSent => _bytesSent;
  int get bytesReceived => _bytesReceived;
  Future<void> get opened => _opened.future;

  /// Completes after the SCTP stream has closed in both directions.
  Future<void> get done => _done.future;

  @override
  int get maxMessageSize {
    final limit = _stream.association.messageLimit;
    return _outboundLimit != null && _outboundLimit < limit
        ? _outboundLimit
        : limit;
  }

  int get bufferedAmount => _stream.bufferedAmount;
  int get bufferedAmountLowThreshold => _stream.bufferedAmountLowThreshold;
  set bufferedAmountLowThreshold(int bytes) =>
      _stream.bufferedAmountLowThreshold = bytes;
  set onBufferedAmountLow(void Function()? handler) =>
      _stream.onBufferedAmountLow = handler;

  /// Only a DCEP opener receives this notification. A fast ACK is retained
  /// so a handler registered immediately after dial cannot miss the event.
  set onOpen(void Function()? handler) {
    _onOpen = handler;
    _notifyOpen();
  }

  /// Non-fatal unexpected control packets on a standalone channel.
  void Function(FormatException)? onControlError;

  void setReadDeadline(DateTime? deadline) => _stream.setReadDeadline(deadline);
  void setWriteDeadline(DateTime? deadline) =>
      _stream.setWriteDeadline(deadline);
  void setDeadline(DateTime? deadline) => _stream.setDeadline(deadline);

  static Future<RtcDataChannel> dial(
    SctpAssociation association,
    int id,
    DataChannelConfig config, {
    int? maxMessageSize,
    int? receiveLimit,
    int? queueLimit,
    bool strict = false,
  }) async {
    if (!association.isEstablished) throw StateError('SCTP is not established');
    RangeError.checkValueInInterval(
      id,
      0,
      association.metadata!.inboundStreams - 1,
      'id',
    );
    final open = _validate(config, association.messageLimit, maxMessageSize);
    final stream = association.openStream(
      id,
      defaultPayloadType: DataChannelPpid.binary,
    );
    return _client(
      stream,
      config,
      open,
      maxMessageSize,
      receiveLimit,
      queueLimit,
      strict,
    );
  }

  static Future<RtcDataChannel> client(
    SctpStream stream,
    DataChannelConfig config, {
    int? maxMessageSize,
    int? receiveLimit,
    int? queueLimit,
    bool strict = false,
  }) async {
    final open = _validate(
      config,
      stream.association.messageLimit,
      maxMessageSize,
    );
    return _client(
      stream,
      config,
      open,
      maxMessageSize,
      receiveLimit,
      queueLimit,
      strict,
    );
  }

  static Uint8List? _validate(
    DataChannelConfig config,
    int limit,
    int? peerLimit,
  ) {
    config.validate();
    if (config.negotiated) return null;
    final open = DcepOpen(config).encode();
    if (open.length > limit || peerLimit != null && open.length > peerLimit) {
      throw ArgumentError('DCEP OPEN exceeds SCTP message limit');
    }
    return open;
  }

  static Future<RtcDataChannel> _client(
    SctpStream stream,
    DataChannelConfig config,
    Uint8List? open,
    int? limit,
    int? receiveLimit,
    int? queueLimit,
    bool strict,
  ) async {
    if (stream.state != SctpStreamState.open ||
        !stream.association.isEstablished) {
      throw StateError('SCTP stream unavailable');
    }
    final channel = RtcDataChannel._(
      stream,
      config,
      !config.negotiated,
      limit,
      receiveLimit,
      queueLimit,
      strict,
    );
    if (open == null) {
      channel._commit();
    } else {
      stream.setReliabilityParams();
      try {
        await stream.write(open, ppid: DcepMessage.ppid);
      } catch (e) {
        channel._reject(e);
        rethrow;
      }
    }
    return channel;
  }

  static Future<RtcDataChannel> accept(
    SctpAssociation association, {
    Iterable<RtcDataChannel> existingChannels = const [],
  }) async {
    final stream = await association.acceptStream();
    for (final existing in existingChannels) {
      if (identical(existing._stream, stream)) {
        stream.defaultPayloadType = DataChannelPpid.binary;
        return existing;
      }
    }
    return server(stream);
  }

  /// Consume OPEN and reply with ACK. The first packet on an in-band
  /// channel must use ordered delivery and DCEP PPID 50.
  static Future<RtcDataChannel> server(
    SctpStream stream, {
    int? maxMessageSize,
    int? receiveLimit,
    int? queueLimit,
    bool strict = false,
    Duration? openTimeout,
  }) async {
    if (_owners[stream] != null || stream.interceptMessage != null) {
      throw StateError('SCTP stream already in use');
    }
    RtcDataChannel? channel;
    try {
      if (openTimeout != null) {
        stream.setReadDeadline(DateTime.now().add(openTimeout));
      }
      final first = await stream.read();
      if (openTimeout != null) stream.setReadDeadline(null);
      if (first == null) throw StateError('Channel closed before DCEP OPEN');
      if (first.ppid != DcepMessage.ppid || first.unordered) {
        throw const FormatException('Expected ordered DCEP OPEN on PPID 50');
      }
      if (receiveLimit != null && first.bytes.length > receiveLimit) {
        throw const FormatException('Oversized DCEP OPEN');
      }
      final config = DcepOpen.decode(first.bytes).config;
      final ack = const DcepAck().encode();
      if (maxMessageSize != null && maxMessageSize < ack.length) {
        throw StateError('DCEP ACK exceeds the peer message limit');
      }
      channel = RtcDataChannel._(
        stream,
        config,
        false,
        maxMessageSize,
        receiveLimit,
        queueLimit,
        strict,
      );
      await stream.write(ack, ppid: DcepMessage.ppid);
      channel._commit();
      return channel;
    } catch (e) {
      if (channel == null) {
        stream.close().ignore();
      } else {
        channel._reject(e);
      }
      rethrow;
    }
  }

  void _commit() {
    if (_state != DataChannelState.connecting) return;
    final type = config.channelType;
    _stream.setReliabilityParams(
      unordered: type.unordered,
      maxRetransmits: type.retransmitLimited
          ? config.reliabilityParameter
          : null,
      maxLifetime: type.timed
          ? Duration(milliseconds: config.reliabilityParameter)
          : null,
    );
    _state = DataChannelState.open;
    _opened.complete();
  }

  void _notifyOpen() {
    final handler = _onOpen;
    if (_acked && !_notified && handler != null) {
      _notified = true;
      scheduleMicrotask(handler);
    }
  }

  bool _intercept(SctpMessage message) {
    if (_failure != null) return true;
    if (_receiveLimit != null && message.bytes.length > _receiveLimit) {
      _reject(const FormatException('Oversized DataChannel message'));
      return true;
    }
    if (message.ppid == DcepMessage.ppid) {
      // Chrome can acknowledge a locally opened unordered channel with
      // the U bit already set. Pion dispatches ACK by PPID and type too.
      if (_opener && message.bytes.isNotEmpty && message.bytes.first == 2) {
        if (!_acked && _state == DataChannelState.connecting) {
          _acked = true;
          _commit();
          _notifyOpen();
        }
      } else {
        final reason = FormatException(
          'Unexpected DCEP message on stream $id '
          '(opener=$_opener, type=${message.bytes.firstOrNull}, '
          'unordered=${message.unordered}, length=${message.bytes.length})',
        );
        final handler = onControlError;
        if (handler != null) scheduleMicrotask(() => handler(reason));
        if (_strict) _reject(reason);
      }
      return true;
    }
    if (_strict && !DataChannelPpid.isApplication(message.ppid)) {
      _reject(FormatException('Unsupported DataChannel PPID', message.ppid));
      return true;
    }
    if (_queueLimit != null && _stream.pendingMessages >= _queueLimit) {
      _reject(StateError('DataChannel consumer too slow'));
      return true;
    }
    return false;
  }

  Future<DataChannelPayload?> _readNext() async {
    while (true) {
      if (_failure != null) throw _failure!;
      final message = await _stream.read();
      if (_failure != null) throw _failure!;
      if (message == null) return null;
      final ppid = message.ppid;
      // A peer can queue data while the server is processing OPEN.
      if (ppid == DcepMessage.ppid) {
        _intercept(message);
        continue;
      }
      if (_receiveLimit != null && message.bytes.length > _receiveLimit ||
          _strict && !DataChannelPpid.isApplication(ppid)) {
        const error = FormatException('Invalid DataChannel payload');
        _reject(error);
        throw error;
      }
      final bytes = DataChannelPpid.isEmpty(ppid)
          ? Uint8List(0)
          : message.bytes;
      _messagesReceived = (_messagesReceived + 1).toUnsigned(32);
      _bytesReceived += bytes.length;
      return (bytes: bytes, isString: DataChannelPpid.isText(ppid));
    }
  }

  /// Read one raw application message. Returns null after EOF. This pull API
  /// and [messages] are exclusive consumers of the same stream.
  Future<DataChannelPayload?> readDataChannel() async {
    if (_usingStream || _usingReader) {
      throw StateError('DataChannel already has a reader');
    }
    _usingReader = true;
    try {
      return await _readNext();
    } finally {
      _usingReader = false;
    }
  }

  Future<Uint8List?> read() async => (await readDataChannel())?.bytes;

  @override
  late final Stream<DataChannelMessage> messages = _messageStream();

  Stream<DataChannelMessage> _messageStream() {
    late final StreamController<DataChannelMessage> inbox;
    Completer<void>? wake;
    var cancelled = false;
    Future<void> pump() async {
      if (_usingReader) {
        inbox.addError(StateError('DataChannel already has a reader'));
        unawaited(inbox.close());
        return;
      }
      _usingStream = true;
      try {
        while (!cancelled) {
          if (inbox.isPaused) {
            await (wake = Completer<void>()).future;
            if (cancelled) break;
          }
          final next = await _readNext();
          if (cancelled || next == null) break;
          inbox.add(
            next.isString
                ? TextMessage(decodeChannelText(next.bytes))
                : BinaryMessage(next.bytes),
          );
        }
      } catch (error, stack) {
        if (!cancelled) inbox.addError(error, stack);
        if (error is FormatException) _reject(error);
      } finally {
        unawaited(inbox.close());
      }
    }

    void resume() {
      wake?.complete();
      wake = null;
    }

    inbox = StreamController<DataChannelMessage>(
      sync: true,
      onListen: () => unawaited(pump()),
      onResume: resume,
      onCancel: () {
        cancelled = true;
        if (_usingStream) {
          _stream.cancelRead(StateError('DataChannel subscription cancelled'));
        }
        resume();
      },
    );
    return inbox.stream;
  }

  /// Return the logical byte count. Empty text and binary payloads cost one
  /// placeholder byte on SCTP. Control traffic is excluded from the counters.
  Future<int> writeDataChannel(Uint8List bytes, bool isString) async {
    // Match Pion WriteDataChannel. These are application write attempts,
    // including a write for which SCTP subsequently returns an error.
    final size = bytes.length;
    _messagesSent = (_messagesSent + 1).toUnsigned(32);
    _bytesSent += size;
    if (_failure != null) throw _failure!;
    if (_state == DataChannelState.closing ||
        _state == DataChannelState.closed) {
      throw StateError('DataChannel is closing');
    }
    if (size > maxMessageSize) {
      throw ArgumentError('DataChannel message exceeds $maxMessageSize bytes');
    }
    final ppid = DataChannelPpid.forMessage(
      isString: isString,
      empty: size == 0,
    );
    await _stream.write(size == 0 ? Uint8List(1) : bytes, ppid: ppid);
    return size;
  }

  Future<int> write(Uint8List bytes) => writeDataChannel(bytes, false);
  @override
  Future<void> sendText(String text) async {
    await writeDataChannel(utf8.encode(text), true);
  }

  @override
  Future<void> sendBytes(Uint8List bytes) async {
    await write(bytes);
  }

  /// Request the outgoing reset. [done] also waits for the reciprocal reset.
  Future<void> close() {
    if (_closing != null) return _closing!;
    if (_done.isCompleted) return Future.value();
    _state = DataChannelState.closing;
    if (!_opened.isCompleted) {
      _opened.completeError(StateError('Channel closed before ACK'));
    }
    final result = _closing = _stream.close();
    unawaited(result.then((_) => _finish(), onError: _fail));
    return result;
  }

  void _eof() {
    if (_done.isCompleted) return;
    _remoteClosed = true;
    if (_closing != null) {
      unawaited(_closing!.then((_) => _finish(), onError: _fail));
    } else if (_stream.state == SctpStreamState.closed ||
        !_stream.association.isEstablished) {
      _finish();
    } else {
      close().ignore();
    }
  }

  void _finish() {
    if (!_remoteClosed || _done.isCompleted) return;
    _state = DataChannelState.closed;
    if (!_opened.isCompleted) {
      _opened.completeError(StateError('Channel closed before ACK'));
    }
    _done.complete();
  }

  void _reject(Object error) {
    _fail(error);
    scheduleMicrotask(() => _stream.close().ignore());
  }

  void _fail(Object error) {
    if (_done.isCompleted) return;
    _state = DataChannelState.closed;
    _failure = error;
    _stream.cancelRead(error);
    if (!_opened.isCompleted) _opened.completeError(error);
    _done.completeError(error);
  }
}
