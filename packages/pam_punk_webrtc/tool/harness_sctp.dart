import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

/// Capture the negotiated wire profile before tearing down DTLS.
Map<String, Object> describeSctp(WebRtcPeer peer) {
  final metadata = peer.sctpMetadata!;
  final stats = peer.sctpStats!;
  return {
    'data': metadata.interleaving ? 'I-DATA' : 'DATA',
    'partialReliability': metadata.partialReliability.name,
    'streamReset': metadata.streamReset,
    'sendZeroChecksum': metadata.zeroChecksumSending,
    'receiveZeroChecksum': metadata.zeroChecksumReceiving,
    'packetsSent': stats.packetsSent,
    'packetsReceived': stats.packetsReceived,
    'retransmissions': stats.sender!.retransmissions,
    'sacksReceived': stats.sacksReceived,
  };
}
