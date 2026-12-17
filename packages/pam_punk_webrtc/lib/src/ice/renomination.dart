// Portions ported from pion/ice v4.4.10 agent.go and renomination.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'agent.dart';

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
        .where(
          (p) => p.id == snapshot.id && identical(p.remote, snapshot.remote),
        )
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

  double _quality(_Pair pair) {
    int score(IceCandidate c) => switch (c.type) {
      IceCandidateType.host => 100,
      IceCandidateType.srflx => 50,
      IceCandidateType.prflx => 30,
      IceCandidateType.relay => 10,
    };
    final ms = pair.rtt?.inMilliseconds;
    final penalty = ms == null ? 30 : log(max(1, ms)) / ln10 * 10;
    final recent =
        pair.validated != null &&
        _clock.elapsed - pair.validated! < const Duration(seconds: 5);
    return (score(pair.local) + score(pair.remote)) / 2 -
        penalty +
        (recent ? 20 : 0);
  }

  void _scheduleRenomination() {
    _renominationTimer?.cancel();
    final interval = configuration.automaticRenominationInterval;
    if (interval == null ||
        _role != IceRole.controlling ||
        configuration.lite) {
      return;
    }
    _renominationTimer = Timer.periodic(interval, (_) {
      if (!_hasConsent() || _renominating) return;
      final current = _selected!;
      final backups = _pairs
          .where((p) => p != current && !p.route.closed)
          .toList();
      final valid =
          backups
              .where((p) => p.state == IcePairState.succeeded && _fresh(p))
              .toList()
            ..sort((a, b) => _quality(b).compareTo(_quality(a)));
      final best = valid.firstOrNull;
      if (best != null) {
        final upgrade =
            (current.local.type == IceCandidateType.relay ||
                current.remote.type == IceCandidateType.relay) &&
            best.local.type == IceCandidateType.host &&
            best.remote.type == IceCandidateType.host;
        final faster =
            current.rtt != null &&
            best.rtt != null &&
            current.rtt! - best.rtt! > const Duration(milliseconds: 10);
        if (upgrade ||
            faster ||
            _state == IceConnectionState.disconnected ||
            _quality(best) > _quality(current) * 1.15) {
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
      if (next != null) unawaited(_check(next));
    });
  }
}
