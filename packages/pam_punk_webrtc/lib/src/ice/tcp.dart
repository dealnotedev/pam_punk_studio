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
import 'mux_addresses.dart';
import 'transport.dart';

typedef _Endpoint = (InternetAddress, int);

/// A passive ICE-TCP port shared by multiple ICE generations and interfaces.
/// First Binding requests can arrive before their generation attaches.
final class IceTcpMux {
  IceTcpMux._(this.address, this.port, this._listeners);

  final InternetAddress address;
  final int port;
  final Map<InternetAddress, _TcpListener> _listeners;
  Future<void>? _closing;

  /// A wildcard binds all usable interfaces, optionally restricted to
  /// [listenAddresses]. An IPv6 wildcard also accepts IPv4 interfaces.
  /// [timeout] guards receipt of the first request. [pendingTimeout] defaults
  /// to the same duration and limits waiting for the matching generation.
  static Future<IceTcpMux> bind(
    InternetAddress address, {
    int port = 0,
    Duration timeout = const Duration(seconds: 30),
    Duration? pendingTimeout,
    Iterable<InternetAddress>? listenAddresses,
    Future<void>? cancelled,
  }) async {
    RangeError.checkValueInInterval(port, 0, 65535, 'port');
    pendingTimeout ??= timeout;
    if (timeout <= Duration.zero || pendingTimeout <= Duration.zero) {
      throw ArgumentError('Expected positive ICE TCP timeouts');
    }
    final selected = await muxAddresses(address, listenAddresses);
    final listeners = <InternetAddress, _TcpListener>{};
    try {
      for (final ip in selected) {
        final server = await RawServerSocket.bind(
          ip,
          port,
          backlog: 32,
          v6Only: ip.type == InternetAddressType.IPv6,
        );
        port = server.port;
        listeners[ip] = _TcpListener(server, timeout, pendingTimeout);
      }
      final mux = IceTcpMux._(address, port, listeners);
      if (cancelled != null) unawaited(cancelled.then((_) => mux.close()));
      return mux;
    } catch (_) {
      await Future.wait([
        for (final listener in listeners.values) listener.close(),
      ]);
      rethrow;
    }
  }

  bool get isClosed =>
      _closing != null || _listeners.values.every((l) => l._closed);
  bool supports(InternetAddress local) => _listeners[local]?._closed == false;
  List<InternetAddress> get listenAddresses =>
      List.unmodifiable(_listeners.keys.where(supports));

  /// Connections waiting for a matching generation to start listening.
  int get pendingConnections => _listeners.values
      .expand((listener) => listener._incoming)
      .where((connection) => connection.waitingUfrag != null)
      .length;

  /// Reserve an exclusive route. Closing it leaves the listener alive.
  TcpTransport attach(String ufrag, {InternetAddress? address}) =>
      _local(ufrag, address)._attach(ufrag);

  /// Acquire a shared route for this generation and interface. Every call
  /// owns a separate handle. Packets go to the first listening handle and
  /// advance to the next when it closes. Only closing the last handle tears
  /// down accepted streams. An exclusive [attach] cannot be shared.
  IceTransport acquire(String ufrag, {InternetAddress? address}) =>
      _local(ufrag, address)._acquire(ufrag);

  _TcpListener _local(String ufrag, InternetAddress? address) {
    if (!_fragment.hasMatch(ufrag)) {
      throw ArgumentError('Invalid ICE username fragment');
    }
    if (isClosed) throw const SocketException.closed();
    final available = listenAddresses;
    if (address == null && available.length == 1) address = available.single;
    if (address == null || !supports(address)) {
      throw ArgumentError('Specify one compatible local TCP mux address');
    }
    return _listeners[address]!;
  }

  Future<void> removeByUfrag(String ufrag) async {
    await Future.wait([
      for (final listener in _listeners.values) listener._remove(ufrag),
    ]);
  }

  Future<void> close() => _closing ??= Future.wait<void>([
    for (final l in _listeners.values) l.close(),
  ]).then((_) {});
}

final _fragment = RegExp(r'^[a-zA-Z0-9+/]{4,256}$');

final class _TcpListener {
  _TcpListener(this._server, this._timeout, this.pendingTimeout) {
    _events = _server.listen(
      _accept,
      onError: _fail,
      onDone: () => _fail(const SocketException.closed()),
    );
  }

  final RawServerSocket _server;
  final Duration _timeout;
  final Duration pendingTimeout;
  late final StreamSubscription<RawSocket> _events;
  final _routes = <String, TcpTransport>{};
  final _incoming = <_TcpConnection>{};
  bool _closed = false;

  InternetAddress get address => _server.address;
  int get port => _server.port;

  TcpTransport _attach(String ufrag) {
    if (_closed) throw const SocketException.closed();
    if (_routes.length >= 128 || _routes.containsKey(ufrag)) {
      throw const SocketException('ICE TCP listener generation unavailable');
    }
    return _routes[ufrag] = TcpTransport._passive(this, ufrag);
  }

  IceTransport _acquire(String ufrag) {
    final existing = _routes[ufrag];
    if (existing != null && existing._leases.isEmpty) {
      throw const SocketException('ICE TCP route already exclusively attached');
    }
    final owner = existing ?? _attach(ufrag);
    final lease = _TcpLease(owner);
    owner._leases.add(lease);
    return lease;
  }

