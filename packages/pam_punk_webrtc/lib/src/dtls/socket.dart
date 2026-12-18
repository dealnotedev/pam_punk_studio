import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../ice/transport.dart';
import 'engine.dart';

typedef DtlsAddress = ({InternetAddress address, int port});

/// One DTLS association. Clients own their UDP socket. Accepted associations
/// share the UDP port of their [DtlsListener] until it closes.
final class DtlsSocket {
  DtlsSocket._(this._udp, this._remote, DtlsConfig config, [this._listener])
    : local = (address: _udp.address, port: _udp.port) {
    connection = DtlsConnection(
      isClient: _listener == null,
      config: config,
      transmit: (data) => _udp.send(data, _remote.address, _remote.port),
      onData: _deliver,
      onConnected: () {
        if (_listener == null) {
          _accepted = true;
        } else {
          _listener._accept(this);
        }
      },
      onError: _error,
      onClosed: () => unawaited(_finish()),
    );
  }

  /// Complete a DTLS client handshake over UDP. [cancelled] applies only
  /// until the handshake completes. The caller supplies the peer's expected
  /// name and authentication policy in [config].
  static Future<DtlsSocket> connect(
    InternetAddress address,
    int port, {
    required DtlsConfig config,
    InternetAddress? bindAddress,
    int bindPort = 0,
    Future<void>? cancelled,
  }) async {
    RangeError.checkValueInInterval(port, 1, 65535, 'port');
    RangeError.checkValueInInterval(bindPort, 0, 65535, 'bindPort');
    final bind =
        bindAddress ??
        (address.type == InternetAddressType.IPv4
            ? InternetAddress.anyIPv4
            : InternetAddress.anyIPv6);
    if (bind.type != address.type) {
      throw ArgumentError('DTLS endpoints must use the same address family');
    }
    cancelled?.ignore();
    final udp = await UdpTransport.bind(bind, port: bindPort);
    DtlsSocket? socket;
    try {
      socket = DtlsSocket._(udp, (address: address, port: port), config);
      udp.listen(socket._receive, socket._error);
      socket.connection.start();
      await Future.any<void>([
        socket.connection.connected,
        if (cancelled != null)
          cancelled.then<void>(
            (_) => throw const SocketException('DTLS handshake cancelled'),
          ),
      ]);
      if (socket._closed) throw const SocketException.closed();
      return socket;
    } catch (_) {
      await (socket?.close() ?? udp.close());
      rethrow;
    }
  }

  final UdpTransport _udp;
  final DtlsListener? _listener;
  final DtlsAddress local;
  DtlsAddress _remote;
  DtlsAddress get remote => _remote;
  late final DtlsConnection connection;
  final _packets = StreamController<Uint8List>();
  bool _closed = false;
  bool _accepted = false;
  String? _cid;
  int _queued = 0;
  Future<void>? _closing;

  /// Single-subscription stream, preserving application datagram boundaries.
  /// At most 64 packets are buffered for an absent or paused consumer.
  late final Stream<Uint8List> packets = _packets.stream.map((data) {
    _queued--;
    return data;
  });

  void _deliver(Uint8List data) {
    if (_closed || _queued >= 64) return;
    _queued++;
    _packets.add(data);
  }

  void _error(Object error) {
    if (_closed) return;
    if (_accepted) _packets.addError(error);
    unawaited(close());
  }

  void _receive(Uint8List bytes, InternetAddress address, int port) {
    if (_closed || port == 0) return;
    final from = (address: address, port: port);
    final changed = from != _remote;
    if (changed) {
      if (!connection.isConnected) return;
      final cid = connection.localConnectionId;
      if (cid == null ||
          cid.isEmpty ||
          _recordId(bytes, cid.length) != String.fromCharCodes(cid)) {
        return;
      }
    }
    try {
      // The ID is only a routing hint. A move needs authenticated data
      // advancing the receive sequence, even for packets within the window.
      final fresh = connection.receive(bytes);
      if (changed && fresh && !_closed && connection.isConnected) {
        _listener?._move(this, from);
        _remote = from;
      }
    } catch (error) {
      _error(error);
    }
  }

  void send(Uint8List data) {
    if (_closed) throw const SocketException.closed();
    connection.send(data);
  }

  Future<void> close() {
    if (!_closed) connection.close();
    return _finish();
  }

  Future<void> _finish() {
    if (_closed) return _closing ?? Future.value();
    _closed = true;
    // A stream without a subscriber can stay paused indefinitely.
    unawaited(_packets.close());
    return _closing = _listener?._forget(this) ?? _udp.close();
  }
}

/// A bounded DTLS server sharing one UDP socket across handshakes and
/// established associations. A failed handshake affects only its own peer.
final class DtlsListener {
  DtlsListener._(
    this._udp,
    this._config,
    this._maxPending,
    this._maxConnections,
    this._onConnectionAttempt,
  ) : address = _udp.address,
      port = _udp.port {
    _connections.onListen = _flush;
    _connections.onResume = _flush;
    _udp.listen(_receive, (error) {
      if (_closed) return;
      if (_accepting) _connections.addError(error);
      unawaited(close());
    });
  }

  /// [maxConnections] bounds all live associations including up to
  /// [maxPending] incomplete handshakes. [onConnectionAttempt] runs before
  /// allocating an association. Returning false silently denies that source.
  static Future<DtlsListener> bind(
    InternetAddress address,
    int port, {
    required DtlsConfig config,
    int maxPending = 64,
    int maxConnections = 256,
    bool Function(DtlsAddress remote)? onConnectionAttempt,
  }) async {
    RangeError.checkValueInInterval(port, 0, 65535, 'port');
    if (maxPending < 1 || maxConnections < 1) {
      throw ArgumentError('DTLS connection limits must be positive');
    }
    config.validate(isClient: false);
    final udp = await UdpTransport.bind(address, port: port);
    return DtlsListener._(
      udp,
      config,
      maxPending,
      maxConnections,
      onConnectionAttempt,
    );
  }

