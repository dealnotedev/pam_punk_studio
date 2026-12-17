// Portions ported from pion/ice v4.4.10 active_tcp.go and tcp_mux.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../stun/message.dart';
import 'candidate.dart';
import 'configuration.dart';
import 'transport.dart';

typedef _Endpoint = (InternetAddress, int);

/// One passive ICE-TCP listener. The first STUN Binding request identifies
/// the local generation. The ICE agent verifies integrity before replying.
final class IceTcpMux {
  IceTcpMux._(this._server, this._timeout) {
    _events = _server.listen(
      _accept,
      onError: _fail,
      onDone: () => _fail(const SocketException.closed()),
    );
  }

  final RawServerSocket _server;
  final Duration _timeout;
  late final StreamSubscription<RawSocket> _events;
  final _routes = <String, TcpTransport>{};
  final _incoming = <_TcpConnection>{};
  bool _closed = false;

  InternetAddress get address => _server.address;
  int get port => _server.port;

  static Future<IceTcpMux> bind(
    InternetAddress address, {
    int port = 0,
    Duration timeout = const Duration(seconds: 5),
    Future<void>? cancelled,
  }) async {
    _validate(address, timeout);
    RangeError.checkValueInInterval(port, 0, 65535, 'port');
    final server = await RawServerSocket.bind(
      address,
      port,
      backlog: 32,
      v6Only: address.type == InternetAddressType.IPv6,
    );
    final mux = IceTcpMux._(server, timeout);
    if (cancelled != null) unawaited(cancelled.then((_) => mux.close()));
    return mux;
  }

  /// Each attached route can be closed independently of the listener.
  TcpTransport attach(String ufrag) {
    if (!RegExp(r'^[a-zA-Z0-9+/]{4,256}$').hasMatch(ufrag)) {
      throw ArgumentError('Invalid ICE username fragment');
    }
    return _attach(ufrag);
  }

  TcpTransport _attach(String ufrag) {
    if (_closed) throw const SocketException.closed();
    if (_routes.length >= 128 || _routes.containsKey(ufrag)) {
      throw const SocketException('ICE TCP listener generation unavailable');
    }
    return _routes[ufrag] = TcpTransport._passive(this, ufrag);
  }

  void _accept(RawSocket socket) {
    final peer = (socket.remoteAddress, socket.remotePort);
    if (_closed ||
        _routes.isEmpty ||
        _incoming.length >= 128 ||
        !_compatible(address, peer)) {
      unawaited(socket.close());
      return;
    }
    final connection = _TcpConnection(peer, _timeout, mux: this);
    _incoming.add(connection);
    connection.open(socket);
  }

  TcpTransport? _route(Uint8List frame) {
    final request = StunMessage.decode(frame);
    if (!request.isBindingRequest) return null;
    final name = request.username?.split(':');
    if (name == null || name.length != 2 || name.any((part) => part.isEmpty)) {
      return null;
    }
    return _routes[''] ?? _routes[name.first];
  }

  void _fail(Object error) {
    if (_closed) return;
    final routes = _routes.values.toList();
    unawaited(close());
    for (final route in routes) {
      route._onError?.call(error);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final owners = _routes.values.toList();
    final pending = _incoming.where((c) => c.route == null).toList();
    await Future.wait([
      _events.cancel(),
      for (final owner in owners) owner.close(),
      for (final c in pending) c.close(),
    ]);
    await _server.close();
  }
}

void _validate(InternetAddress address, Duration timeout) {
  if (!isIceAddress(address) || timeout <= Duration.zero) {
    throw ArgumentError(
      'Expected a unicast TCP address and a positive timeout',
    );
  }
}

bool _compatible(InternetAddress local, _Endpoint peer) =>
    peer.$2 > 0 &&
    peer.$2 <= 65535 &&
    peer.$1.type == local.type &&
    peer.$1.isLoopback == local.isLoopback &&
    isIceAddress(peer.$1);

/// A passive route replies on the accepted stream, using its actual source
/// port. An active route dials on the first check for each remote listener.
final class TcpTransport implements IceTransport {
  TcpTransport._passive(IceTcpMux mux, String ufrag)
    : _mux = mux,
      _ufrag = ufrag,
      _timeout = mux._timeout,
      address = mux.address,
      port = mux.port,
      tcpType = IceTcpType.passive;

  TcpTransport.active(
    this.address, {
    Duration timeout = const Duration(seconds: 5),
    Future<void>? cancelled,
  }) : _timeout = timeout,
       _mux = null,
       _ufrag = null,
       port = 9,
       tcpType = IceTcpType.active {
    _validate(address, timeout);
    if (cancelled != null) unawaited(cancelled.then((_) => close()));
  }

  static Future<TcpTransport> bind(
    InternetAddress address, {
    int port = 0,
    Duration timeout = const Duration(seconds: 5),
    Future<void>? cancelled,
  }) async {
    final mux = await IceTcpMux.bind(
      address,
      port: port,
      timeout: timeout,
      cancelled: cancelled,
    );
    return mux._attach('');
  }

