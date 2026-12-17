// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'send_window.dart';

extension _LossRecovery on SendWindow {
  void _armTimers(bool sent) {
    if (_sent.isEmpty) {
      _probeTimer?.cancel();
      _probeTimer = null;
      _rackTimer?.cancel();
      _rackTimer = null;
      if (_pending.isEmpty) {
        _t3?.cancel();
        _t3 = null;
        _expiryTimer?.cancel();
        _expiryTimer = null;
        _expiry = null;
        _probed = false;
        return;
      }
    }
    _t3 ??= _timer(rto, _onT3);
    if (!options.rack || _sent.isEmpty || _probed) return;
    if (sent) {
      _probeTimer?.cancel();
      _probeTimer = null;
    }
    final pto = _rack.probeInterval(_cc.srtt, _sent.length);
    if (pto < _cc.rto) {
      _probeTimer ??= _timer(Duration(microseconds: pto), _onProbe);
    }
  }

  void _onT3() {
    _t3 = null;
    if (_error != null || isDrained) return;
    _timeouts++;
    _strikes++;
    if (options.maxRetransmissions != 0 &&
        _strikes > options.maxRetransmissions) {
      _failWith(TimeoutException('SCTP DATA acknowledgement timed out'));
      return;
    }
    _cc.timeout();
    _legacyPackets = 1;
    _probed = false;
    _probeTimer?.cancel();
    _probeTimer = null;
    final now = _now;
    _tail.loss(now);
    for (var i = 0; i < _sent.length; i++) {
      final f = _sent[i];
      if (!f.acked && !f.message.abandoned) {
        _request(f, _Retry.timer, now);
      }
    }
    if (forwardTsn && _sent.isNotEmpty && _sent.first.message.abandoned) {
      _sendForward = true;
    }
    _pump();
    _notifyProgress();
  }

  void _detectFastLoss(int now, int highest, int highestGap, bool advanced) {
    if (_cc.recovering && !advanced) return;
    final limit = _cc.recovering ? highestGap : highest;
    for (var i = 0; i < _sent.length; i++) {
      final f = _sent[i];
      if ((f.tsn - limit).toSigned(32) >= 0) break;
      if (f.acked || f.message.abandoned || f.missing >= 3 || f.sends > 1) {
        continue;
      }
      if (++f.missing == 3) {
        if (!_cc.recovering) {
          _cc.fastLoss(highest);
          _legacyPackets = max(4, _legacyPackets ~/ 2);
        }
        _tail.loss(now);
        _request(f, _Retry.fast, now);
      }
    }
  }

  void _checkRack(int now) {
    _rackTimer?.cancel();
    _rackTimer = null;
    int? earliest;
    var lost = false;
    for (var i = 0; i < _sent.length; i++) {
      final f = _sent[i];
      final due = _rack.due(f);
      if (due == null) continue;
      if (due <= now) {
        _request(f, _Retry.rack, now);
        lost = true;
      } else if (earliest == null || due < earliest) {
        earliest = due;
      }
    }
    if (lost) _tail.loss(now);
    if (earliest != null) {
      _rackTimer = _timer(
        Duration(microseconds: max(1000, earliest - now)),
        () {
          if (_error != null || _sent.isEmpty) return;
          _checkRack(_now);
          _pump();
          _notifyProgress();
        },
      );
    }
  }

  void _onProbe() {
    _probeTimer = null;
    if (_error != null || _sent.isEmpty || _probed) return;
    final now = _now;
    // Pion gives queued data precedence over a tail retransmission.
    // T3 stays armed if the receiver does not reopen its window.
    if (_pending.isEmpty) {
      final last = _sent.reversed
          .where((f) => !f.acked && !f.message.abandoned)
          .firstOrNull;
      if (last == null) return;
      _request(last, _Retry.probe, now);
    }
    _tail.probe(now, _cc.srtt, lastTsn);
    _probed = true;
    _probes++;
    _pump();
    _notifyProgress();
  }

  void _request(_Fragment f, _Retry cause, int now) {
    final m = f.message;
    if (m.abandoned || f.acked) return;
    if (m.maxRetransmits != null && f.sends > m.maxRetransmits! ||
        m.expires != null && now >= m.expires!) {
      _abandon(m);
      return;
    }
    f.retry = cause;
    _haveRetries = true;
  }

  void _scheduleExpiry(int deadline) {
    if (_expiry != null && _expiry! <= deadline) return;
    _expiry = deadline;
    _expiryTimer?.cancel();
    _expiryTimer = _timer(
      Duration(microseconds: max(1000, deadline - _now)),
      () {
        _expiryTimer = null;
        _expiry = null;
        if (_error != null) return;
        final now = _now;
        int? next;
        for (final message in _timed.toList()) {
          final deadline = message.expires!;
          if (deadline <= now) {
            _abandon(message);
          } else if (next == null || deadline < next) {
            next = deadline;
          }
        }
        if (next != null) _scheduleExpiry(next);
        _pump();
        _notifyProgress();
      },
    );
  }

  void _abandon(_Message m) {
    if (m.abandoned) return;
    m.abandoned = true;
    _abandoned++;
    _timed.remove(m);
    for (final f in m.inFlight) {
      f.retry = null;
      if (!f.acked) {
        _outstanding -= f.size;
        _retain(m.stream, -f.size);
      }
    }
    var unsentTail = false;
    _pending.discard(m, (f) {
      unsentTail = true;
      _forget(f);
      _retain(m.stream, -f.size);
    });
    if (unsentTail) {
      // Reserve a TSN for the skipped tail. The peer may already have the
      // prefix, even if its SACK was lost. Forwarding only through the last
      // transmitted TSN would leave that incomplete message in reassembly.
      final skipped = Chunk(interleaving ? Chunk.iData : Chunk.data, 4);
      skipped.fields.setUint32(0, _nextTsn);
      _nextTsn = (_nextTsn + 1).toUnsigned(32);
      _sent.add(_Fragment(m, skipped, 0));
      _counts[m.stream] = (_counts[m.stream] ?? 0) + 1;
    }
    _sendForward = true;
  }

  /// Only a contiguous abandoned prefix is skippable. Limit the number of
  /// stream entries to one MTU and advertise more after the next cumulative
  /// ACK. Ordered and unordered I-DATA use independent MID number spaces.
  Chunk? _forwardChunk() {
    if (!forwardTsn || _sent.isEmpty || !_sent.first.message.abandoned) {
      return null;
    }
    final size = interleaving ? 8 : 4;
    final capacity = (mtu - 20) ~/ size;
    final entries = <int, int>{};
    var through = _cumulative;
    for (final f in _sent) {
      final m = f.message;
      if (!m.abandoned) break;
      if (interleaving || !m.unordered) {
        final key = m.unordered ? m.stream | 0x10000 : m.stream;
        if (!entries.containsKey(key) && entries.length >= capacity) break;
        entries[key] = m.sequence;
      }
      through = f.tsn;
    }
    final control = Chunk(
      interleaving ? Chunk.iForwardTsn : Chunk.forwardTsn,
      4 + entries.length * size,
    );
    final fields = control.fields..setUint32(0, through);
    var offset = 4;
    for (final entry in entries.entries) {
      fields.setUint16(offset, entry.key & 0xffff);
      if (interleaving) {
        fields
          ..setUint16(offset + 2, entry.key >>> 16)
          ..setUint32(offset + 4, entry.value);
      } else {
        fields.setUint16(offset + 2, entry.value);
      }
      offset += size;
    }
    return control;
  }
}
