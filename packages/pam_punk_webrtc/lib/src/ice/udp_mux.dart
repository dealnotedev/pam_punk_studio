// Portions ported from pion/ice v4.4.10 udp_mux.go and udp_muxed_conn.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../stun/message.dart';
import 'configuration.dart';
import 'transport.dart';

typedef _Endpoint = (InternetAddress, int);
typedef _Transaction = (_Endpoint, String);

/// Share one socket across agents, including their STUN discovery requests.
/// The application owns the mux. Closing an agent retires only its own route.
final class IceUdpMux {
  IceUdpMux._(this._socket) {
    _socket.listen(_receive, (error) => unawaited(_shutdown(error)));
  }
  static Future<IceUdpMux> bind(InternetAddress address, {int port = 0}) async {
    if (!isIceAddress(address)) throw ArgumentError.value(address, 'address');
    return IceUdpMux._(await UdpTransport.bind(address, port: port));
  }

  final UdpTransport _socket;
  final _users = <String, MuxRoute>{};
  final _destinations = <_Endpoint, MuxRoute>{};
  final _pending = <_Transaction, MuxRoute>{};
  bool _closed = false;
  InternetAddress get address => _socket.address;
  int get port => _socket.port;

  MuxRoute attach(String ufrag) {
    if (_closed || _users.containsKey(ufrag)) {
      throw StateError('Unavailable ICE UDP mux route');
    }
    if (!RegExp(r'^[A-Za-z0-9+/]{4,256}$').hasMatch(ufrag)) {
      throw ArgumentError('Invalid ICE ufrag');
    }
    return _users[ufrag] = MuxRoute._(this, ufrag);
  }

  void _receive(Uint8List data, InternetAddress ip, int port) {
    final endpoint = (ip, port);
    MuxRoute? owner;
    if (StunMessage.isMessage(data)) {
      try {
        final packet = StunMessage.decode(data);
        if (packet.isBindingRequest) {
          owner = _users[packet.username?.split(':').first];
        } else {
          // Leave the transaction registered until the client authenticates
          // the response. An invalid HMAC must not consume the transaction.
          owner = _pending[(endpoint, base64.encode(packet.transactionId))];
        }
      } on FormatException {
        return;
      }
    } else {
      owner = _destinations[endpoint];
    }
    owner?._packet?.call(data, ip, port);
  }

  Future<void> _shutdown(Object error) async {
    if (_closed) return;
    _closed = true;
    for (final child in _users.values.toList()) {
      final notify = child._error;
      await child.close();
      notify?.call(error);
    }
    await _socket.close();
  }

  Future<void> close() => _shutdown(const SocketException.closed());
}

final class MuxRoute implements IceTransport {
  MuxRoute._(this._owner, this._ufrag);
  final IceUdpMux _owner;
  final String _ufrag;
  PacketHandler? _packet;
  void Function(Object)? _error;
  bool _closed = false;
  @override
  InternetAddress get address => _owner.address;
  @override
  int get port => _owner.port;

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_closed || _packet != null) {
      throw StateError('Unavailable ICE UDP mux route');
    }
    _packet = onPacket;
    _error = onError;
  }

  /// Only authenticated nomination can route non-STUN datagrams to a user.
  bool select(InternetAddress ip, int port) {
    final endpoint = (ip, port);
    final previous = _owner._destinations[endpoint];
    if (previous != null && previous != this) return false;
    _owner._destinations.removeWhere((_, route) => route == this);
    _owner._destinations[endpoint] = this;
    return true;
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closed || _owner._closed) throw const SocketException.closed();
    if (StunMessage.isMessage(bytes) && bytes.first == 0 && bytes[1] == 1) {
      final id = base64.encode(Uint8List.sublistView(bytes, 8, 20));
      final pending = _owner._pending;
      if (pending.length >= 4096) pending.remove(pending.keys.first);
      pending[((address, port), id)] = this;
    }
    _owner._socket.send(bytes, address, port);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _owner._users.remove(_ufrag);
    _owner._destinations.removeWhere((_, route) => route == this);
    _owner._pending.removeWhere((_, route) => route == this);
    _packet = null;
    _error = null;
  }
}
