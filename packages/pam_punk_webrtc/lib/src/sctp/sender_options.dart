// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'send_window.dart';

/// Interleaved associations choose a stream at each fragment boundary.
/// Weighted fair queueing charges the payload size divided by the priority.
enum SctpScheduler { roundRobin, weightedFair }

/// Immutable metadata for the next I-DATA fragment of one active stream.
/// The first fragment has sequence zero and carries the message PPID.
typedef SctpScheduleHead = ({
  int streamId,
  int priority,
  int messageId,
  int fragmentSequence,
  int userDataLength,
  bool beginning,
  bool ending,
  bool unordered,
});

/// Byte limits and timing policy for one SCTP sender.
final class SctpSenderOptions {
  const SctpSenderOptions({
    this.initialRto = const Duration(seconds: 1),
    this.minRto = const Duration(seconds: 1),
    this.maxRto = const Duration(seconds: 60),
    this.minCwnd = 0,
    this.cwndCAStep = 0,
    this.fastRetransmitWindow = 0,
    this.maxRetransmissions = 0,
    this.maxBufferedBytes = 1024 * 1024,
    this.maxBufferedChunks = 65535,
    this.transportChunkLimit,
    this.rack = true,
    this.rackMinRttWindow = const Duration(seconds: 30),
    this.rackReorderingFloor = Duration.zero,
    this.rackDelayedAck = const Duration(milliseconds: 200),
    this.scheduler = SctpScheduler.weightedFair,
    this.selectStream,
    this.blockWrite = false,
  }) : _legacy = false;

  /// Preserve the packet and queue limits of the original negotiated channel.
  const SctpSenderOptions.legacy()
    : _legacy = true,
      initialRto = const Duration(milliseconds: 250),
      minRto = const Duration(milliseconds: 250),
      maxRto = const Duration(seconds: 2),
      minCwnd = 0,
      cwndCAStep = 0,
      fastRetransmitWindow = 0,
      maxRetransmissions = 7,
      maxBufferedBytes = 128 * sctpMtu,
      maxBufferedChunks = 128,
      transportChunkLimit = null,
      rack = false,
      rackMinRttWindow = const Duration(seconds: 30),
      rackReorderingFloor = Duration.zero,
      rackDelayedAck = const Duration(milliseconds: 200),
      scheduler = SctpScheduler.roundRobin,
      selectStream = null,
      blockWrite = false;

  final bool _legacy;
  final Duration initialRto, minRto, maxRto;
  final int minCwnd, cwndCAStep, fastRetransmitWindow;

  /// Consecutive T3 expirations tolerated without acknowledgement progress.
  /// Zero disables this limit, as in Pion.
  final int maxRetransmissions;

  /// High watermark for retained payload bytes. The write crossing this
  /// watermark waits for capacity and the caller must await each write.
  final int maxBufferedBytes;

  /// Cap the number of DATA chunks in flight independently of the byte
  /// window. A message crossing this watermark waits for queue space.
  final int maxBufferedChunks;

  /// A transport can lower the limit when switching to a smaller writer.
  /// Existing in-flight chunks drain normally before more are admitted.
  final int Function()? transportChunkLimit;
  final bool rack;
  final Duration rackMinRttWindow, rackReorderingFloor, rackDelayedAck;
  final SctpScheduler scheduler;

  /// Overrides [scheduler] for I-DATA. Return one ID in the nonempty snapshot
  /// without reentering the association. A decision is retained while blocked
  /// on credit. Invalid decisions or exceptions fail the association.
  final int Function(List<SctpScheduleHead> heads)? selectStream;

  /// Wait until pending fragments have entered the flight queue.
  final bool blockWrite;

  void validate() {
    if (initialRto <= Duration.zero ||
        minRto <= Duration.zero ||
        minRto > maxRto ||
        rackMinRttWindow <= Duration.zero ||
        rackReorderingFloor.isNegative ||
        rackDelayedAck <= Duration.zero ||
        maxBufferedBytes < 1 ||
        maxBufferedChunks < 1 ||
        maxBufferedChunks > 65535 ||
        minCwnd < 0 ||
        cwndCAStep < 0 ||
        fastRetransmitWindow < 0 ||
        maxRetransmissions < 0) {
      throw ArgumentError('Invalid SCTP sender options');
    }
  }
}

/// A point-in-time snapshot. Window and occupancy counters use payload bytes.
final class SctpSenderStats {
  SctpSenderStats._(SendWindow tx)
    : cwnd = tx.cwnd,
      rwnd = tx.rwnd,
      ssthresh = tx._cc.threshold,
      outstandingBytes = tx._outstanding,
      bufferedAmount = tx.bufferedAmount,
      cumulativeAckedBytes = tx._cumulativeAckedBytes,
      gapAckedBytes = tx._gapAckedBytes,
      retransmissions = tx._retransmissions,
      fastRetransmissions = tx._fast,
      rackRetransmissions = tx._rackRetries,
      t3Timeouts = tx._timeouts,
      tailLossProbes = tx._probes,
      abandonedMessages = tx._abandoned,
      inFastRecovery = tx._cc.recovering,
      inTailRecovery = tx._tail.active,
      rackReorderingWindow = Duration(microseconds: tx._rack._window),
      srtt = tx.srtt,
      rto = tx.rto;

  final int cwnd, rwnd, ssthresh, outstandingBytes, bufferedAmount;

  /// Payload bytes covered by the cumulative TSN, excluding skipped fragments.
  /// Includes all streams and counts each fragment only once.
  final int cumulativeAckedBytes;

  /// Payload bytes currently acknowledged beyond the cumulative TSN.
  /// May decrease on a cumulative ACK, reneging or abandonment.
  final int gapAckedBytes;

  final int retransmissions,
      fastRetransmissions,
      rackRetransmissions,
      t3Timeouts;
  final int tailLossProbes, abandonedMessages;
  final Duration srtt, rto, rackReorderingWindow;
  final bool inFastRecovery, inTailRecovery;
}
