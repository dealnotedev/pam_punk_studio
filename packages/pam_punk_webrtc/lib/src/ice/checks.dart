// Portions ported from pion/ice v4.4.10.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'agent.dart';

// One component, one checklist. Ordinary checks are paced, triggered checks
// take precedence, and nomination only follows a matching authenticated reply.
extension _ConnectivityChecks on _IceGeneration {
  void _tick() {
    if (_state != IceConnectionState.checking) return;
    final waiting = _pairs.where((pair) => pair.state == IcePairState.waiting);
    final triggered = waiting.where((pair) => pair.triggered).firstOrNull;
    if (triggered != null) {
      unawaited(_check(triggered));
      return;
    }
    if (_role == IceRole.controlling && _nominating == null) {
      final best = _pairs
          .where((pair) => pair.state == IcePairState.succeeded)
          .firstOrNull;
      if (best != null && _canNominate(best)) {
        _nominating = best;
        unawaited(_check(best, nominate: true));
        return;
      }
    }
    final next = waiting.firstOrNull;
    if (next != null) unawaited(_check(next));
  }

  bool _canNominate(_Pair pair) {
    if (configuration.iceTransportPolicy == IceTransportPolicy.relay) {
      return true;
    }
    // Pion prefers a direct path and gives higher-priority candidates time
    // to succeed before nominating a relay.
    int minWait(IceCandidateType type) => switch (type) {
      IceCandidateType.host => 0,
      IceCandidateType.srflx => 500,
      IceCandidateType.prflx => 1000,
      IceCandidateType.relay => 2000,
    };
    final delay = max(minWait(pair.local.type), minWait(pair.remote.type));
    return (_clock.elapsed - _started).inMilliseconds >= delay;
  }

  StunMessage _request(_Pair pair, {bool nominate = false}) =>
      StunMessage.bindingRequest(
        username: '$_remoteUfrag:$ufrag',
        password: _remotePassword,
        priority: pair.route.base.peerReflexivePriority,
        iceControlling: _role == IceRole.controlling ? _tieBreaker : null,
        iceControlled: _role == IceRole.controlled ? _tieBreaker : null,
        useCandidate: nominate,
      );

  Future<void> _check(_Pair pair, {bool nominate = false}) async {
    final request = _request(pair, nominate: nominate);
    final id = pair.transaction = request.transactionId;
    final sentAt = _clock.elapsed;
    pair.requests++;
    pair.state = IcePairState.inProgress;
    try {
      final reply = await pair.route.client.transact(
        request,
        pair.address,
        pair.remote.port,
        password: _remotePassword,
        requireFingerprint: true,
        initialRto: Duration(
          milliseconds: max(
            500,
            50 * _pairs.where((p) => p.state == IcePairState.inProgress).length,
          ),
        ),
        timeout: configuration.connectionTimeout,
      );
      if (_state != IceConnectionState.checking || pair.transaction != id) {
        return;
      }
      pair.transaction = null;
      if (_nominating == pair) _nominating = null;
      if (reply.errorCode == 487) {
        // A late 487 for a superseded role is ignored via transaction ID.
        _switchRole();
        pair.triggered = true;
        return;
      }
      final mapped = reply.xorMappedAddress;
      if (!reply.isBindingSuccess ||
          mapped == null ||
          mapped.port == 0 ||
          !pair.route.accepts(mapped.address)) {
        pair.state = IcePairState.failed;
        return;
      }
      pair.responses++;
      pair.rtt = _clock.elapsed - sentAt;
      pair.local = pair.route.validLocal(mapped.address, mapped.port);
      pair.state = IcePairState.succeeded;
      _sortPairs();
      if (nominate || (_role == IceRole.controlled && pair.remoteNominated)) {
        _select(pair);
      }
    } catch (error) {
      if (_stopped || pair.transaction != id) return;
      pair.transaction = null;
      pair.state = IcePairState.failed;
      if (_nominating == pair) _nominating = null;
    }
  }