  void _accept(RawSocket socket) {
    final peer = (socket.remoteAddress, socket.remotePort);
    if (_closed || _incoming.length >= 128 || !_compatible(address, peer)) {
      unawaited(socket.close());
      return;
    }
    final connection = _TcpConnection(peer, _timeout, mux: this);
    _incoming.add(connection);
    connection.open(socket);
  }

  String? _destination(Uint8List frame) {
    final request = StunMessage.decode(frame);
    if (!request.isBindingRequest) return null;
    final name = request.username?.split(':');
    if (name == null || name.length != 2 || !name.every(_fragment.hasMatch)) {
      return null;
    }
    return _routes.containsKey('') ? '' : name.first;
  }

  void _ready(String ufrag) {
    for (final connection in _incoming) {
      if (connection.waitingUfrag == ufrag) {
        scheduleMicrotask(connection.resume);
      }
    }
  }

  Future<void> _remove(String ufrag) =>
      _routes[ufrag]?.close() ?? _dropPending(ufrag);

  Future<void> _dropPending(String ufrag) async {
    final pending = _incoming.where((c) => c.waitingUfrag == ufrag).toList();
    await Future.wait([for (final c in pending) c.close()]);
  }

  void _fail(Object error) {
    if (_closed) return;
    final handlers = [
      for (final owner in _routes.values)
        if (owner._leases.isEmpty)
          owner._onError
        else
          for (final lease in owner._leases) lease._onError,
    ];
    unawaited(close());
    for (final handler in handlers) {
      handler?.call(error);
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

/// Shared ownership applies to the passive route, including all of its
/// already authenticated streams. An individual lease owns no socket.
final class _TcpLease implements IceTransport {
  _TcpLease(this._owner);
  final TcpTransport _owner;
  PacketHandler? _onPacket;
  void Function(Object)? _onError;
  bool _closed = false;

  @override
  InternetAddress get address => _owner.address;
  @override
  int get port => _owner.port;

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_closed || _owner._closed || _onPacket != null) {
      throw StateError('ICE TCP handle unavailable');
    }
    _onPacket = onPacket;
    _onError = onError;
    _owner._selectReader();
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closed) throw const SocketException.closed();
    _owner.send(bytes, address, port);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _onPacket = null;
    _onError = null;
    if (_owner._closed) return;
    _owner._leases.remove(this);
    if (_owner._leases.isEmpty) {
      await _owner.close();
    } else {
      _owner._selectReader();
    }
  }
}

/// A passive route replies on the accepted stream, using its actual source
/// port. An active route dials on the first check for each remote listener.
final class TcpTransport implements IceTransport {
  TcpTransport._passive(_TcpListener mux, String ufrag)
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
    _validate(address, timeout);
    final mux = await IceTcpMux.bind(
      address,
      port: port,
      timeout: timeout,
      cancelled: cancelled,
    );
    return mux._listeners[address]!._attach('');
  }

  final _TcpListener? _mux;
  final String? _ufrag;
  final Duration _timeout;
  final IceTcpType tcpType;
  @override
  final InternetAddress address;
  @override
  final int port;
  final _connections = <_Endpoint, _TcpConnection>{};
  final _leases = <_TcpLease>{};
  PacketHandler? _onPacket;
  void Function(Object)? _onError;
  bool _closed = false;

  void _selectReader() {
    final reader = _leases
        .where((lease) => lease._onPacket != null)
        .firstOrNull;
    _onPacket = reader?._onPacket;
    if (reader != null) _mux!._ready(_ufrag!);
  }

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_closed || _onPacket != null) {
      throw StateError('ICE TCP route unavailable');
    }
    _onPacket = onPacket;
    _onError = onError;
    _mux?._ready(_ufrag!);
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
    _leases.clear();
    _onPacket = null;
    _onError = null;
    _mux?._routes.remove(_ufrag);
    final connections = _connections.values.toList();
    await Future.wait([
      for (final c in connections) c.close(),
      if (_mux != null && _ufrag != '') _mux._dropPending(_ufrag!),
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
  final _TcpListener? mux;
  TcpTransport? route;
  late Timer _deadline;
  String? waitingUfrag;
  Uint8List? _firstCheck;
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

  void resume() {
    final check = _firstCheck;
    if (_closed || check == null) return;
    try {
      _firstCheck = null;
      waitingUfrag = null;
      _socket!.readEventsEnabled = true;
      _receive(check);
    } catch (_) {
      unawaited(close());
    }
  }

  void _receive(Uint8List bytes) {
    if (_closed) return;
    if (mux != null && _deadline.isActive) {
      final name = mux!._destination(bytes);
      final owner = mux!._routes[name];
      if (name != null &&
          route == null &&
          owner?._onPacket == null &&
          _firstCheck == null &&
          bytes.length <= 8192) {
        // Bound pending memory to one Binding request per connection.
        // Never replay opaque data received before authenticated routing.
        _socket!.readEventsEnabled = false;
        waitingUfrag = name;
        _firstCheck = bytes;
        _deadline.cancel();
        _deadline = Timer(mux!.pendingTimeout, close);
        return;
      }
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
    _firstCheck = null;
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
