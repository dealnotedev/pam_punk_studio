import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

typedef PacketHandler = void Function(
  Uint8List bytes,
  InternetAddress address,
  int port,
);

/// The two low bits of the IP traffic class.
enum IceEcn { notEct, ect1, ect0, ce }

/// Optional extension for transports that receive IP control messages.
/// The getter describes only the packet being delivered to the listener.
abstract interface class IcePacketMetadata {
  IceEcn? get currentEcn;
}

/// A host socket or a TURN allocation. Each has its own STUN transaction
/// table, so even identical remote endpoints on two routes stay distinct.
abstract interface class IceTransport {
  InternetAddress get address;
  int get port;
  void listen(PacketHandler onPacket, void Function(Object) onError);
  void send(Uint8List bytes, InternetAddress address, int port);
  Future<void> close();
}

/// Interface discovery, DNS and host transport hooks. Overrides can run an
/// agent against a virtual network with no OS interfaces or real DNS.
class IceNetwork {
  const IceNetwork();

  Future<Map<InternetAddress, String>> interfaces() async => {
    for (final nic in await NetworkInterface.list(includeLoopback: true))
      for (final ip in nic.addresses) ip: nic.name,
  };

  Future<List<InternetAddress>> lookup(String host) =>
      InternetAddress.lookup(host);

  Future<IceTransport> bindUdp(InternetAddress ip, int port) =>
      UdpTransport.bind(ip, port: port);
}

final class UdpTransport implements IceTransport {
  /// Take ownership of a configured socket before it has a listener.
  UdpTransport.wrap(this._socket);
  static Future<UdpTransport> bind(
    InternetAddress address, {
    int port = 0,
  }) async => UdpTransport.wrap(
    await RawDatagramSocket.bind(address, port, reuseAddress: false),
  );

  final RawDatagramSocket _socket;
  final _queue =
      Queue<({Uint8List bytes, InternetAddress address, int port})>();
  StreamSubscription<RawSocketEvent>? _events;
  bool _closed = false;

  @override
  InternetAddress get address => _socket.address;
  @override
  int get port => _socket.port;

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    _socket.writeEventsEnabled = false;
    _events = _socket.listen(
      (event) {
        if (_closed) return;
        try {
          if (event == RawSocketEvent.read) {
            final packet = _socket.receive();
            if (packet != null && packet.data.isNotEmpty) {
              onPacket(packet.data, packet.address, packet.port);
            }
          } else if (event == RawSocketEvent.write) {
            while (_queue.isNotEmpty) {
              final next = _queue.first;
              if (!_trySend(next.bytes, next.address, next.port)) return;
              _queue.removeFirst();
            }
          } else {
            throw const SocketException.closed();
          }
        } catch (error) {
          onError(error);
        }
      },
      onError: (Object error) {
        // An ICMP port-unreachable for one ICE check must not invalidate
        // other destinations sharing the unconnected socket.
        if (error is SocketException &&
            const {10054, 10061, 111, 61}.contains(error.osError?.errorCode)) {
          return;
        }
        if (!_closed) onError(error);
      },
    );
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closed) throw StateError('ICE socket closed');
    if (_queue.isEmpty && _trySend(bytes, address, port)) return;
    // Make the destination part of each queue entry. One socket checks
    // multiple candidates. Bound buffering when Windows blocks a burst.
    if (_queue.length < 128) {
      _queue.add((
        bytes: Uint8List.fromList(bytes),
        address: address,
        port: port,
      ));
    }
  }

  bool _trySend(Uint8List bytes, InternetAddress address, int port) {
    if (_socket.send(bytes, address, port) > 0) return true;
    _socket.writeEventsEnabled = true;
    return false;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _queue.clear();
    _socket.close();
    await _events?.cancel();
  }
}
