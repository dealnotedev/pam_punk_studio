// Portions ported from pion/ice v4.4.10 udp_mux.go, udp_muxed_conn.go,
// udp_mux_multi.go and udp_mux_universal.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../stun/client.dart';
import '../stun/message.dart';
import 'configuration.dart';
import 'mux_addresses.dart';
import 'transport.dart';

typedef _Endpoint = (InternetAddress, int);
typedef _Transaction = (_Endpoint, String, int);
typedef _RouteKey = (String, String?);

/// Application-owned UDP port shared by multiple ICE generations. Discovery
/// results are shared only on the same local socket and STUN server endpoint.
final class IceUdpMux {
  IceUdpMux._(this.address, this.port, this._ports);

  /// A wildcard selects all usable interfaces at bind time, including
  /// loopback. [listenAddresses] restricts this set. Use one socket per
  /// interface on the same port so replies retain their correct source IP
  /// without depending on OS-specific destination address metadata.
  static Future<IceUdpMux> bind(
    InternetAddress address, {
    int port = 0,
    Iterable<InternetAddress>? listenAddresses,
    Duration xorMappedAddressCacheTtl = const Duration(seconds: 25),
    PacketHandler? onUnhandledPacket,
  }) async {
    RangeError.checkValueInInterval(port, 0, 65535, 'port');
    if (xorMappedAddressCacheTtl.isNegative) {
      throw ArgumentError.value(
        xorMappedAddressCacheTtl,
        'xorMappedAddressCacheTtl',
      );
    }
    final selected = await muxAddresses(address, listenAddresses);
    final ports = <InternetAddress, _MuxPort>{};
    try {
      for (final ip in selected) {
        final socket = await UdpTransport.bind(ip, port: port);
        port = socket.port;
        ports[ip] = _MuxPort(
          socket,
          xorMappedAddressCacheTtl,
          onUnhandledPacket,
        );
      }
      return IceUdpMux._(address, port, ports);
    } catch (_) {
      await Future.wait([for (final p in ports.values) p.close()]);
      rethrow;
    }
  }

  final InternetAddress address;
  final int port;
  final Map<InternetAddress, _MuxPort> _ports;
  Future<void>? _closing;

  bool get isClosed => _closing != null || _ports.values.every((p) => p.closed);
  bool supports(InternetAddress local) => _ports[local]?.closed == false;
  List<InternetAddress> get listenAddresses =>
      List.unmodifiable(_ports.keys.where(supports));

  _MuxPort _local(InternetAddress? address, [InternetAddress? server]) {
    if (isClosed) throw const SocketException.closed();
    final choices = _ports.values.where(
      (p) =>
          !p.closed &&
          (address == null || p.socket.address == address) &&
          (server == null || p.compatible(server)),
    );
    if (choices.length != 1) {
      throw ArgumentError('Specify one compatible local UDP mux address');
    }
    return choices.single;
  }

  /// Each call returns a separately closable handle. A URL distinguishes
  /// different server routes owned by the same generation, as in GetConnForURL.
  MuxRoute attach(String ufrag, {InternetAddress? address, String? url}) {
    if (!RegExp(r'^[A-Za-z0-9+/]{4,256}$').hasMatch(ufrag)) {
      throw ArgumentError('Invalid ICE ufrag');
    }
    if (url != null && (url.isEmpty || url.length > 1024)) {
      throw ArgumentError('Invalid UDP mux route URL');
    }
    return _local(address).attach((ufrag, url));
  }

  /// Query the public mapping on the actual shared socket. Concurrent
  /// cache misses use independent transactions, deadlines and cancellation.
  Future<StunAddress> getXorMappedAddress(
    InternetAddress server,
    int port, {
    InternetAddress? address,
    Duration timeout = const Duration(seconds: 5),
    Future<void>? cancelled,
  }) async =>
      _local(address, server).discover(server, port, timeout, cancelled);

  Future<void> removeByUfrag(String ufrag) async {
    await Future.wait([
      for (final p in _ports.values)
        for (final route in p.handles.where((r) => r._key.$1 == ufrag).toList())
          route.close(),
    ]);
  }

