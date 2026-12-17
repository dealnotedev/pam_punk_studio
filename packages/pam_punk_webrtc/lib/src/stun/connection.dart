// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'agent.dart';
import 'client.dart';
import 'message.dart';
import 'uri.dart';

/// RFC 8489 STUN over TCP/TLS has no extra length prefix. A read may split a
/// header, split a body, or contain several messages. Buffer one frame at most.
final class StunStreamDecoder
    extends StreamTransformerBase<Uint8List, StunMessage> {
  const StunStreamDecoder();

  @override
  Stream<StunMessage> bind(Stream<Uint8List> stream) async* {
    const header = StunMessage.headerSize;
    var frame = Uint8List(header);
    var count = 0;
    await for (final chunk in stream) {
      var start = 0;
      while (start < chunk.length) {
        final n = min(chunk.length - start, frame.length - count);
        frame.setRange(count, count + n, chunk, start);
        count += n;
        start += n;
        if (count < frame.length) continue;
        if (count == header) {
          final size = ByteData.sublistView(frame).getUint16(2);
          if (!StunMessage.isMessage(frame) || size % 4 != 0) {
            throw const FormatException('Invalid STUN stream header');
          }
          if (size != 0) {
            frame = Uint8List(header + size)..setAll(0, frame);
            continue;
          }
        }
        yield StunMessage.decode(frame);
        count = 0;
        frame = Uint8List(header);
      }
    }
    if (count != 0) throw const FormatException('Truncated STUN stream');
  }
}

/// A connected, datagram-preserving transport. Packets must only come from
/// [remote]. An injected DTLS implementation must authenticate the server
/// against the URI host and deliver only decrypted application records.
abstract interface class StunDatagramTransport {
  StunAddress get local;
  StunAddress get remote;
  Stream<Uint8List> get packets;
  void send(Uint8List bytes);
  Future<void> close();
}

/// A DTLS provider must authenticate the server before returning. Verify
/// either the certificate chain and URI hostname or the exact leaf certificate
/// against a trusted SHA-256 pin configured by the caller for that URI host.
/// [verifiedServerName] is the original host authenticated by that handshake.
abstract interface class StunDtlsTransport implements StunDatagramTransport {
  String get verifiedServerName;
}

typedef StunDtlsDialer = Future<StunDtlsTransport> Function(
  StunDtlsRequest request,
);

/// Connection requirements for a DTLS handshake. When ICE has
/// already selected an address, use it for routing and [uri] for identity.
final class StunDtlsRequest {
  StunDtlsRequest._(
    this.uri,
    this.bindAddress,
    this.serverAddress,
    this.timeout,
    this.cancelled,
  );

  /// Server identity for certificate verification or host-specific pin lookup.
  /// TURN credentials are withheld from the DTLS handshake.
  final StunUri uri;
  final InternetAddress? bindAddress;
  final InternetAddress? serverAddress;
  final Duration timeout;

  /// Completes if the caller abandons this handshake before it finishes.
  final Future<void> cancelled;

  static Future<StunDtlsTransport> connect({
    required StunDtlsDialer dial,
    required StunUri uri,
    required Duration timeout,
    InternetAddress? bindAddress,
    InternetAddress? serverAddress,
    Future<void>? cancelled,
  }) async {
    if (uri.scheme != 'turns' ||
        uri.transport != 'udp' ||
        timeout <= Duration.zero) {
      throw ArgumentError(
        'Expected a secure TURN datagram endpoint and a positive timeout',
      );
    }
    final abort = Completer<void>();
    final target = serverAddress ?? InternetAddress.tryParse(uri.host);
    final request = StunDtlsRequest._(
      StunUri.parse(uri.toString()),
      bindAddress,
      target,
      timeout,
      abort.future,
    );
    final opening = Future.sync(() => dial(request));
    final StunDtlsTransport transport;
    try {
      transport = await Future.any<StunDtlsTransport>([
        opening,
        if (cancelled != null)
          cancelled.then<StunDtlsTransport>(
            (_) => throw const SocketException('DTLS dial cancelled'),
          ),
      ]).timeout(timeout);
    } catch (_) {
      abort.complete();
      opening.then((t) => t.close()).ignore();
      rethrow;
    }
    try {
      if (transport.verifiedServerName.toLowerCase() != uri.host ||
          transport.remote.port != uri.port ||
          (target != null && transport.remote.address != target) ||
          (bindAddress != null && transport.local.address != bindAddress) ||
          transport.local.port < 1 ||
          transport.local.port > 65535) {
        throw const HandshakeException(
          'DTLS peer identity or endpoint mismatch',
        );
      }
      return transport;
    } catch (_) {
      await transport.close();
      rethrow;
    }
  }
}

