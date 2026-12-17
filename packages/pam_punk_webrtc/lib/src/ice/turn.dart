// Portions ported from pion/turn v5 client.go and internal/client/udp_conn.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../stun/client.dart';
import '../stun/connection.dart';
import '../stun/message.dart';
import '../stun/uri.dart';
import 'configuration.dart';
import 'transport.dart';
import 'turn_stream.dart';

/// A UDP relay allocation with long-term authentication. Only the link
/// between this client and its TURN server can use TCP, TLS or DTLS.
final class TurnTransport implements IceTransport {
  TurnTransport._(
    this._socket,
    this._server,
    this._port,
    this._username,
    this._timeout,
  ) : _client = StunClient(send: _socket.send);

  final IceTransport _socket;
  final InternetAddress _server;
  final int _port;
  final String _username;
  final Duration _timeout;
  final StunClient _client;
  late final String _realm;
  late String _nonce;
  Uint8List _key = Uint8List(0);
  bool _allocated = false;
  StunAddress? _relay;
  StunAddress? _mapped;
  StunAddress? get mapped => _mapped;
  PacketHandler? _onPacket;
  void Function(Object)? _onError;
  Timer? _refresh;
  Future<void>? _closing;
  final _permissions = <InternetAddress, _Permission>{};
  final _channels = <StunAddress, _Channel>{};
  final _byNumber = <int, StunAddress>{};
  int _buffered = 0;

  @override
  InternetAddress get address => _relay!.address;
  @override
  int get port => _relay!.port;

