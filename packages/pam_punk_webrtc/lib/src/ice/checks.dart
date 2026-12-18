// Portions ported from pion/ice v4.4.10.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'agent.dart';

/// Pion sends fresh Binding requests on check ticks. Several transactions
/// can be outstanding for a single check. A delayed authenticated response
/// still wins until its own deadline, even if a later request was sent.
final class _CheckRound {
  _CheckRound(this.pair);

  final _Pair pair;
  final _ids = <Uint8List>{};
  final result = Completer<({StunMessage response, Duration rtt})>();
  Timer? _retry;
  int _sent = 0;

  // Keep the transaction IDs of probes already on the wire until their
  // existing deadlines. An ordinary check need not send any more probes.
  void stopRetries() {
    _retry?.cancel();
    if (_ids.isEmpty) cancel();
  }

  void cancel() {
    _retry?.cancel();
    for (final id in _ids) {
      pair.route.client.cancel(id);
    }
    _ids.clear();
    if (!result.isCompleted) {
      result.completeError(StateError('ICE check cancelled'));
    }
  }

  Future<({StunMessage response, Duration rtt})> run(
    _IceGeneration generation,
    StunMessage Function() build,
  ) {
    final config = generation.configuration;
    final timeout = config.connectionTimeout < const Duration(seconds: 4)
        ? config.connectionTimeout
        : const Duration(seconds: 4);
    // maxBindingRequests counts the retry budget after the first check.
    Future<void> transmit() async {
      if (result.isCompleted) return;
      final StunMessage request;
      try {
        request = build();
      } catch (error, stack) {
        result.completeError(error, stack);
        cancel();
        return;
      }
      final id = request.transactionId;
      _ids.add(id);
      pair.recordRequest();
      _sent++;
      if (_sent > config.maxBindingRequests) _retry?.cancel();
      final start = pair.lastProbe = generation._clock.elapsed;
      try {
        final response = await pair.route.client.transact(
          request,
          pair.address,
          pair.remote.port,
          password: generation._remotePassword,
          requireFingerprint: true,
          attempts: 1,
          timeout: timeout,
        );
        if (!result.isCompleted) {
          result.complete((
            response: response,
            rtt: generation._clock.elapsed - start,
          ));
          cancel();
        }
      } catch (error, stack) {
        if (!result.isCompleted &&
            _ids.length == 1 &&
            _retry?.isActive == false) {
          result.completeError(error, stack);
          cancel();
        }
      } finally {
        _ids.remove(id);
      }
    }

    _retry = Timer.periodic(config.checkInterval, (_) => unawaited(transmit()));
    unawaited(transmit());
    return result.future;
  }
}