/// A standalone STUN connection. Use [StunClient] directly to share a socket
/// with another protocol. Each connection owns its underlying transport.
final class StunConnection {
  StunConnection._(
    this.local,
    this.remote,
    this.reliable,
    Stream<StunMessage> incoming,
    void Function(Uint8List) write,
    this._closeTransport,
    StunClientOptions options,
  ) : _onUnhandled = options.onUnhandled {
    _client = StunClient(
      send: (bytes, _, _) => write(bytes),
      reliable: reliable,
      options: options,
    );
    try {
      _subscription = incoming.listen(
        _receive,
        onError: (Object error) => _end(error),
        onDone: () => _end(const SocketException.closed()),
        cancelOnError: true,
      );
    } catch (_) {
      _client.close();
      rethrow;
    }
  }

  /// Set [closeTransport] to false when a caller-owned datagram multiplexer
  /// should outlive the client. The incoming subscription is always cancelled.
  factory StunConnection.fromDatagrams(
    StunDatagramTransport transport, {
    StunClientOptions options = const StunClientOptions(),
    bool closeTransport = true,
  }) {
    final incoming = transport.packets.expand<StunMessage>((bytes) {
      try {
        return [StunMessage.decode(bytes)];
      } on FormatException {
        // One unrelated or malformed datagram cannot reset a UDP session.
        return const [];
      }
    });
    return StunConnection._(
      transport.local,
      transport.remote,
      false,
      incoming,
      transport.send,
      closeTransport ? transport.close : () async {},
      options,
    );
  }

  factory StunConnection.fromSocket(
    Socket socket, {
    StunClientOptions options = const StunClientOptions(),
  }) {
    socket.done.ignore();
    return StunConnection._(
      (address: socket.address, port: socket.port),
      (address: socket.remoteAddress, port: socket.remotePort),
      true,
      socket.transform(const StunStreamDecoder()),
      socket.add,
      () async => socket.destroy(),
      options,
    );
  }

  final StunAddress local;
  final StunAddress remote;
  final bool reliable;
  final Future<void> Function() _closeTransport;
  final StunHandler? _onUnhandled;
  final _unmatched = StreamController<StunMessage>.broadcast();
  late final StunClient _client;
  late final StreamSubscription<StunMessage> _subscription;
  Future<void>? _closing;

  /// Unsolicited indications, requests, and responses with no registered ID.
  /// A matching transaction's rejected replies are never forwarded here.
  /// The recipient is responsible for checking any required authentication.
  Stream<StunMessage> get messages => _unmatched.stream;
  int get pending => _client.pending;
  bool get isClosed => _client.isClosed;
  Duration _rto = const Duration(milliseconds: 300);
  Duration get rto => _rto;
  set rto(Duration interval) {
    _checkTimeout(interval);
    _rto = interval;
  }

  static void _checkTimeout(Duration timeout) {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
  }