  final InternetAddress address;
  final int port;
  final UdpTransport _udp;
  final DtlsConfig _config;
  final int _maxPending, _maxConnections;
  final bool Function(DtlsAddress remote)? _onConnectionAttempt;
  final _peers = <DtlsAddress, DtlsSocket>{};
  final _ids = <String, DtlsSocket>{};
  final _ready = <DtlsSocket>{};
  final _connections = StreamController<DtlsSocket>();
  int _pending = 0;
  bool _accepting = true;
  bool _closed = false;
  Future<void>? _closing, _stopping, _released;

  /// Single-subscription stream of peers that completed their handshake.
  Stream<DtlsSocket> get connections => _connections.stream;

  void _receive(Uint8List packet, InternetAddress address, int port) {
    if (_closed || port == 0) return;
    final from = (address: address, port: port);
    var socket = _peers[from];
    if (socket == null && packet.isNotEmpty && packet.first == 25) {
      final cid = _recordId(packet, _config.connectionIdLength);
      if (cid != null) _ids[cid]?._receive(packet, address, port);
      return;
    }
    if (socket == null) {
      if (!_accepting ||
          _pending >= _maxPending ||
          _peers.length >= _maxConnections ||
          !_initialHello(packet)) {
        return;
      }
      try {
        if (_onConnectionAttempt?.call(from) == false || !_accepting) return;
      } catch (error, stack) {
        if (_accepting) _connections.addError(error, stack);
        return;
      }
      socket = DtlsSocket._(_udp, from, _config, this);
      _peers[from] = socket;
      _pending++;
      try {
        socket.connection.start();
      } catch (error) {
        socket._error(error);
        return;
      }
    }
    socket._receive(packet, address, port);
  }

  void _accept(DtlsSocket socket) {
    if (!_accepting || socket._closed || socket._accepted) return;
    final id = socket.connection.localConnectionId;
    if (id != null && id.isNotEmpty) {
      final key = String.fromCharCodes(id);
      if (_ids.containsKey(key)) {
        unawaited(socket.close());
        return;
      }
      socket._cid = key;
      _ids[key] = socket;
    }
    socket._accepted = true;
    _pending--;
    _ready.add(socket);
    _flush();
  }

  void _flush() {
    if (!_accepting || !_connections.hasListener || _connections.isPaused) {
      return;
    }
    for (final socket in _ready) {
      _connections.add(socket);
    }
    _ready.clear();
  }

  void _move(DtlsSocket socket, DtlsAddress to) {
    _peers.remove(socket.remote);
    _peers[to] = socket;
  }

  Future<void> _forget(DtlsSocket socket) {
    _peers.remove(socket.remote);
    _ready.remove(socket);
    if (!socket._accepted) _pending--;
    if (socket._cid != null) _ids.remove(socket._cid);
    if (!_accepting && _peers.isEmpty) return _release();
    return Future.value();
  }

  Future<void> _release() => _released ??= _udp.close();

  /// Stop accepting peers and finish [connections]. As in Pion listener.Close,
  /// sockets already handed to the caller stay usable. The last such socket
  /// releases the shared UDP port when it closes.
  Future<void> shutdown() => _stopping ??= _stopAccepting();

  Future<void> _stopAccepting() async {
    _accepting = false;
    unawaited(_connections.close());
    await Future.wait([
      for (final peer in _peers.values.toList())
        if (!peer._accepted || _ready.contains(peer)) peer.close(),
    ]);
    if (_peers.isEmpty) await _release();
  }

  /// Close both accepted associations and handshakes still in progress.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    await shutdown();
    for (final socket in _peers.values.toList()) {
      await socket.close();
    }
    await _release();
  }
}

// Admit only a DTLS 1.0/1.2 envelope carrying a sequence-zero ClientHello
// fragment. The engine validates the complete reassembled message.
bool _initialHello(Uint8List packet) {
  if (packet.length < 26 || packet.first != 22 || packet[13] != 1) return false;
  final data = ByteData.sublistView(packet);
  final version = data.getUint16(1);
  final length = data.getUint16(11);
  final size = data.getUint32(13) & 0xffffff;
  final offset = data.getUint32(18) & 0xffffff;
  final fragment = data.getUint32(21) & 0xffffff;
  return (version == 0xfefd || version == 0xfeff) &&
      data.getUint16(3) == 0 &&
      data.getUint16(17) == 0 &&
      13 + length <= packet.length &&
      size >= 42 &&
      fragment > 0 &&
      12 + fragment <= length &&
      offset + fragment <= size;
}

// An unrecognized source may carry only epoch-one records for a single
// negotiated connection ID. Never route a trailing plaintext alert or
// handshake from a different source to an existing association.
String? _recordId(Uint8List packet, int? length) {
  if (length == null || length <= 0) return null;
  final header = 13 + length;
  final data = ByteData.sublistView(packet);
  String? id;
  for (var pos = 0; pos < packet.length;) {
    if (packet.length - pos < header ||
        packet[pos] != 25 ||
        data.getUint16(pos + 1) != 0xfefd ||
        data.getUint16(pos + 3) != 1) {
      return null;
    }
    final next = String.fromCharCodes(packet, pos + 11, pos + 11 + length);
    if (id != null && next != id) return null;
    id = next;
    pos += header + data.getUint16(pos + 11 + length);
    if (pos > packet.length) return null;
  }
  return id;
}
