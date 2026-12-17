import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../dtls/engine.dart';
import '../dtls/socket.dart';
import 'connection.dart';
import 'message.dart';

/// A DTLS 1.2 dialer for a certificate-authenticated server. The exact certificate
/// digest and host must be provisioned over a trusted, independent channel.
/// Re-provision the pin when the server rotates its certificate.
final class PinnedStunDtls {
  PinnedStunDtls({required String host, required String sha256Hex})
    : host = host.toLowerCase(),
      _digest = _parse(sha256Hex),
      _verify = null;

  /// Delegate certificate path and host authentication to the application.
  /// The callback must authenticate the leaf for [host] against trusted
  /// material. The server-supplied chain alone establishes no trust.
  PinnedStunDtls.withVerifier({
    required String host,
    required bool Function(String host, List<Uint8List> chain) this._verify,
  }) : host = host.toLowerCase(),
       _digest = null;

  final String host;
  final Uint8List? _digest;
  final bool Function(String, List<Uint8List>)? _verify;

  static Uint8List _parse(String hex) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw ArgumentError('Expected a SHA-256 certificate pin');
    }
    return Uint8List.fromList([
      for (var i = 0; i < 64; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  Future<StunDtlsTransport> connect(StunDtlsRequest request) async {
    if (request.uri.host != host ||
        request.uri.scheme != 'turns' ||
        request.uri.transport != 'udp') {
      throw const HandshakeException(
        'DTLS server does not match the configured host',
      );
    }
    final peer =
        request.serverAddress ??
        (await InternetAddress.lookup(
          host,
          type: request.bindAddress?.type ?? InternetAddressType.any,
        ).timeout(request.timeout)).first;
    final socket = await DtlsSocket.connect(
      peer,
      request.uri.port,
      bindAddress: request.bindAddress,
      cancelled: request.cancelled,
      config: DtlsConfig(
        serverName: host,
        verifyPeer: _verify ?? DtlsConfig.pinnedSha256(_digest!),
        handshakeTimeout: request.timeout,
        flightInterval: const Duration(milliseconds: 500),
      ),
    );
    return _Session(socket, host);
  }
}

final class _Session implements StunDtlsTransport {
  _Session(this._socket, this.verifiedServerName);
  final DtlsSocket _socket;
  @override
  final String verifiedServerName;
  @override
  StunAddress get remote => _socket.remote;
  @override
  StunAddress get local => _socket.local;
  @override
  Stream<Uint8List> get packets => _socket.packets;
  @override
  void send(Uint8List bytes) => _socket.send(bytes);
  @override
  Future<void> close() => _socket.close();
}
