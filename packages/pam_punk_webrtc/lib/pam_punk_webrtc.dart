/// Data-only WebRTC for the Dart VM.
///
/// The message codec is usable independently of the peer transport.
library;

export 'src/data_channel/message.dart';
export 'ice.dart';
export 'sctp.dart'
    show SctpMetadata, SctpPartialReliability, SctpSenderStats, SctpStats;
export 'src/web_rtc_peer.dart' show LoopbackDataPeer, WebRtcPeer;
export 'src/peer.dart';
