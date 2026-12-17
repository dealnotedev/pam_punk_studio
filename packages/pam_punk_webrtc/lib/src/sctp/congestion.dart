// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'send_window.dart';

/// RFC 9260 sections 6.3.1 and 7.2. Retransmission backoff persists until a
/// fresh RTT sample. The sending window grows only for backlogged writers.
final class _Congestion {
  _Congestion(this.options, this.mtu, this.threshold) {
    _setWindow(options._legacy ? 4 * mtu : min(4 * mtu, max(2 * mtu, 4380)));
    _setRto(options.initialRto.inMicroseconds);
  }

  final SctpSenderOptions options;
  final int mtu;
  int threshold;
  late int cwnd;
  int _partial = 0;
  int? _exit;
  bool get recovering => _exit != null;
  double _smoothed = 0, _variation = 0;
  int get srtt => _smoothed.round();
  late int rto;

  void _setRto(int micros) {
    rto = micros.clamp(
      options.minRto.inMicroseconds,
      options.maxRto.inMicroseconds,
    );
  }

  void _setWindow(int bytes) {
    cwnd = max(options.minCwnd, bytes);
  }

  void sample(int micros) {
    final rtt = max(1, micros);
    if (_smoothed == 0) {
      _smoothed = rtt.toDouble();
      _variation = rtt / 2;
    } else {
      _variation = 0.75 * _variation + 0.25 * (_smoothed - rtt).abs();
      _smoothed = 0.875 * _smoothed + 0.125 * rtt;
    }
    if (_variation == 0) _variation = 1000;
    _setRto((_smoothed + 4 * _variation).round());
  }

  void _reduce() {
    threshold = max(cwnd ~/ 2, 4 * mtu);
    _partial = 0;
  }

  void fastLoss(int highest) {
    if (recovering) return;
    _reduce();
    _exit = highest;
    _setWindow(threshold);
  }

  void timeout() {
    _reduce();
    _exit = null;
    _setWindow(mtu);
    _setRto(rto * 2);
  }

  void advance(int cumulative, int bytes, {required bool backlogged}) {
    if (_exit != null && (cumulative - _exit!).toSigned(32) >= 0) _exit = null;
    if (cwnd <= threshold) {
      if (!recovering && backlogged) _setWindow(cwnd + min(bytes, cwnd));
    } else {
      _partial += bytes;
      if (_partial >= cwnd && backlogged) {
        _partial -= cwnd;
        _setWindow(cwnd + max(mtu, options.cwndCAStep));
      }
    }
  }
}

/// Recent acknowledgement (RACK) tracks the most recent *transmission* that
/// the peer delivered. A later TSN can have an earlier send time after loss.
final class _Rack {
  _Rack(this.options);
  final SctpSenderOptions options;
  final _minRtt = Queue<({int time, int sample})>();
  int _deliveryTime = -1, _rtt = 0, _window = 0;
  int? _highest;
  bool _reordered = false;
  int _inflation = 0;

  void sample(int now, int micros) {
    while (_minRtt.isNotEmpty && _minRtt.last.sample >= micros) {
      _minRtt.removeLast();
    }
    _minRtt.add((time: now, sample: micros));
    _expire(now);
  }

  void _expire(int now) {
    final cutoff = now - options.rackMinRttWindow.inMicroseconds;
    while (_minRtt.isNotEmpty && _minRtt.first.time < cutoff) {
      _minRtt.removeFirst();
    }
  }

  void delivered(
    int now,
    _Fragment? latest,
    int srtt, {
    required bool duplicates,
    required bool recovering,
    required bool hasFlight,
  }) {
    if (latest != null) {
      if (_highest == null || (latest.tsn - _highest!).toSigned(32) > 0) {
        _highest = latest.tsn;
      } else {
        _reordered = true;
      }
      if (latest.sentAt > _deliveryTime) {
        _deliveryTime = latest.sentAt;
        _rtt = max(1, now - _deliveryTime);
      }
    }
    _expire(now);
    final minSample = _minRtt.isEmpty ? _rtt : _minRtt.first.sample;
    final base = minSample == 0
        ? 0
        : max(minSample ~/ 4, options.rackReorderingFloor.inMicroseconds);
    if (!_reordered && (recovering || hasFlight)) {
      _window = 0;
    } else if (_window == 0) {
      _window = base;
    }
    if (duplicates && base > 0) {
      _window += base;
      _inflation = 16;
    }
    if (!recovering && _inflation > 0 && --_inflation == 0) {
      _window = minSample ~/ 4;
    }
    if (srtt > 0) _window = min(srtt, _window);
  }

  /// The RACK timer rechecks fragments that are within the reorder margin
  /// now but may become due before another SACK arrives.
  int? due(_Fragment f) {
    if (f.acked ||
        f.message.abandoned ||
        f.sends != 1 ||
        f.retry != null ||
        f.sentAt >= _deliveryTime) {
      return null;
    }
    return f.sentAt + _rtt + _window;
  }

  int probeInterval(int srtt, int outstanding) => srtt == 0
      ? 1000000
      : 2 * srtt +
            (outstanding == 1 ? options.rackDelayedAck.inMicroseconds : 2000);
}

/// Pion tail loss recovery limits transmission bursts in quarter-MTU units.
final class _TailRecovery {
  int? _end;
  bool get active => _end != null;
  int _early = 16, _later = 8, _clean = 0, _firstUntil = 0;
  bool _additional = false;

  void probe(int now, int srtt, int lastTsn) {
    if (active) {
      loss(now);
    } else {
      _end = lastTsn;
      _additional = false;
      _firstUntil = now + (srtt > 0 ? srtt : 1000000);
    }
  }

  void loss(int now) {
    if (!active) return;
    _additional = true;
    _clean = 0;
    if (now < _firstUntil) {
      _early = max(8, _early - 4);
    } else {
      _later = max(5, _later - 1);
    }
  }

  void acknowledge(int cumulative) {
    if (_end == null) return;
    _firstUntil = 0;
    if ((cumulative - _end!).toSigned(32) < 0) return;
    if (!_additional && ++_clean >= 16) {
      _early = 16;
      _later = 8;
      _clean = 0;
    }
    _end = null;
  }

  int budget(int now, int mtu) =>
      !active ? 0x7fffffff : (now < _firstUntil ? _early : _later) * mtu ~/ 4;
}