  Future<void> close() =>
      _closing ??= Future.wait<void>([for (final p in _ports.values) p.close()])
          .then((_) {});
}

/// One physical socket. Discovery, ICE responses, incoming checks and
/// selected traffic have separate routing keys, in that order.
final class _MuxPort {
  _MuxPort(this.socket, this.ttl, this.unhandled)
    : _client = StunClient(send: socket.send) {
    socket.listen(_receive, (error) => unawaited(close(error)));
  }

  final UdpTransport socket;
  final Duration ttl;
  final PacketHandler? unhandled;
  final StunClient _client;
  final _clock = Stopwatch()..start();
  final _cache = <_Endpoint, ({StunAddress mapped, Duration completed})>{};
  final _lookups = <String, MuxRoute?>{};
  final _users = <_RouteKey, Set<MuxRoute>>{};
  final _selected = <_Endpoint, _RouteKey>{};
  final _pending = <_Transaction, ({MuxRoute owner, Duration expires})>{};
  bool closed = false;

  Iterable<MuxRoute> get handles => _users.values.expand((routes) => routes);

  bool compatible(InternetAddress ip) =>
      ip.type == socket.address.type &&
      ip.isLoopback == socket.address.isLoopback &&
      isIceAddress(ip);

  MuxRoute attach(_RouteKey key) {
    final handle = MuxRoute._(this, key);
    (_users[key] ??= {}).add(handle);
    return handle;
  }

  Future<StunAddress> discover(
    InternetAddress server,
    int port,
    Duration timeout,
    Future<void>? cancelled, {
    MuxRoute? owner,
  }) async {
    if (closed || (owner?._closed ?? false)) {
      throw const SocketException.closed();
    }
    if (!compatible(server) ||
        port < 1 ||
        port > 65535 ||
        timeout <= Duration.zero) {
      throw ArgumentError('Invalid STUN endpoint or timeout');
    }
    final endpoint = (server, port);
    final cached = _cache[endpoint];
    if (cached != null) {
      if (_clock.elapsed - cached.completed < ttl) return cached.mapped;
      _cache.remove(endpoint);
    }
    if (_lookups.length >= 4096) {
      throw const SocketException('Too many STUN transactions');
    }
    final request = StunMessage.bindingRequest();
    final id = base64.encode(request.transactionId);
    _lookups[id] = owner;
    try {
      final reply = await Future.any<StunMessage>([
        _client.transact(request, server, port, timeout: timeout),
        if (cancelled != null)
          cancelled.then<StunMessage>(
            (_) => throw const SocketException('STUN discovery cancelled'),
          ),
      ]);
      if (closed || (owner?._closed ?? false)) {
        throw const SocketException.closed();
      }
      if (!reply.isBindingSuccess) {
        throw SocketException('STUN discovery failed (${reply.errorCode})');
      }
      final mapped = reply.xorMappedAddress ?? reply.mappedAddress;
      if (mapped == null || mapped.port == 0 || !compatible(mapped.address)) {
        throw const FormatException('Invalid reflexive address');
      }
      if (ttl > Duration.zero) {
        if (_cache.length >= 256) _cache.remove(_cache.keys.first);
        _cache[endpoint] = (mapped: mapped, completed: _clock.elapsed);
      }
      return mapped;
    } on StateError {
      throw const SocketException('STUN discovery cancelled');
    } finally {
      _lookups.remove(id);
      _client.cancel(request.transactionId);
    }
  }

  MuxRoute? _listener(_RouteKey? key) =>
      _users[key]?.where((r) => r._packet != null).firstOrNull;

