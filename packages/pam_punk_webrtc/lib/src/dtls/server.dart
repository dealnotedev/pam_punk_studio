import 'dart:typed_data';

import 'credentials.dart';
import 'engine.dart';
import 'identity.dart';

/// WebRTC uses a nominated ICE pair and authenticates both leaf certificates
/// against SDP fingerprints. The data-only peer negotiates use_srtp when
/// offered by Pion, but never creates an RTP transport.
final class DtlsServer {
  DtlsServer({
    required DtlsIdentity identity,
    required Uint8List fingerprint,
    required void Function(Uint8List) transmit,
    required void Function() onConnected,
    required void Function(Uint8List) onData,
    void Function(Object)? onError,
  }) : _connection = DtlsConnection(
         isClient: false,
         config: DtlsConfig(
           credentials: DtlsCredentials.selfSigned(identity),
           verifyPeer: _sdpVerifier(fingerprint),
           clientAuth: DtlsClientAuth.require,
           verifyCookie: false,
           srtpProfiles: const [7, 8, 1, 2],
         ),
         transmit: transmit,
         onConnected: onConnected,
         onData: onData,
         onError: onError,
       );

  static DtlsVerifier _sdpVerifier(Uint8List fingerprint) {
    final pinned = DtlsConfig.pinnedSha256(fingerprint);
    return (host, chain) {
      if (!pinned(host, chain)) {
        throw const FormatException('DTLS certificate fingerprint mismatch');
      }
      return true;
    };
  }

  final DtlsConnection _connection;
  void receive(Uint8List datagram) {
    _connection.receive(datagram);
  }

  void send(Uint8List packet) => _connection.send(packet);
  void close() => _connection.close();
}