  void _handleCheck(
    IceRoute route,
    StunMessage request,
    InternetAddress address,
    int port,
  ) {
    if (request.username != '$ufrag:$_remoteUfrag' ||
        !request.checkFingerprint() ||
        !request.checkIntegrity(password)) {
      return;
    }

    void respond(StunMessage reply) =>
        route.transport.send(reply.bytes, address, port);
    if (request.unknownRequiredAttributes.isNotEmpty) {
      respond(request.error(420, password: password));
      return;
    }
    final selected = _selected;
    if (selected != null) {
      if (selected.route == route &&
          selected.address == address &&
          selected.remote.port == port &&
          _hasConsent()) {
        respond(request.success(address, port, password: password));
      }
      return;
    }
    final controlling = request.iceControlling;
    final controlled = request.iceControlled;
    final priority = request.priority;
    if ((controlling == null) == (controlled == null) ||
        priority == null ||
        priority < 1 ||
        priority > 0x7fffffff ||
        (controlled != null && request.useCandidate)) {
      respond(request.error(400, password: password));
      return;
    }
    final localControls = _role == IceRole.controlling;
    if (localControls == (controlling != null)) {
      // Dart VM ints are signed. Flip the sign bit for unsigned comparison.
      const high = 1 << 63;
      final localWins =
          (_tieBreaker ^ high) >= ((controlling ?? controlled!) ^ high);
      if (localControls == localWins) {
        respond(request.error(487, password: password));
        return;
      }
      _switchRole();
    }

    var pair = _pairs
        .where(
          (p) =>
              p.route == route && p.address == address && p.remote.port == port,
        )
        .firstOrNull;
    if (pair == null) {
      // An authenticated request can reveal the actual address behind a
      // .local name or an unadvertised mapping. Use its observed source.
      final candidate = IceCandidate(
        type: IceCandidateType.prflx,
        address: address.address,
        port: port,
        foundation: IceCandidate.foundationFor(
          IceCandidateType.prflx,
          address.address,
        ),
        priority: priority,
      );
      pair = _addPair(route, candidate);
      if (pair == null) return;
    }
    respond(request.success(address, port, password: password));
    if (request.useCandidate && _role == IceRole.controlled) {
      pair.remoteNominated = true;
      if (pair.state == IcePairState.succeeded) {
        _select(pair);
        return;
      }
    }
    // Cancel an ordinary transaction once if the peer is ready before a
    // retransmit. Duplicates must not keep restarting a triggered check.
    if (pair.state == IcePairState.succeeded || _nominating == pair) return;
    if (pair.state == IcePairState.inProgress && pair.triggered) return;
    pair.cancel();
    pair.triggered = true;
    pair.state = IcePairState.waiting;
  }

  void _switchRole() {
    _role = _role == IceRole.controlling
        ? IceRole.controlled
        : IceRole.controlling;
    _roleSwitches++;
    _tieBreaker = _newTieBreaker();
    _nominating = null;
    for (final pair in _pairs) {
      pair.remoteNominated = false;
      pair.cancel();
      if (pair.state == IcePairState.inProgress) {
        pair.state = IcePairState.waiting;
      }
    }
    _sortPairs();
  }

  void _select(_Pair pair) {
    if (_state != IceConnectionState.checking) return;
    _selected = pair;
    unawaited(_mdns?.close());
    _pacer?.cancel();
    _deadline?.cancel();
    for (final other in _pairs) {
      if (other.transaction != null) {
        other.cancel();
        other.state = IcePairState.failed;
      }
    }
    _renewConsent();
    _scheduleConsent();
    _connected.complete(selectedPair!);
  }

  static const _lifetime = Duration(seconds: 30);

  bool _hasConsent() {
    if (_stopped) return false;
    if (_clock.elapsed - _lastConsent < _lifetime) return true;
    _expire();
    return false;
  }

  void _expire() => _fail(TimeoutException('ICE consent expired'));

  void _renewConsent() {
    _lastConsent = _clock.elapsed;
    _expiry?.cancel();
    _idle?.cancel();
    _expiry = Timer(_lifetime, _expire);
    _idle = Timer(
      const Duration(seconds: 12),
      () => _transition(IceConnectionState.disconnected),
    );
    _transition(IceConnectionState.connected);
  }

  // RFC 7675: one request per transaction, a fresh ID every 4 to 6 seconds,
  // and an independent 30 second deadline. Incoming traffic is not consent.
  void _scheduleConsent() {
    _consentTimer = Timer(
      Duration(milliseconds: 4000 + _random.nextInt(2001)),
      () {
        if (!_hasConsent()) return;
        _scheduleConsent();
        unawaited(_probe(_selected!));
      },
    );
  }

  Future<void> _probe(_Pair pair) async {
    final started = _clock.elapsed;
    pair.requests++;
    try {
      final response = await pair.route.client.transact(
        _request(pair),
        pair.address,
        pair.remote.port,
        password: _remotePassword,
        requireFingerprint: true,
        attempts: 1,
        initialRto: const Duration(seconds: 2),
        timeout: _lifetime,
      );
      if (!_hasConsent()) return;
      if (response.errorCode == 403) {
        _fail(StateError('ICE consent revoked'));
      } else if (response.isBindingSuccess &&
          response.xorMappedAddress != null) {
        pair.responses++;
        pair.rtt = _clock.elapsed - started;
        _consentResponses++;
        _renewConsent();
      }
    } on TimeoutException {
      // One missed check is tolerated until the independent expiry deadline.
    } on SocketException {
      // A later check may succeed on the selected path.
    } on StateError {
      // Transaction cancelled during close.
    }
  }
}
