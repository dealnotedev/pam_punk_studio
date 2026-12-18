// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'association.dart';

enum SctpState {
  idle,
  listening,
  cookieWait,
  cookieEchoed,
  established,
  shutdownPending,
  shutdownReceived,
  shutdownSent,
  shutdownAckSent,
  closed,
}

enum SctpAckMode { normal, immediate, delayed }

enum SctpPartialReliability { none, forwardTsn, iForwardTsn }

/// One SCTP association on an externally supplied datagram transport.
/// Only advertise zero checksums on transports that already authenticate
/// every packet, such as DTLS. INIT and COOKIE ECHO always carry CRC-32C.
final class SctpConfig {
  SctpConfig({
    this.localPort = 5000,
    this.remotePort = 5000,
    this.inboundStreams = 65535,
    this.outboundStreams = 65535,
    this.mtu = 1191,
    int? dataMtu,
    this.maxMessageSize = 65536,
    this.maxReceiveBufferSize = 1024 * 1024,
    this.maxReassemblyQueueEntries = 0,
    this.enableInterleaving = true,
    this.enablePartialReliability = true,
    this.enableStreamReset = true,
    this.enableZeroChecksum = false,
    this.ackMode = SctpAckMode.normal,
    this.ackDelay = const Duration(milliseconds: 200),
    this.handshakeTimeout = const Duration(seconds: 30),
    this.cookieLifetime = const Duration(minutes: 1),
    this.maxControlRetransmissions = 8,
    this.sender = const SctpSenderOptions(),
    this.acceptBacklog = 16,
  }) : dataMtu = dataMtu ?? mtu {
    for (final n in [localPort, remotePort, inboundStreams, outboundStreams]) {
      RangeError.checkValueInInterval(n, 1, 65535);
    }
    RangeError.checkValueInInterval(mtu, 128, 65532, 'mtu');
    RangeError.checkValueInInterval(this.dataMtu, 128, mtu, 'dataMtu');
    RangeError.checkValueInInterval(
      maxMessageSize,
      1,
      0xffffffff,
      'maxMessageSize',
    );
    RangeError.checkValueInInterval(
      maxReceiveBufferSize,
      1500,
      0xffffffff,
      'maxReceiveBufferSize',
    );
    if (maxReassemblyQueueEntries < 0 ||
        maxControlRetransmissions < 0 ||
        ackDelay <= Duration.zero ||
        ackDelay > const Duration(milliseconds: 500) ||
        handshakeTimeout <= Duration.zero ||
        cookieLifetime <= Duration.zero ||
        acceptBacklog < 1) {
      throw ArgumentError('Invalid SCTP association options');
    }
    sender.validate();
  }

  factory SctpConfig._channel(int streamId) => SctpConfig(
    inboundStreams: streamId + 1,
    outboundStreams: streamId + 1,
    mtu: sctpMtu,
    maxMessageSize: sctpMessageLimit,
    maxReceiveBufferSize: ReceiveWindow.capacity,
    enableInterleaving: false,
    ackMode: SctpAckMode.immediate,
    sender: const SctpSenderOptions.legacy(),
  );

  final int localPort, remotePort, inboundStreams, outboundStreams, mtu;

  /// Limit for outbound DATA and I-DATA bundles. Control responses and
  /// inbound reassembly are independent of this optional reduction.
  final int dataMtu;
  final int maxMessageSize, maxReceiveBufferSize, maxReassemblyQueueEntries;
  final int maxControlRetransmissions, acceptBacklog;
  final bool enableInterleaving,
      enablePartialReliability,
      enableStreamReset,
      enableZeroChecksum;
  final SctpAckMode ackMode;
  final Duration ackDelay, handshakeTimeout, cookieLifetime;
  final SctpSenderOptions sender;
}

final class SctpMetadata {
  const SctpMetadata._(
    this.inboundStreams,
    this.outboundStreams,
    this.interleaving,
    this.partialReliability,
    this.streamReset,
    this.zeroChecksumSending,
    this.zeroChecksumReceiving,
  );
  final int inboundStreams, outboundStreams;
  final bool interleaving,
      streamReset,
      zeroChecksumSending,
      zeroChecksumReceiving;
  final SctpPartialReliability partialReliability;
}

final class SctpStats {
  SctpStats._(SctpAssociation a)
    : bytesSent = a._bytesSent,
      bytesReceived = a._bytesReceived,
      packetsSent = a._packetsSent,
      packetsReceived = a._packetsReceived,
      dataChunksReceived = a._dataChunksReceived,
      sacksReceived = a._sacksReceived,
      sacksSent = a._sacksSent,
      ackTimeouts = a._ackTimeouts,
      controlRetransmissions = a._controlRetries,
      restarts = a._restarts,
      invalidPackets = a._invalidPackets,
      duplicateTsns = a._receiver?.duplicateTsns ?? 0,
      droppedChunks = a._receiver?.droppedChunks ?? 0,
      bufferedBytes = a._receiver?.bufferedBytes ?? 0,
      receiverWindow = a._receiver?.receiverWindow ?? 0,
      sender = a._sender?.stats;
  final int bytesSent,
      bytesReceived,
      packetsSent,
      packetsReceived,
      dataChunksReceived;
  final int sacksReceived, sacksSent, ackTimeouts, controlRetransmissions;
  final int restarts,
      invalidPackets,
      duplicateTsns,
      droppedChunks,
      bufferedBytes,
      receiverWindow;
  final SctpSenderStats? sender;
}

final class SctpError implements Exception {
  SctpError(this.code, List<int> data)
    : data = Uint8List.fromList(data).asUnmodifiableView();
  final int code;
  final Uint8List data;
  @override
  String toString() =>
      'SCTP error $code${code == 12 || code == 13 ? " (${utf8.decode(data, allowMalformed: true)})" : ""}';
}
