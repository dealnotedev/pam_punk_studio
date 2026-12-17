import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'transport.dart';

/// Open a TCP tunnel to the selected TURN address. The transport takes
/// ownership of the returned socket and performs any required TURN TLS
/// handshake itself. Stop pending work when [cancelled] completes.
typedef IceProxyDialer = Future<RawSocket> Function(
  InternetAddress bindAddress,
  InternetAddress server,
  int serverPort,
  Duration timeout,
  Future<void> cancelled,
);

/// Allows a dialer that read a proxy handshake to transfer the socket's
/// single subscription to TURN or to the platform TLS implementation.
abstract final class IceProxyTunnel {
  static final _subscriptions = Expando<StreamSubscription<RawSocketEvent>>();

  /// Call after consuming the proxy response. Return the result directly
  /// from [IceProxyDialer] and do not access the subscription again.
  static RawSocket handoff(
    RawSocket socket,
    StreamSubscription<RawSocketEvent> subscription,
  ) {
    if (subscription.isPaused || _subscriptions[socket] != null) {
      throw StateError('Expected an active, unclaimed proxy subscription');
    }
    socket.readEventsEnabled = false;
    socket.writeEventsEnabled = false;
    _subscriptions[socket] = subscription;
    return socket;
  }

  static StreamSubscription<RawSocketEvent>? _take(RawSocket socket) {
    final existing = _subscriptions[socket];
    _subscriptions[socket] = null;
    return existing;
  }
}

/// TCP or TLS connection to a TURN server. The allocation still relays UDP.
/// STUN carries its own length. ChannelData has a 4-byte header and is padded
/// to a 4-byte boundary on stream transports (RFC 8656 section 12.5).
final class TurnStreamTransport implements IceTransport {
  TurnStreamTransport._(
    this._socket,
    this._server,
    this._serverPort,
    this._events,
  ) : address = _socket.address,
      port = _socket.port;

  final RawSocket _socket;
  final InternetAddress _server;
  final int _serverPort;
  @override
  final InternetAddress address;
  @override
  final int port;

  StreamSubscription<RawSocketEvent>? _events;
  bool _listening = false;
  bool _closed = false;
  final _frames = TurnStreamFrames();
  final _pending = Queue<Uint8List>();
  int _offset = 0;
  int _buffered = 0;