  static Future<StunConnection> connect(
    StunUri uri, {
    InternetAddress? bindAddress,
    SecurityContext? securityContext,
    StunDtlsDialer? dtls,
    StunClientOptions options = const StunClientOptions(),
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _checkTimeout(timeout);
    if (uri.transport == 'tcp') {
      return tcp(
        uri.host,
        uri.port,
        bindAddress: bindAddress,
        tls: uri.isSecure,
        securityContext: securityContext,
        options: options,
        timeout: timeout,
      );
    }
    if (!uri.isSecure) {
      return udp(
        uri.host,
        uri.port,
        bindAddress: bindAddress,
        options: options,
        timeout: timeout,
      );
    }
    if (dtls == null) {
      throw UnsupportedError('Secure UDP TURN needs a DTLS dialer');
    }
    final transport = await StunDtlsRequest.connect(
      dial: dtls,
      uri: uri,
      bindAddress: bindAddress,
      timeout: timeout,
    );
    try {
      return StunConnection.fromDatagrams(transport, options: options);
    } catch (_) {
      await transport.close();
      rethrow;
    }
  }

  static Future<StunConnection> udp(
    String host,
    int port, {
    InternetAddress? bindAddress,
    StunClientOptions options = const StunClientOptions(),
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _checkTimeout(timeout);
    RangeError.checkValueInInterval(port, 1, 65535, 'port');
    final timer = Stopwatch()..start();
    final addresses = await InternetAddress.lookup(
      host,
      type: bindAddress?.type ?? InternetAddressType.any,
    ).timeout(timeout);
    if (addresses.isEmpty) {
      throw const SocketException('No STUN destination address');
    }
    final address = addresses.first;
    final local =
        bindAddress ??
        (address.type == InternetAddressType.IPv4
            ? InternetAddress.anyIPv4
            : InternetAddress.anyIPv6);
    final socket = await _acquire(
      RawDatagramSocket.bind(local, 0, reuseAddress: false),
      timeout - timer.elapsed,
      (s) async => s.close(),
    );
    try {
      return StunConnection.fromDatagrams(
        _Udp(socket, (address: address, port: port)),
        options: options,
      );
    } catch (_) {
      socket.close();
      rethrow;
    }
  }

  /// TLS always verifies the original hostname. Custom roots can be supplied
  /// in [securityContext]. There is no fallback to plaintext on TLS failure.
  static Future<StunConnection> tcp(
    String host,
    int port, {
    InternetAddress? bindAddress,
    bool tls = false,
    SecurityContext? securityContext,
    StunClientOptions options = const StunClientOptions(),
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _checkTimeout(timeout);
    RangeError.checkValueInInterval(port, 1, 65535, 'port');
    final timer = Stopwatch()..start();
    final socket = await RawSocket.connect(
      host,
      port,
      sourceAddress: bindAddress,
      timeout: timeout,
    );
    try {
      // Retain the raw handle during TLS. SecureSocket.secure detaches it,
      // which would prevent a timed-out handshake from closing the TCP link.
      final channel = tls
          ? await _acquire(
              RawSecureSocket.secure(
                socket,
                host: host,
                context: securityContext,
              ),
              timeout - timer.elapsed,
              (s) async {
                await s.close();
              },
            )
          : socket;
      final stream = _StreamTransport(channel);
      return StunConnection._(
        (address: channel.address, port: channel.port),
        (address: channel.remoteAddress, port: channel.remotePort),
        true,
        stream.bytes.transform(const StunStreamDecoder()),
        stream.write,
        stream.close,
        options,
      );
    } catch (_) {
      await socket.close();
      rethrow;
    }
  }

  static Future<T> _acquire<T>(
    Future<T> open,
    Duration timeout,
    Future<void> Function(T) release,
  ) {
    // Future.timeout does not cancel resource creation.
    return open.timeout(
      timeout,
      onTimeout: () {
        open.then(release).ignore();
        throw TimeoutException('STUN connection timed out');
      },
    );
  }

  void _receive(StunMessage message) {
    if (isClosed) return;
    final registered = _client.isPending(message.transactionId);
    if (!_client.receive(message, remote.address, remote.port) &&
        !registered &&
        (!message.hasFingerprint || message.checkFingerprint())) {
      _unmatched.add(message);
      _onUnhandled?.call(StunEvent.received(message));
    }
  }

  /// UDP defaults to Pion v4's initial write and seven retries. Reliable
  /// transports never retransmit at the STUN layer.
  Future<StunMessage> transact(
    StunMessage request, {
    String? password,
    List<int>? integrityKey,
    bool requireFingerprint = false,
    bool allowUnauthenticatedError = false,
    int attempts = 8,
    Duration? timeout,
    StunRetryPolicy retryPolicy = StunRetryPolicy.pion,
  }) => _client.transact(
    request,
    remote.address,
    remote.port,
    password: password,
    integrityKey: integrityKey,
    requireFingerprint: requireFingerprint,
    allowUnauthenticatedError: allowUnauthenticatedError,
    attempts: attempts,
    initialRto: rto,
    timeout: timeout,
    retryPolicy: retryPolicy,
  );

  void send(StunMessage message) =>
      _client.send(message, remote.address, remote.port);

  /// Callback equivalent of Pion Start. Without a handler this only writes
  /// the frame. Use [transact] to await a result directly.
  void start(
    StunMessage request, {
    StunHandler? handler,
    String? password,
    List<int>? integrityKey,
    bool requireFingerprint = false,
    bool allowUnauthenticatedError = false,
    Duration? timeout,
    int attempts = 8,
    StunRetryPolicy retryPolicy = StunRetryPolicy.pion,
  }) {
    if (handler == null) {
      send(request);
      return;
    }
    final operation = transact(
      request,
      password: password,
      integrityKey: integrityKey,
      requireFingerprint: requireFingerprint,
      allowUnauthenticatedError: allowUnauthenticatedError,
      timeout: timeout,
      attempts: attempts,
      retryPolicy: retryPolicy,
    );
    unawaited(
      operation.then<void>(
        (reply) => handler(StunEvent.received(reply)),
        onError: (Object error) =>
            handler(StunEvent.failed(request.transactionId, error)),
      ),
    );
  }

  void cancel(Uint8List transactionId) => _client.cancel(transactionId);

  void _end(Object error) {
    (_closing ??= _close(error)).ignore();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close([Object? error]) async {
    try {
      _client.close(error: error);
    } finally {
      unawaited(_unmatched.close());
      // Destroy first so a stream decoder waiting for a frame wakes up.
      try {
        await _closeTransport();
      } finally {
        await _subscription.cancel();
      }
    }
  }
}

/// Raw sockets may accept a prefix of an outgoing frame. Always drain that
/// prefix's remainder before starting the next write, even if TLS is active.
final class _StreamTransport {
  _StreamTransport(this.socket) {
    socket.writeEventsEnabled = false;
  }
  final RawSocket socket;
  final _writes = Queue<Uint8List>();
  int _offset = 0;
  bool _closed = false;

  Stream<Uint8List> get bytes async* {
    await for (final event in socket) {
      if (_closed) return;
      if (event == RawSocketEvent.read) {
        final bytes = socket.read();
        if (bytes != null) yield bytes;
      } else if (event == RawSocketEvent.write) {
        _flush();
      } else {
        return;
      }
    }
  }

  void write(Uint8List bytes) {
    if (_writes.length >= 128) {
      throw const SocketException('STUN send queue full');
    }
    _writes.add(bytes);
    if (_writes.length == 1) _flush();
  }

  void _flush() {
    while (_writes.isNotEmpty) {
      final bytes = _writes.first;
      _offset += socket.write(bytes, _offset);
      if (_offset < bytes.length) {
        socket.writeEventsEnabled = true;
        return;
      }
      _writes.removeFirst();
      _offset = 0;
    }
  }

  Future<void> close() async {
    _closed = true;
    _writes.clear();
    await socket.close();
  }
}

final class _Udp implements StunDatagramTransport {
  _Udp(this.socket, this.remote) {
    socket.writeEventsEnabled = false;
  }
  final RawDatagramSocket socket;
  final _writes = Queue<Uint8List>();

  @override
  final StunAddress remote;
  @override
  StunAddress get local => (address: socket.address, port: socket.port);

  @override
  Stream<Uint8List> get packets async* {
    await for (final event in socket) {
      if (event == RawSocketEvent.read) {
        final packet = socket.receive();
        if (packet != null &&
            packet.address == remote.address &&
            packet.port == remote.port) {
          yield packet.data;
        }
      } else if (event == RawSocketEvent.write) {
        while (_writes.isNotEmpty && _write(_writes.first)) {
          _writes.removeFirst();
        }
      } else {
        return;
      }
    }
  }

  bool _write(Uint8List bytes) {
    if (socket.send(bytes, remote.address, remote.port) != 0) return true;
    socket.writeEventsEnabled = true;
    return false;
  }

  @override
  void send(Uint8List bytes) {
    if (_writes.isEmpty && _write(bytes)) return;
    if (_writes.length >= 128) {
      throw const SocketException('STUN send queue full');
    }
    _writes.add(bytes);
  }

  @override
  Future<void> close() async {
    _writes.clear();
    socket.close();
  }
}
