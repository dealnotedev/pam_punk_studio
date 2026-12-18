// Portions ported from pion/ice v4.4.10 agent.go and renomination.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'agent.dart';

/// Quality of a successful path, using Pion v4.4.10's scoring thresholds.
final class IceRouteQuality {
  const IceRouteQuality({
    required this.local,
    required this.remote,
    this.rtt,
    this.recentResponse = false,
  });

  final IceCandidateType local, remote;
  final Duration? rtt;
  final bool recentResponse;

  static int _typeScore(IceCandidateType type) => switch (type) {
    IceCandidateType.host => 100,
    IceCandidateType.srflx => 50,
    IceCandidateType.prflx => 30,
    IceCandidateType.relay => 10,
  };

  double get score {
    final elapsed = rtt ?? Duration.zero;
    final penalty = elapsed <= Duration.zero
        ? 30
        : log(max(1, elapsed.inMilliseconds)) / ln10 * 10;
    return (_typeScore(local) + _typeScore(remote)) / 2 -
        penalty +
        (recentResponse ? 20 : 0);
  }

  /// Compare two distinct, validated paths.
  bool shouldRenominate(IceRouteQuality alternative) {
    final relay =
        local == IceCandidateType.relay || remote == IceCandidateType.relay;
    final direct =
        alternative.local == IceCandidateType.host &&
        alternative.remote == IceCandidateType.host;
    final current = rtt ?? Duration.zero;
    final next = alternative.rtt ?? Duration.zero;
    return (relay && direct) ||
        (next > Duration.zero &&
            current - next > const Duration(milliseconds: 10)) ||
        alternative.score > score * 1.15;
  }
}

extension _Renomination on _IceGeneration {
  int? _serial(StunMessage message) {
    final value = message.get(configuration.nominationAttribute);
    if (value == null || value.length != 4) return null;
    return ByteData.sublistView(value).getUint32(0) & 0xffffff;
  }

  bool _fresh(_Pair pair) =>
      !pair.route.closed &&
      pair.validated != null &&
      _clock.elapsed - pair.validated! < const Duration(seconds: 30);

  _Pair _lookup(IceCandidatePair snapshot) {
    final pair = _pairs
        .where((p) => identical(p.identity, snapshot._identity))
        .firstOrNull;
    if (_stopped || _selected == null || pair == null || pair.route.closed) {
      throw StateError('Candidate pair not available in this ICE generation');
    }
    return pair;
  }

  void _sendToPair(IceCandidatePair snapshot, Uint8List bytes) {
    final pair = _lookup(snapshot);
    if (pair == _selected) return send(bytes);
    if (!_hasConsent() ||
        !_fresh(pair) ||
        pair.state != IcePairState.succeeded) {
      throw StateError('Pair has no fresh connectivity check');
    }
    _write(pair, bytes);
  }

  Future<IceCandidatePair> _renominate(IceCandidatePair snapshot) async {
    if (!configuration.renomination ||
        _role != IceRole.controlling ||
        _renominating) {
      throw StateError('Renomination requires an available controlling agent');
    }
    final pair = _lookup(snapshot);
    if (_selected == pair) return selectedPair!;
    final value =
        configuration.nominationValueGenerator?.call() ??
        _nominationSequence + 1;
    if (value <= _nominationSequence || value > 0xffffff) {
      throw StateError('Expected an increasing 24-bit nomination value');
    }
    _renominating = true;
    _nominationSequence = value;
    try {
      pair.cancel();
      if (!_fresh(pair)) {
        await _check(pair);
        if (!_fresh(pair) || _stopped) {
          throw StateError('Alternate route failed validation');
        }
      }
      await _check(pair, nominate: true, serial: value);
      if (_selected != pair || _stopped) {
        throw StateError('Renomination failed');
      }
      return selectedPair!;
    } finally {
      _renominating = false;
    }
  }

  void _scheduleRenomination() {
    _renominationTimer?.cancel();
    final interval = configuration.automaticRenominationInterval;
    if (interval == null ||
        _role != IceRole.controlling ||
        configuration.lite) {
      return;
    }
    _renominationTimer = Timer.periodic(
      interval,
      (_) => _evaluateAlternatives(),
    );
  }

  void _evaluateAlternatives() {
    if (!_hasConsent() || _renominating) return;
    final current = _selected!;
    final backups = _pairs
        .where((p) => p != current && !p.route.closed)
        .toList();
    final valid =
        backups
            .where((p) => p.state == IcePairState.succeeded && _fresh(p))
            .toList()
          ..sort((a, b) => b.quality.score.compareTo(a.quality.score));
    final best = valid.firstOrNull;
    if (best != null) {
      if (_state == IceConnectionState.disconnected ||
          (best.quality.score >= current.quality.score &&
              current.quality.shouldRenominate(best.quality))) {
        _renominate(IceCandidatePair._(best, _role)).ignore();
        return;
      }
    }
    // Pace probes of alternatives. Keep the current route until a
    // different one has answered an authenticated nomination.
    final eligible = backups.where((p) => p.transaction == null).toList()
      ..sort(
        (a, b) => (a.lastProbe ?? Duration.zero).compareTo(
          b.lastProbe ?? Duration.zero,
        ),
      );
    final next = eligible.firstOrNull;
    if (next != null) {
      if (current.route.closed) {
        _renominate(IceCandidatePair._(next, _role)).ignore();
      } else {
        unawaited(_check(next));
      }
    }
  }
}