  void _receive(Uint8List data, InternetAddress ip, int port) {
    if (closed || !compatible(ip) || port == 0) return;
    final endpoint = (ip, port);
    MuxRoute? owner;
    if (StunMessage.isMessage(data)) {
      try {
        final packet = StunMessage.decode(data);
        if (packet.messageClass == StunClass.success ||
            packet.messageClass == StunClass.error) {
          final id = base64.encode(packet.transactionId);
          if (_lookups.containsKey(id)) {
            // The client also checks method, remote address, port and any
            // fingerprint. Never pass these responses to an agent.
            _client.receive(packet, ip, port);
            return;
          }
          final pending = _pending[(endpoint, id, packet.method)];
          if (pending != null && _clock.elapsed < pending.expires) {
            // Keep the entry until its expiry. Only the owning agent can
            // authenticate a reply; a bad MAC must not consume its request.
            owner = pending.owner;
          }
        } else if (packet.isBindingRequest) {
          final ufrag = packet.username?.split(':').first;
          if (ufrag == null || ufrag.isEmpty) return;
          final selected = _selected[endpoint];
          owner = _listener(selected?.$1 == ufrag ? selected : (ufrag, null));
          if (owner == null) {
            final matching = _users.keys.where((key) => key.$1 == ufrag);
            if (matching.length == 1) owner = _listener(matching.single);
          }
        }
      } on FormatException {
        return;
      }
    } else {
      owner = _listener(_selected[endpoint]);
    }
    (owner?._packet ?? unhandled)?.call(data, ip, port);
  }

  void send(MuxRoute route, Uint8List bytes, InternetAddress ip, int port) {
    if (closed || route._closed) throw const SocketException.closed();
    if (!compatible(ip) || port < 1 || port > 65535) {
      throw ArgumentError('Invalid UDP mux destination');
    }
    if (StunMessage.isMessage(bytes)) {
      final message = StunMessage.decode(bytes);
      if (message.messageClass == StunClass.request) {
        final id = base64.encode(message.transactionId);
        final key = ((ip, port), id, message.method);
        final previous = _pending[key];
        final now = _clock.elapsed;
        if (_lookups.containsKey(id) ||
            (previous != null &&
                previous.owner != route &&
                previous.expires > now)) {
          throw const SocketException('UDP mux transaction already in use');
        }
        if (_pending.length >= 4096) {
          _pending.removeWhere((_, p) => p.expires <= now);
          if (_pending.length >= 4096 && previous == null) {
            throw const SocketException(
              'Too many pending UDP mux transactions',
            );
          }
        }
        _pending[key] = (
          owner: route,
          expires: now + const Duration(minutes: 1),
        );
      }
    }
    socket.send(bytes, ip, port);
  }

  void detach(MuxRoute route) {
    final users = _users[route._key]!;
    users.remove(route);
    if (users.isEmpty) {
      _users.remove(route._key);
      _selected.removeWhere((_, key) => key == route._key);
    }
    _pending.removeWhere((_, p) => p.owner == route);
    for (final entry in _lookups.entries) {
      if (entry.value == route) _client.cancel(base64.decode(entry.key));
    }
  }

  Future<void> close([Object error = const SocketException.closed()]) async {
    if (closed) return;
    closed = true;
    _client.close(error: error);
    _cache.clear();
    for (final child in handles.toList()) {
      final notify = child._error;
      await child.close();
      notify?.call(error);
    }
    await socket.close();
  }
}

final class MuxRoute implements IceTransport {
  MuxRoute._(this._owner, this._key);
  final _MuxPort _owner;
  final _RouteKey _key;
  PacketHandler? _packet;
  void Function(Object)? _error;
  bool _closed = false;
  @override
  InternetAddress get address => _owner.socket.address;
  @override
  int get port => _owner.socket.port;

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_closed || _packet != null) {
      throw StateError('Unavailable ICE UDP mux route');
    }
    _packet = onPacket;
    _error = onError;
  }

  Future<StunAddress> getXorMappedAddress(
    InternetAddress server,
    int port, {
    Duration timeout = const Duration(seconds: 5),
    Future<void>? cancelled,
  }) => _owner.discover(server, port, timeout, cancelled, owner: this);

  /// Only authenticated nomination can route non-STUN datagrams to a user.
  bool select(InternetAddress ip, int port) {
    if (_closed ||
        _owner.closed ||
        !_owner.compatible(ip) ||
        port < 1 ||
        port > 65535) {
      return false;
    }
    final endpoint = (ip, port);
    final previous = _owner._selected[endpoint];
    if (previous != null && previous != _key) return false;
    _owner._selected.removeWhere((_, key) => key == _key);
    _owner._selected[endpoint] = _key;
    return true;
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) =>
      _owner.send(this, bytes, address, port);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _owner.detach(this);
    _packet = null;
    _error = null;
  }
}