  static Future<TurnStreamTransport> connect({
    required InternetAddress bindAddress,
    required InternetAddress server,
    required int serverPort,
    required Duration timeout,
    required bool tls,
    required String host,
    SecurityContext? context,
    IceProxyDialer? proxyDialer,
    Future<void>? cancelled,
  }) {
    final result = Completer<TurnStreamTransport>();
    final dialCancelled = Completer<void>();
    ConnectionTask<RawSocket>? connecting;
    RawSocket? socket;

    void abort(Object error) {
      if (result.isCompleted) return;
      dialCancelled.complete();
      result.completeError(error);
      connecting?.cancel();
      final open = socket;
      if (open != null) unawaited(open.close());
    }

    Future<void> open() async {
      try {
        final RawSocket raw;
        if (proxyDialer != null) {
          raw = await proxyDialer(
            bindAddress,
            server,
            serverPort,
            timeout,
            dialCancelled.future,
          );
        } else {
          final task = connecting = await RawSocket.startConnect(
            server,
            serverPort,
            sourceAddress: bindAddress,
          );
          if (result.isCompleted) task.cancel();
          raw = await task.socket;
          connecting = null;
        }
        socket = raw;
        final existing = proxyDialer == null ? null : IceProxyTunnel._take(raw);
        if (result.isCompleted) {
          await raw.close();
          await existing?.cancel();
          return;
        }
        raw.setOption(SocketOption.tcpNoDelay, true);
        // Authenticate the original URI hostname even when the actual TCP
        // peer is a proxy with a different address and certificate.
        final stream = tls
            ? await RawSecureSocket.secure(
                raw,
                host: host,
                context: context,
                subscription: existing,
              )
            : raw;
        if (result.isCompleted) {
          await stream.close();
          return;
        }
        stream.writeEventsEnabled = false;
        result.complete(
          TurnStreamTransport._(
            stream,
            server,
            serverPort,
            tls ? null : existing,
          ),
        );
      } catch (error) {
        abort(error);
      }
    }

    final timer = Timer(
      timeout,
      () => abort(TimeoutException('TURN connection timed out')),
    );
    if (cancelled != null) {
      unawaited(
        cancelled.then(
          (_) => abort(const SocketException('TURN connection cancelled')),
        ),
      );
    }
    unawaited(open());
    return result.future.whenComplete(timer.cancel);
  }

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_listening || _closed) throw StateError('TURN stream unavailable');
    _listening = true;
    void fail(Object error) {
      if (_closed) return;
      unawaited(close());
      onError(error);
    }

    void receive(RawSocketEvent event) {
      if (_closed) return;
      try {
        if (event == RawSocketEvent.read) {
          final data = _socket.read(65536);
          if (data == null) return;
          _frames.add(data, (frame) {
            if (!_closed) onPacket(frame, _server, _serverPort);
          });
        } else if (event == RawSocketEvent.write) {
          _drain();
        } else {
          fail(const SocketException.closed());
        }
      } catch (error) {
        fail(error);
      }
    }

    void done() => fail(const SocketException.closed());
    final existing = _events;
    if (existing == null) {
      _events = _socket.listen(receive, onDone: done, onError: fail);
    } else {
      existing
        ..onData(receive)
        ..onDone(done)
        ..onError(fail);
    }
    _socket.readEventsEnabled = true;
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closed) throw const SocketException.closed();
    if (address != _server || port != _serverPort || bytes.length < 4) {
      throw const SocketException('Invalid TURN stream destination or frame');
    }
    final size = (bytes.length + 3) & ~3;
    if (_buffered + size > 256 * 1024 || _pending.length >= 128) {
      throw const SocketException('TURN write buffer full');
    }
    // Snapshot data across partial writes and append zero padding.
    _pending.add(Uint8List(size)..setAll(0, bytes));
    _buffered += size;
    _drain();
  }

  void _drain() {
    while (_pending.isNotEmpty) {
      final current = _pending.first;
      final written = _socket.write(current, _offset);
      _buffered -= written;
      _offset += written;
      if (_offset < current.length) {
        _socket.writeEventsEnabled = true;
        return;
      }
      _pending.removeFirst();
      _offset = 0;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pending.clear();
    await _socket.close();
    await _events?.cancel();
  }
}

/// A fixed-size accumulator handles both split headers and coalesced frames.
final class TurnStreamFrames {
  final _frame = Uint8List(20 + 65532);
  int _used = 0;
  int _needed = 4;

  void add(Uint8List input, void Function(Uint8List) emit) {
    var offset = 0;
    while (offset < input.length) {
      final count = (_needed - _used).clamp(0, input.length - offset);
      _frame.setRange(_used, _used + count, input, offset);
      _used += count;
      offset += count;
      if (_used != _needed) continue;
      if (_needed == 4) {
        final header = ByteData.sublistView(_frame);
        final type = header.getUint16(0);
        final length = header.getUint16(2);
        if (type < 0x4000) {
          if (length % 4 != 0) {
            throw const FormatException('Unaligned STUN frame');
          }
          _needed = 20 + length;
        } else if (type < 0x5000) {
          _needed = 4 + ((length + 3) & ~3);
        } else {
          // Stop parsing a stream whose framing cannot be trusted.
          throw const FormatException('Unknown TURN frame type');
        }
        if (_used != _needed) continue;
      }
      final complete = _frame.sublist(0, _used);
      _used = 0;
      _needed = 4;
      emit(complete);
    }
  }
}