  static Future<TurnTransport> allocate({
    required InternetAddress bindAddress,
    required InternetAddress server,
    required int serverPort,
    required String username,
    required String password,
    required Duration timeout,
    StunUri? url,
    SecurityContext? context,
    StunDtlsDialer? dtlsDialer,
    IceProxyDialer? proxyDialer,
    Future<void>? cancelled,
  }) async {
    if (!isIceAddress(server) ||
        (url != null && (url.port != serverPort || !url.isTurn)) ||
        serverPort < 1 ||
        serverPort > 65535 ||
        username.isEmpty ||
        password.isEmpty ||
        timeout <= Duration.zero) {
      throw const FormatException('Invalid TURN server configuration');
    }
    final clock = Stopwatch()..start();
    final IceTransport socket;
    if (url != null && url.transport == 'tcp') {
      socket = await TurnStreamTransport.connect(
        bindAddress: bindAddress,
        server: server,
        serverPort: serverPort,
        timeout: timeout,
        tls: url.scheme == 'turns',
        host: url.host,
        context: context,
        proxyDialer: proxyDialer,
        cancelled: cancelled,
      );
    } else if (url != null && url.isSecure) {
      if (dtlsDialer == null) {
        throw UnsupportedError('Secure UDP TURN requires DTLS');
      }
      socket = _DtlsLink(
        await StunDtlsRequest.connect(
          dial: dtlsDialer,
          uri: url,
          bindAddress: bindAddress,
          serverAddress: server,
          timeout: timeout,
          cancelled: cancelled,
        ),
      );
    } else {
      socket = await UdpTransport.bind(bindAddress);
    }
    final turn = TurnTransport._(socket, server, serverPort, username, timeout);
    try {
      final remaining = timeout - clock.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('TURN connection timed out');
      }
      socket.listen(turn._receive, turn._fail);
      await Future.any<void>([
        turn._allocate(password),
        if (cancelled != null)
          cancelled.then<void>((_) {
            throw const SocketException('TURN allocation cancelled');
          }),
      ]).timeout(remaining);
      return turn;
    } catch (error) {
      await turn.close();
      if (error is StateError) {
        throw const SocketException('TURN socket closed');
      }
      rethrow;
    }
  }

  Future<StunMessage> _transact(StunMessage request, {bool signed = false}) {
    // TCP and TLS provide retransmission. An unsigned challenge or stale
    // nonce may still require a new transaction with fresh credentials.
    final reliable = _socket is TurnStreamTransport;
    return _client.transact(
      request,
      _server,
      _port,
      integrityKey: signed ? _key : null,
      allowUnauthenticatedError: signed,
      attempts: reliable ? 1 : 7,
      initialRto: reliable ? _timeout : const Duration(milliseconds: 500),
      timeout: _timeout,
    );
  }

  Future<void> _allocate(String password) async {
    final attributes = [
      // IP protocol 17 is UDP. The default relayed address family is IPv4.
      StunAttribute.uint32(StunAttr.requestedTransport, 17 << 24),
      if (_server.type == InternetAddressType.IPv6)
        StunAttribute.uint32(StunAttr.requestedAddressFamily, 2 << 24),
    ];
    final challenge = await _transact(
      StunMessage(
        method: StunMethod.allocate,
        attributes: attributes,
        fingerprint: true,
      ),
    );
    final realm = challenge.realm;
    final nonce = challenge.nonce;
    if (challenge.errorCode != 401 ||
        realm == null ||
        realm.isEmpty ||
        nonce == null ||
        nonce.isEmpty) {
      throw const FormatException('Missing TURN authentication challenge');
    }
    _realm = realm;
    _nonce = nonce;
    _key = StunMessage.longTermKey(_username, realm, password);
    final response = await _request(StunMethod.allocate, (_) => attributes);
    _allocated = true;
    final relay = response.address(StunAttr.xorRelayedAddress);
    if (relay == null ||
        !isIceAddress(relay.address) ||
        relay.port == 0 ||
        relay.address.type != _server.type ||
        (relay.address.isLoopback && !_server.isLoopback)) {
      throw const FormatException('Invalid TURN relayed address');
    }
    _relay = relay;
    _mapped = response.xorMappedAddress;
    _scheduleRefresh(response);
  }

  StunMessage _signed(
    int method,
    List<StunAttribute> Function(Uint8List) attributes,
  ) {
    final id = StunMessage.newTransactionId();
    return StunMessage(
      method: method,
      transactionId: id,
      attributes: [
        ...attributes(id),
        StunAttribute.text(StunAttr.username, _username),
        StunAttribute.text(StunAttr.realm, _realm),
        StunAttribute.text(StunAttr.nonce, _nonce),
      ],
      integrityKey: _key,
      fingerprint: true,
    );
  }

  Future<StunMessage> _request(
    int method,
    List<StunAttribute> Function(Uint8List) attributes,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final request = _signed(method, attributes);
      final response = await _transact(request, signed: true);
      if (response.messageClass == StunClass.success) return response;
      if (response.errorCode != 438 ||
          attempt >= 2 ||
          response.realm != _realm ||
          (response.nonce ?? '').isEmpty) {
        throw SocketException(
          'TURN method $method failed (${response.errorCode})',
        );
      }
      // A challenge may only rotate the nonce. The configured endpoint and
      // the realm from the first challenge remain fixed for the allocation.
      if (_nonce == request.nonce) _nonce = response.nonce!;
    }
  }

  void _scheduleRefresh(StunMessage response) {
    if (_closing != null) return;
    final seconds = response.uint32(StunAttr.lifetime);
    if (seconds == null || seconds == 0) {
      throw const FormatException(
        'Missing or expired TURN allocation lifetime',
      );
    }
    final lifetime = min(seconds, 3600);
    _refresh = Timer(Duration(seconds: lifetime) ~/ 2, () async {
      try {
        final updated = await _request(
          StunMethod.refresh,
          (_) => [StunAttribute.uint32(StunAttr.lifetime, lifetime)],
        );
        _scheduleRefresh(updated);
      } catch (error) {
        _fail(error);
      }
    });
  }

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    if (_onPacket != null || _closing != null) {
      throw StateError('TURN listener unavailable');
    }
    _onPacket = onPacket;
    _onError = onError;
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closing != null) throw StateError('TURN transport closed');
    if (port <= 0 ||
        port > 65535 ||
        !isIceAddress(address) ||
        address.type != this.address.type ||
        address.isLoopback != this.address.isLoopback ||
        bytes.length > 64000) {
      throw const FormatException('Invalid TURN peer or datagram');
    }
    final peer = (address: address, port: port);
    var permission = _permissions[address];
    if (permission == null) {
      if (_permissions.length >= 64) return;
      _permissions[address] = permission = _Permission(peer);
      unawaited(_grant(permission));
    }
    if (permission.ready) {
      _sendData(bytes, peer);
    } else if (permission.pending.length < 16 && _buffered < 128) {
      permission.pending.add((bytes: Uint8List.fromList(bytes), peer: peer));
      _buffered++;
    }
  }

  static StunAttribute _peer(StunAddress peer, Uint8List id) =>
      StunAttribute.address(
        StunAttr.xorPeerAddress,
        peer.address,
        peer.port,
        transactionId: id,
      );

  // TURN grants permission per IP, independent of the peer's UDP port.
  Future<void> _grant(_Permission permission) async {
    try {
      await _request(
        StunMethod.createPermission,
        (id) => [_peer(permission.peer, id)],
      );
    } catch (_) {
      // A denied destination must not invalidate unrelated candidate pairs.
      _permissions.remove(permission.peer.address);
      return;
    } finally {
      _buffered -= permission.pending.length;
    }
    if (_closing != null) return;
    permission.ready = true;
    permission.refresh = Timer(
      const Duration(minutes: 2),
      () => _grant(permission),
    );
    try {
      for (final packet in permission.pending) {
        _sendData(packet.bytes, packet.peer);
      }
    } catch (error) {
      _fail(error);
    } finally {
      permission.pending.clear();
    }
  }

  void _sendData(Uint8List bytes, StunAddress peer) {
    var channel = _channels[peer];
    if (channel == null && _channels.length < 128) {
      final number = 0x4000 + _channels.length;
      _channels[peer] = channel = _Channel(number);
      _byNumber[number] = peer;
      unawaited(_bind(channel, peer));
    }
    if (channel != null && channel.ready) {
      final frame = Uint8List(4 + bytes.length);
      ByteData.sublistView(frame)
        ..setUint16(0, channel.number)
        ..setUint16(2, bytes.length);
      frame.setAll(4, bytes);
      _socket.send(frame, _server, _port);
      return;
    }
    // A binding is an optimization. Send indications also work before the
    // server acknowledges ChannelBind and when it does not support channels.
    final id = StunMessage.newTransactionId();
    final message = StunMessage(
      method: StunMethod.send,
      messageClass: StunClass.indication,
      transactionId: id,
      attributes: [_peer(peer, id), StunAttribute(StunAttr.data, bytes)],
      fingerprint: true,
    );
    _socket.send(message.bytes, _server, _port);
  }

  Future<void> _bind(_Channel channel, StunAddress peer) async {
    if (_permissions[peer.address]?.ready != true) {
      channel.ready = false;
      return;
    }
    try {
      await _request(
        StunMethod.channelBind,
        (id) => [
          StunAttribute.uint32(StunAttr.channelNumber, channel.number << 16),
          _peer(peer, id),
        ],
      );
      if (_closing != null) return;
      channel.ready = true;
      channel.refresh = Timer(
        const Duration(minutes: 5),
        () => _bind(channel, peer),
      );
    } catch (_) {
      channel.ready = false;
    }
  }

  void _receive(Uint8List packet, InternetAddress source, int sourcePort) {
    if (_closing != null ||
        source != _server ||
        sourcePort != _port ||
        packet.length < 4) {
      return;
    }
    final StunAddress? peer;
    final Uint8List? payload;
    try {
      if (packet[0] & 0xc0 == 0x40) {
        final header = ByteData.sublistView(packet);
        peer = _byNumber[header.getUint16(0)];
        final size = header.getUint16(2);
        final available = packet.length - 4;
        if (available != size && available != ((size + 3) & ~3)) return;
        payload = Uint8List.sublistView(packet, 4, 4 + size);
      } else {
        final message = StunMessage.decode(packet);
        if (_client.receive(message, source, sourcePort)) return;
        if (message.method != StunMethod.data ||
            message.messageClass != StunClass.indication ||
            message.unknownRequiredAttributes.isNotEmpty ||
            (message.hasFingerprint && !message.checkFingerprint())) {
          return;
        }
        peer = message.address(StunAttr.xorPeerAddress);
        payload = message.get(StunAttr.data);
      }
    } on FormatException {
      return;
    }
    if (peer == null ||
        peer.port == 0 ||
        _permissions[peer.address]?.ready != true ||
        payload == null ||
        payload.isEmpty) {
      return;
    }
    _onPacket?.call(payload, peer.address, peer.port);
  }

  void _fail(Object error) {
    if (_closing != null) return;
    unawaited(close());
    _onError?.call(error);
  }

  @override
  Future<void> close() => _closing ??= _shutdown();

  Future<void> _shutdown() async {
    _refresh?.cancel();
    for (final permission in _permissions.values) {
      permission.refresh?.cancel();
    }
    for (final channel in _channels.values) {
      channel.refresh?.cancel();
    }
    _permissions.clear();
    _channels.clear();
    _byNumber.clear();
    _client.close();
    if (_allocated) {
      // Best effort, with no dependency on the remote server for local close.
      try {
        final release = _signed(
          StunMethod.refresh,
          (_) => [StunAttribute.uint32(StunAttr.lifetime, 0)],
        );
        _socket.send(release.bytes, _server, _port);
      } on IOException {
        // The socket itself may have failed.
      } on StateError {
        // A server may already have closed the stream.
      }
    }
    _key.fillRange(0, _key.length, 0);
    await _socket.close();
  }
}