// One component, one checklist. Ordinary checks are paced, triggered checks
// take precedence, and nomination only follows a matching authenticated reply.
extension _ConnectivityChecks on _IceGeneration {
  void _tick() {
    if (_state != IceConnectionState.checking) return;
    final waiting = _pairs
        .where((p) => p.state == IcePairState.waiting)
        .toList();
    for (final triggered in waiting.where((p) => p.triggered)) {
      unawaited(_check(triggered));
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
    for (final pair in waiting.where((p) => !p.triggered)) {
      unawaited(_check(pair));
    }
  }

  bool _canNominate(_Pair pair) {
    if (configuration.candidateTypes.length == 1 &&
        configuration.candidateTypes.contains(IceCandidateType.relay) &&
        !configuration.acceptanceMinWait.containsKey(IceCandidateType.relay)) {
      return true;
    }
    // Pion prefers a direct path and gives higher-priority candidates time
    // to succeed before nominating a relay.
    int minWait(IceCandidateType type) =>
        configuration.acceptanceMinWait[type]?.inMilliseconds ??
        switch (type) {
          IceCandidateType.host => 0,
          IceCandidateType.srflx => 500,
          IceCandidateType.prflx => 1000,
          IceCandidateType.relay => 2000,
        };
    final delay = max(minWait(pair.local.type), minWait(pair.remote.type));
    return (_clock.elapsed - _started).inMilliseconds >= delay;
  }

  StunAttribute _padding(int unpadded) => StunAttribute(
    StunAttr.padding,
    Uint8List(max(0, configuration.paddedCheckSize - unpadded - 4)),
  );

  StunMessage _request(
    _Pair pair, {
    bool nominate = false,
    int? serial,
    bool padded = false,
  }) {
    StunMessage build(List<StunAttribute> extra) => StunMessage.bindingRequest(
      username: '$_remoteUfrag:$ufrag',
      password: _remotePassword,
      priority: pair.route.base.peerReflexivePriority,
      iceControlling: _role == IceRole.controlling ? _tieBreaker : null,
      iceControlled: _role == IceRole.controlled ? _tieBreaker : null,
      useCandidate: nominate,
      attributes: extra,
    );
    final attributes = [
      if (serial != null)
        StunAttribute.uint32(configuration.nominationAttribute, serial),
    ];
    if (padded) attributes.add(_padding(build(attributes).bytes.length));
    return build(attributes);
  }

  Future<void> _check(_Pair pair, {bool nominate = false, int? serial}) async {
    if (_stopped || configuration.lite || pair.route.closed) return;
    if (pair.transaction != null) return;
    final round = pair.transaction = _CheckRound(pair);
    pair.state = IcePairState.inProgress;
    try {
      final result = await round.run(
        this,
        () => _request(
          pair,
          nominate: nominate,
          serial: serial,
          padded: pair.padded && pair.validated == null && !nominate,
        ),
      );
      final reply = result.response;
      if (_stopped || pair.transaction != round) {
        return;
      }
      pair.transaction = null;
      if (_nominating == pair) _nominating = null;
      pair.lastCheckError = reply.errorCode;
      if (reply.errorCode == 487) {
        // A late 487 for a superseded role is ignored via transaction ID.
        if (_selected != null || _remoteLite) {
          pair.state = IcePairState.failed;
          return;
        }
        _switchRole();
        pair.triggered = true;
        return;
      }
      if (!reply.isBindingSuccess) {
        pair.state = IcePairState.failed;
        return;
      }
      // StunClient verified the transaction, peer address, port and integrity.
      // XOR-MAPPED-ADDRESS describes our socket as the peer sees it. It need
      // not have the same address family as the actual packet source.
      final mapped = reply.xorMappedAddress;
      if (mapped == null ||
          mapped.port == 0 ||
          !pair.route.acceptsMapping(mapped.address)) {
        pair.rejectedMappings++;
        pair.state = IcePairState.failed;
        return;
      }
      pair.translatedMapping = mapped.address.type != pair.address.type;
      pair.recordResponse(result.rtt);
      if (pair.route.base.type != IceCandidateType.relay) {
        pair.local = pair.route.validLocal(mapped.address, mapped.port);
      }
      if (configuration.paddedCheckSize > 0 &&
          !pair.padded &&
          !nominate &&
          pair.validated == null) {
        pair.padded = true;
        await _check(pair);
        return;
      }
      pair.validated = _clock.elapsed;
      pair.state = IcePairState.succeeded;
      _sortPairs();
      if (nominate || (_role == IceRole.controlled && pair.remoteNominated)) {
        _select(pair);
      }
    } catch (error) {
      if (_stopped || pair.transaction != round) return;
      pair.transaction = null;
      pair.state = IcePairState.failed;
      if (_nominating == pair) _nominating = null;
    }
  }

  // Only the latest accepted nomination may select a pair when its reverse
  // check completes. A nomination on the active socket can cancel a switch.
  bool _recordNomination(_Pair pair, StunMessage request) {
    if (_role != IceRole.controlled ||
        request.iceControlling == null ||
        request.iceControlled != null) {
      return false;
    }
    final serial = _serial(request);
    if (serial != null) {
      if (serial <= (_lastRemoteNomination ?? -1)) return false;
      _lastRemoteNomination = serial;
    } else {
      if (!request.useCandidate || _lastRemoteNomination != null) return false;
      final selected = _selected;
      if (selected != null &&
          configuration.checkNominationPriority &&
          selected.priority(_role) > pair.priority(_role)) {
        return false;
      }
    }
    for (final previous in _pairs) {
      previous.remoteNominated = previous == pair;
    }
    return true;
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
    if (selected != null && !_hasConsent()) return;
    StunMessage success() {
      final reply = request.success(address, port, password: password);
      if (configuration.paddedCheckSize == 0 ||
          request.get(StunAttr.padding) == null) {
        return reply;
      }
      return request.success(
        address,
        port,
        password: password,
        attributes: [_padding(reply.bytes.length)],
      );
    }

    if (selected != null &&
        selected.route == route &&
        selected.address == address &&
        selected.remote.port == port) {
      selected.recordInbound();
      if (configuration.bindingRequestHandler?.call(
            request,
            selected.local,
            selected.remote,
          ) ==
          false) {
        return;
      }
      respond(success());
      selected.responsesSent++;
      if (configuration.lite) {
        _renewConsent();
      } else {
        _markActive();
      }
      final priority = request.priority;
      if (priority != null && priority >= 1 && priority <= 0x7fffffff) {
        _recordNomination(selected, request);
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
      if (configuration.lite ||
          _remoteLite ||
          _selected != null ||
          localControls == localWins) {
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
      final tcp = switch (route.base.tcpType) {
        IceTcpType.active => IceTcpType.passive,
        IceTcpType.passive => IceTcpType.active,
        _ => null,
      };
      final candidate = IceCandidate(
        tcpType: tcp,
        type: IceCandidateType.prflx,
        address: address.address,
        port: port,
        foundation: IceCandidate.foundationFor(
          IceCandidateType.prflx,
          address.address,
          tcpType: tcp,
        ),
        priority: priority,
      );
      pair = _addPair(route, candidate);
      if (pair == null) return;
      if (_remote.length < 64 &&
          !_remote.any(
            (c) =>
                c.address == candidate.address &&
                c.port == port &&
                c.isTcp == candidate.isTcp,
          )) {
        _remote.add(candidate);
      }
    }
    pair.recordInbound();
    if (configuration.bindingRequestHandler?.call(
          request,
          pair.local,
          pair.remote,
        ) ==
        false) {
      return;
    }
    respond(success());
    pair.responsesSent++;
    // Selection and validation are independent. A controlling browser may
    // start sending on a second socket while our original path still works.
    // Even if priority keeps that path selected, validate the return route.
    if (_recordNomination(pair, request)) {
      if (configuration.lite) {
        pair.state = IcePairState.succeeded;
        pair.validated = _clock.elapsed;
      }
      if (pair.state == IcePairState.succeeded && _fresh(pair)) {
        _select(pair);
        return;
      }
    }
    if (configuration.lite) return;
    if (selected != null) {
      // An ordinary check may be waiting only for an old reply. Start a
      // full triggered check when the peer actively probes this path.
      if (!pair.triggered && pair.transaction != null) pair.cancel();
      if (pair.transaction == null &&
          (pair.state != IcePairState.succeeded || !_fresh(pair))) {
        pair.triggered = true;
        unawaited(_check(pair));
      }
      return;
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
    if (_stopped || pair == _selected) return;
    final transport = pair.route.transport;
    if (transport is MuxRoute &&
        !transport.select(pair.address, pair.remote.port)) {
      pair.state = IcePairState.failed;
      return;
    }
    _selected?.nominated = false;
    _selected = pair;
    _nominating = null;
    pair.nominated = true;
    _pacer?.cancel();
    _deadline?.cancel();
    _consentTimer?.cancel();
    _keepalive?.cancel();
    for (final other in _pairs) {
      // The controlling peer may already be sending on another socket.
      // Honor replies to outstanding checks without changing the selection.
      if (other != pair && _role == IceRole.controlled && !configuration.lite) {
        other.remoteNominated = false;
        // A relay can win before the phone answers the first LAN probes.
        // Keep the existing bounded retry budget for host-to-host checks.
        if (!other.triggered && !(pair.usesRelay && other.isHostPath)) {
          other.transaction?.stopRetries();
        } else if (other.state == IcePairState.waiting) {
          // The pacer just stopped. Dispatch any queued check we kept.
          unawaited(_check(other));
        }
        continue;
      }
      if (other.transaction != null) {
        other.cancel();
        other.state = IcePairState.waiting;
      }
    }
    _renewConsent();
    if (!configuration.lite) {
      _scheduleConsent();
      if (configuration.keepaliveInterval > Duration.zero) {
        _keepalive = Timer.periodic(configuration.keepaliveInterval, (_) {
          if (_hasConsent() &&
              _clock.elapsed - _lastConsent >=
                  configuration.keepaliveInterval) {
            unawaited(_probe(pair, keepalive: true));
          }
        });
      }
    }
    _scheduleRenomination();
    final snapshot = selectedPair!;
    _agent._pairEvents.add(snapshot);
    if (!_connected.isCompleted) _connected.complete(snapshot);
  }

  static const _lifetime = Duration(seconds: 30);

  bool _hasConsent() {
    if (_stopped) return false;
    if (_bothLite || _clock.elapsed - _lastConsent < _lifetime) return true;
    _expire();
    return false;
  }

  void _expire() => _fail(TimeoutException('ICE consent expired'));

  void _renewConsent() {
    _lastConsent = _clock.elapsed;
    _expiry?.cancel();
    if (!_bothLite) _expiry = Timer(_lifetime, _expire);
    _markActive();
  }

  // Receive-idle state and the absolute consent lifetime are independent.
  void _markActive() {
    _idle?.cancel();
    _failed?.cancel();
    final disconnect = configuration.disconnectedTimeout;
    if (disconnect > Duration.zero) {
      _idle = Timer(disconnect, () {
        if (!_stopped) _transition(IceConnectionState.disconnected);
      });
    }
    if (configuration.failedTimeout > Duration.zero) {
      _failed = Timer(
        disconnect + configuration.failedTimeout,
        () => _fail(TimeoutException('ICE receive timeout')),
      );
    }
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

  Future<void> _probe(_Pair pair, {bool keepalive = false}) async {
    final started = _clock.elapsed;
    pair.recordRequest();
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
      if (pair != _selected || pair.route.closed || !_hasConsent()) return;
      if (response.errorCode == 403) {
        _fail(StateError('ICE consent revoked'));
      } else if (response.isBindingSuccess &&
          response.xorMappedAddress != null) {
        pair.recordResponse(_clock.elapsed - started);
        pair.validated = _clock.elapsed;
        if (!keepalive) _consentResponses++;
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
