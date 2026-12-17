import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'loopback_offer.dart';
import 'peer_ice.dart';
import 'stun_binding.dart';

/// ICE-lite controlled endpoint for the interoperability harness.
/// Only the first authenticated nomination on a signaled 127.0.0.1 port
/// enables DTLS, and that port stays pinned throughout the session.
final class LoopbackIce implements PeerIce {
  LoopbackIce({required this._onDatagram, required this._onError});

  static final _address = InternetAddress.loopbackIPv4;
  final void Function(Uint8List) _onDatagram;
  final void Function(Object) _onError;
  final _pending = Queue<({Uint8List bytes, int port})>();
  late final LoopbackOffer _remote;
  late final StunBinding _checks;
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _events;
  bool _started = false;
  int? _nominated;
  bool _closed = false;

  @override
  Uint8List get remoteFingerprint => _remote.fingerprint;
  @override
  int get maxMessageSize => _remote.maxMessageSize;

  @override
  Future<String> answer(String offer, {required String fingerprint}) async {
    if (_closed || _started) throw StateError('ICE session already used');
    _started = true;
    _remote = LoopbackOffer.parse(offer);
    final socket = await RawDatagramSocket.bind(
      _address,
      0,
      reuseAddress: false,
    );
    if (_closed) {
      socket.close();
      throw StateError('ICE session closed during bind');
    }
    _socket = socket;
    try {
      final local = _remote.answer(socket.port, fingerprint);
      _checks = StunBinding(
        username: '${local.ufrag}:${_remote.ufrag}',
        password: local.password,
      );
      socket.writeEventsEnabled = false;
      _events = socket.listen(_handleEvent, onError: _fail);
      return local.sdp;
    } catch (_) {
      await close();
      rethrow;
    }
  }

  void _handleEvent(RawSocketEvent event) {
    if (_closed) return;
    try {
      if (event == RawSocketEvent.read) {
        final packet = _socket!.receive();
        if (packet == null ||
            packet.address != _address ||
            !_remote.ports.contains(packet.port) ||
            (_nominated != null && packet.port != _nominated)) {
          return;
        }
        final data = packet.data;
        if (data.isEmpty) return;
        if (data.first == 0) {
          final check = _checks.answer(data, packet.port);
          if (check == null) return;
          if (check.nominated) _nominated = packet.port;
          _send(check.response, packet.port);
        } else if (_nominated != null && data.first >= 20 && data.first <= 63) {
          _onDatagram(data);
        }
      } else if (event == RawSocketEvent.write) {
        while (_pending.isNotEmpty) {
          final packet = _pending.first;
          if (!_trySend(packet.bytes, packet.port)) return;
          _pending.removeFirst();
        }
      } else {
        throw const SocketException.closed();
      }
    } catch (error) {
      _fail(error);
    }
  }

  @override
  void send(Uint8List datagram) {
    final port = _nominated;
    if (_closed || port == null) throw StateError('No nominated ICE pair');
    _send(datagram, port);
  }

  void _send(Uint8List bytes, int port) {
    if (_pending.isEmpty && _trySend(bytes, port)) return;
    // Bound OS backpressure. DTLS/SCTP handle loss as on any UDP path.
    if (_pending.length < 128) {
      _pending.add((bytes: Uint8List.fromList(bytes), port: port));
    }
  }

  bool _trySend(Uint8List bytes, int port) {
    final socket = _socket!;
    if (socket.send(bytes, _address, port) > 0) return true;
    socket.writeEventsEnabled = true;
    return false;
  }

  void _fail(Object error) {
    if (_closed) return;
    unawaited(close());
    _onError(error);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pending.clear();
    _socket?.close();
    await _events?.cancel();
  }
}