/// Preserve datagram boundaries for STUN and TURN ChannelData alike.
final class _DtlsLink implements IceTransport {
  _DtlsLink(this._transport) : _remote = _transport.remote;
  final StunDtlsTransport _transport;
  final StunAddress _remote;
  StreamSubscription<Uint8List>? _subscription;
  bool _closed = false;

  @override
  InternetAddress get address => _transport.local.address;
  @override
  int get port => _transport.local.port;

  @override
  void listen(PacketHandler onPacket, void Function(Object) onError) {
    _subscription = _transport.packets.listen(
      (bytes) {
        if (!_closed) onPacket(bytes, _remote.address, _remote.port);
      },
      onError: (Object error) {
        if (!_closed) onError(error);
      },
      onDone: () {
        if (!_closed) onError(const SocketException.closed());
      },
    );
  }

  @override
  void send(Uint8List bytes, InternetAddress address, int port) {
    if (_closed || address != _remote.address || port != _remote.port) {
      throw const SocketException('Unavailable TURN DTLS endpoint');
    }
    _transport.send(bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _subscription?.cancel();
    } finally {
      await _transport.close();
    }
  }
}

final class _Permission {
  _Permission(this.peer);
  final StunAddress peer;
  final pending = <({Uint8List bytes, StunAddress peer})>[];
  Timer? refresh;
  bool ready = false;
}

final class _Channel {
  _Channel(this.number);
  final int number;
  Timer? refresh;
  bool ready = false;
}