  final IceTcpMux? _mux;
  final String? _ufrag;
  final Duration _timeout;
  final IceTcpType tcpType;
  @override
  final InternetAddress address;
  @override
  final int port;
  final _connections = <_Endpoint, _TcpConnection>{};
  PacketHandler? _onPacket;
  void Function(Object)? _onError;
  bool _closed = false;

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_closed || _onPacket != null) {
      throw StateError('ICE TCP route unavailable');
    }
    _onPacket = onPacket;
    _onError = onError;
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closed) throw const SocketException.closed();
    final peer = (address, port);
    if (!_compatible(this.address, peer) || bytes.length > 65535) {
      throw const FormatException('Invalid ICE TCP destination or payload');
    }
    var connection = _connections[peer];
    if (connection == null) {
      // A dead stream must not be silently replaced by a connection whose
      // first packet would be application data from the previous ICE pair.
      if (_mux != null ||
          _connections.length >= 32 ||
          !StunMessage.isMessage(bytes) ||
          !StunMessage.decode(bytes).isBindingRequest) {
        throw const SocketException('ICE TCP connection unavailable');
      }
      _connections[peer] = connection = _TcpConnection(
        peer,
        _timeout,
        route: this,
      );
      unawaited(connection.dial(this.address));
    }
    connection.send(bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _mux?._routes.remove(_ufrag);
    final connections = _connections.values.toList();
    await Future.wait([
      for (final c in connections) c.close(),
      if (_ufrag == '') _mux!.close(),
    ]);
  }
}

/// Keep errors local to one stream. A failed dial or malformed passive peer
/// must not invalidate other candidate pairs sharing the same interface.
final class _TcpConnection {
  _TcpConnection(this.peer, Duration timeout, {this.mux, this.route}) {
    _deadline = Timer(timeout, close);
  }

  final _Endpoint peer;
  final IceTcpMux? mux;
  TcpTransport? route;
  late final Timer _deadline;
  ConnectionTask<RawSocket>? _connecting;
  RawSocket? _socket;
  StreamSubscription<RawSocketEvent>? _events;
  final _frames = IceTcpFrames();
  final _queue = Queue<Uint8List>();
  int _buffered = 0;
  int _offset = 0;
  bool _handlingCheck = false;
  bool _closed = false;

  Future<void> dial(InternetAddress local) async {
    try {
      final task = _connecting = await RawSocket.startConnect(
        peer.$1,
        peer.$2,
        sourceAddress: local,
      );
      if (_closed) task.cancel();
      final socket = await task.socket;
      _connecting = null;
      if (_closed) {
        await socket.close();
        return;
      }
      open(socket);
    } catch (_) {
      await close();
    }
  }

  void open(RawSocket socket) {
    _socket = socket;
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      socket.writeEventsEnabled = false;
      _events = socket.listen(
        (event) {
          if (_closed) return;
          try {
            if (event == RawSocketEvent.read) {
              final bytes = socket.read(65536);
              if (bytes != null) _frames.add(bytes, _receive);
            } else if (event == RawSocketEvent.write) {
              _drain();
            } else {
              unawaited(close());
            }
          } catch (_) {
            unawaited(close());
          }
        },
        onDone: close,
        onError: (Object _) => close(),
      );
      _drain();
    } catch (_) {
      unawaited(close());
    }
  }

  void _receive(Uint8List bytes) {
    if (_closed) return;
    if (mux != null && _deadline.isActive) {
      final owner = mux!._route(bytes);
      if (owner == null ||
          owner._closed ||
          owner._onPacket == null ||
          (route != null && route != owner) ||
          (route == null &&
              (owner._connections.length >= 32 ||
                  owner._connections.containsKey(peer)))) {
        unawaited(close());
        return;
      }
      route = owner;
      owner._connections[peer] = this;
      // Knowing a ufrag is not authentication. Until the ICE agent replies
      // to a check, never pass additional frames as peer data, including
      // frames coalesced with a rejected check on the same socket read.
      _handlingCheck = true;
      try {
        owner._onPacket!(bytes, peer.$1, peer.$2);
      } finally {
        _handlingCheck = false;
      }
      return;
    }
    if (mux == null) _deadline.cancel();
    route!._onPacket?.call(bytes, peer.$1, peer.$2);
  }

  void send(Uint8List bytes) {
    if (_closed ||
        _queue.length >= 128 ||
        _buffered + bytes.length + 2 > 256 * 1024) {
      throw const SocketException('ICE TCP write buffer unavailable');
    }
    // A passive connection must receive a check that merits a response
    // before the first-packet deadline, even if it knew the public ufrag.
    if (mux != null && _deadline.isActive) {
      if (!_handlingCheck) throw const SocketException('ICE TCP check pending');
      _deadline.cancel();
    }
    final frame = Uint8List(2 + bytes.length);
    ByteData.sublistView(frame).setUint16(0, bytes.length);
    frame.setAll(2, bytes);
    _queue.add(frame);
    _buffered += frame.length;
    _drain();
  }

  void _drain() {
    final socket = _socket;
    if (socket == null || _closed) return;
    while (_queue.isNotEmpty) {
      final frame = _queue.first;
      final written = socket.write(frame, _offset);
      _offset += written;
      _buffered -= written;
      if (_offset < frame.length) {
        socket.writeEventsEnabled = true;
        return;
      }
      _queue.removeFirst();
      _offset = 0;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _deadline.cancel();
    _connecting?.cancel();
    _queue.clear();
    mux?._incoming.remove(this);
    route?._connections.remove(peer);
    await _socket?.close();
    await _events?.cancel();
  }
}

/// Incremental RFC 4571 decoder. Each emitted payload owns its buffer.
/// A zero-length frame is a null packet and has no ICE payload.
final class IceTcpFrames {
  final _header = Uint8List(2);
  Uint8List? _payload;
  int _offset = 0;

  void add(Uint8List bytes, void Function(Uint8List) emit) {
    var cursor = 0;
    while (cursor < bytes.length) {
      final target = _payload ?? _header;
      final count = (target.length - _offset).clamp(0, bytes.length - cursor);
      target.setRange(_offset, _offset + count, bytes, cursor);
      cursor += count;
      _offset += count;
      if (_offset != target.length) continue;
      _offset = 0;
      if (_payload == null) {
        final size = ByteData.sublistView(_header).getUint16(0);
        if (size != 0) _payload = Uint8List(size);
      } else {
        _payload = null;
        emit(target);
      }
    }
  }
}
