import 'dart:typed_data';

import 'data_channel/message.dart';

/// The answerer of a single, non-trickle, data-only WebRTC negotiation.
///
/// The caller supplies signaling. The transport owns its ICE sockets.
/// A new negotiation requires a fresh peer.
abstract interface class DataPeer {
  /// Returns a complete SDP answer, before waiting for ICE connectivity.
  Future<String> answer(String offer, {int? negotiatedChannelId});

  /// Resolves after ICE, DTLS authentication and SCTP establishment.
  Future<DataChannel> get connected;

  /// Settles pending operations and releases local resources. Safe to repeat.
  Future<void> close();
}

/// Message-oriented interface shared by negotiated and in-band channels.
abstract interface class DataChannel {
  /// A single-subscription stream that preserves message boundaries.
  Stream<DataChannelMessage> get messages;

  /// Effective outbound limit in bytes, including the local memory limit.
  int get maxMessageSize;

  /// Waits for local queue capacity. Completion is not a delivery receipt.
  Future<void> sendText(String text);

  /// Waits for local queue capacity. Keep [bytes] unchanged until completion.
  Future<void> sendBytes(Uint8List bytes);
}
