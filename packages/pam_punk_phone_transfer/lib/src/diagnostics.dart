import 'dart:async';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

/// An opt-in trace of one transfer. Only protocol labels and aggregate counters
/// leave the peer. Never forward messages, candidates, SDP or exception text.
final class SctpTrace {
  SctpTrace(this._peer, this._emit) {
    sample('gathering');
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => sample('tick'));
  }

  final WebRtcPeer _peer;
  RtcDataChannel? _channel;
  final void Function(Map<String, Object>) _emit;
  final _clock = Stopwatch()..start();
  late final Timer _timer;
  int _confirmed = 0;
  int? _lastPairId;
  int _switches = 0;

  void begin(RtcDataChannel channel) {
    _channel = channel;
    sample('begin');
  }

  void ready() => sample('ready');

  void progress(int bytes) {
    _confirmed = bytes;
    sample('progress');
  }

  void sample(String event) {
    final stats = _peer.sctpStats;
    final tx = stats?.sender;
    final path = _peer.selectedPair;
    if (path != null) {
      if (_lastPairId != null && _lastPairId != path.id) _switches++;
      _lastPairId = path.id;
    }
    final checks = _peer.iceChecklist;
    var checksIn = 0, checksOut = 0, repliesIn = 0, datagramsIn = 0, valid = 0;
    var translated = 0, rejected = 0;
    int? checkError;
    for (final pair in checks) {
      if (pair.translatedMapping) translated++;
      rejected += pair.rejectedMappings;
      checkError ??= pair.lastCheckError;
      if (pair.id == path?.id) continue;
      checksIn += pair.requestsReceived;
      checksOut += pair.requestsSent;
      repliesIn += pair.responsesReceived;
      datagramsIn += pair.packetsReceived;
      if (pair.state == IcePairState.succeeded) valid++;
    }
    final channel = _channel;
    final snapshot = <String, Object>{
      'event': event,
      'ms': _clock.elapsedMilliseconds,
      'phoneBytes': _confirmed,
      'ice': _peer.iceConnectionState.name,
      'unvalidatedDatagrams': _peer.unvalidatedDatagrams,
      'translatedPairs': translated,
      'rejectedMappings': rejected,
      'checkError': ?checkError,
      if (path == null) ...{
        'pairs': checks.length,
        'checksOut': checksOut,
        'checksIn': checksIn,
        'repliesIn': repliesIn,
        'validPairs': valid,
      } else ...{
        'local': path.local.type.name,
        'remote': path.remote.type.name,
        'translated': path.translatedMapping,
        'switches': _switches,
        'altChecksIn': checksIn,
        'altChecksOut': checksOut,
        'altRepliesIn': repliesIn,
        'altDatagramsIn': datagramsIn,
        'altValid': valid,
        'datagramsOut': path.packetsSent,
        'datagramsIn': path.packetsReceived,
        'iceChecksIn': path.requestsReceived,
        'iceRepliesIn': path.responsesReceived,
      },
      if (channel != null) ...{
        'channel': channel.state.name,
        'messagesOut': channel.messagesSent,
        'messagesIn': channel.messagesReceived,
      },
      'mtu': _peer.sctpSendMtu,
      if (stats != null) ...{
        'packetsOut': stats.packetsSent,
        'packetsIn': stats.packetsReceived,
        'bytesOut': stats.bytesSent,
        'bytesIn': stats.bytesReceived,
        'invalid': stats.invalidPackets,
        'sacks': stats.sacksReceived,
        'controlRetries': stats.controlRetransmissions,
      },
      if (tx != null) ...{
        'acked': tx.cumulativeAckedBytes,
        'gapAcked': tx.gapAckedBytes,
        'outstanding': tx.outstandingBytes,
        'buffered': tx.bufferedAmount,
        'cwnd': tx.cwnd,
        'rwnd': tx.rwnd,
        'srttMs': tx.srtt.inMilliseconds,
        'rtoMs': tx.rto.inMilliseconds,
        'retransmits': tx.retransmissions,
        'fast': tx.fastRetransmissions,
        'rack': tx.rackRetransmissions,
        't3': tx.t3Timeouts,
      },
    };
    try {
      _emit(snapshot);
    } catch (_) {
      // Losing the diagnostic sink must not interrupt delivery.
    }
  }

  void close() => _timer.cancel();
}
