// Portions ported from pion/ice v4.4.10.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../stun/message.dart';
import 'candidate.dart';
import 'configuration.dart';
import 'gather.dart';
import 'mdns.dart';
import 'transport.dart';
import 'udp_mux.dart';

part 'renomination.dart';

part 'checks.dart';
part 'connection.dart';

enum IceRole { controlling, controlled }

enum IceConnectionState {
  initial,
  gathering,
  ready,
  checking,
  connected,
  disconnected,
  failed,
  closed,
}

enum IcePairState { waiting, inProgress, succeeded, failed }

enum IceGatheringState { initial, gathering, complete }

/// Candidate statistics from one instant. A masked remote address may not
/// have a known IP family until it resolves or an authenticated check arrives.
final class IceCandidateStats {
  IceCandidateStats._(IceCandidate c, this.timestamp)
    : id = c.id,
      address = c.address,
      port = c.port,
      priority = c.priority,
      candidateType = c.type,
      relayProtocol = c.relayProtocol,
      networkType = c.isMdns
          ? null
          : IceNetworkType.forAddress(InternetAddress(c.address), tcp: c.isTcp);
  final DateTime timestamp;
  final String id, address;
  final int port, priority;
  final IceNetworkType? networkType;
  final IceCandidateType candidateType;
  final String? relayProtocol;
}

/// A snapshot of a checked route. The local address can be mapped by NAT,
/// while the socket stays bound to the original host candidate.
final class IceCandidatePair {
  IceCandidatePair._(_Pair pair, IceRole role)
    : id = pair.id,
      _identity = pair.identity,
      timestamp = DateTime.now(),
      firstRequestTimestamp = pair.firstRequest,
      lastRequestTimestamp = pair.lastRequest,
      firstResponseTimestamp = pair.firstResponse,
      lastResponseTimestamp = pair.lastResponse,
      firstRequestReceivedTimestamp = pair.firstInbound,
      lastRequestReceivedTimestamp = pair.lastInbound,
      lastPacketReceivedTimestamp = pair.lastPacketReceived,
      lastPacketSentTimestamp = pair.lastPacketSent,
      quality = pair.quality,
      local = pair.local,
      bytesSent = pair.bytesSent,
      bytesReceived = pair.bytesReceived,
      packetsSent = pair.packetsSent,
      packetsReceived = pair.packetsReceived,
      requestsReceived = pair.requestsReceived,
      responsesSent = pair.responsesSent,
      translatedMapping = pair.translatedMapping,
      rejectedMappings = pair.rejectedMappings,
      lastCheckError = pair.lastCheckError,
      nominated = pair.nominated,
      totalRoundTripTime = pair.totalRtt,
      remote = pair.remote,
      state = pair.state,
      priority = pair.priority(role),
      roundTripTime = pair.rtt,
      requestsSent = pair.requests,
      responsesReceived = pair.responses;
  final DateTime timestamp;
  final DateTime? firstRequestTimestamp,
      lastRequestTimestamp,
      firstResponseTimestamp,
      lastResponseTimestamp,
      firstRequestReceivedTimestamp,
      lastRequestReceivedTimestamp,
      lastPacketReceivedTimestamp,
      lastPacketSentTimestamp;
  final Object _identity;
  String get localCandidateId => local.id;
  String get remoteCandidateId => remote.id;
  final IceRouteQuality quality;
  final int id;
  final int bytesSent, bytesReceived, packetsSent, packetsReceived;
  final int requestsReceived, responsesSent;

  /// The peer reports a different IP family from the actual socket.
  final bool translatedMapping;
  final int rejectedMappings;
  final int? lastCheckError;
  final bool nominated;
  final Duration totalRoundTripTime;
  final IceCandidate local;
  final IceCandidate remote;
  final IcePairState state;
  final int priority;
  final Duration? roundTripTime;
  final int requestsSent;
  final int responsesReceived;
}

final class _Pair {
  _Pair(this.id, this.route, this.remote)
    : local = route.base,
      address = InternetAddress(remote.address);
  final int id;
  int bytesSent = 0, bytesReceived = 0, packetsSent = 0, packetsReceived = 0;
  int requestsReceived = 0, responsesSent = 0;
  bool translatedMapping = false;
  int rejectedMappings = 0;
  int? lastCheckError;
  bool nominated = false, padded = false;
  Duration totalRtt = Duration.zero;
  Duration? validated, lastProbe;
  final IceRoute route;
  IceCandidate remote;
  final Object identity = Object();
  int? fixedPriority;
  final InternetAddress address;
  IceCandidate local;
  bool get usesRelay =>
      route.base.type == IceCandidateType.relay ||
      remote.type == IceCandidateType.relay;
  bool get isHostPath =>
      route.base.type == IceCandidateType.host &&
      remote.type == IceCandidateType.host;
  IcePairState state = IcePairState.waiting;
  bool remoteNominated = false;
  bool triggered = false;
  Duration? rtt;
  int requests = 0;
  int responses = 0;
  DateTime? firstRequest,
      lastRequest,
      firstResponse,
      lastResponse,
      firstInbound,
      lastInbound,
      lastPacketReceived,
      lastPacketSent;

  void recordRequest() {
    requests++;
    lastRequest = DateTime.now();
    firstRequest ??= lastRequest;
  }

  void recordInbound() {
    requestsReceived++;
    lastInbound = DateTime.now();
    firstInbound ??= lastInbound;
  }

  void recordResponse(Duration elapsed) {
    responses++;
    lastResponse = DateTime.now();
    firstResponse ??= lastResponse;
    rtt = elapsed;
    totalRtt += elapsed;
  }

  IceRouteQuality get quality => IceRouteQuality(
    local: local.type,
    remote: remote.type,
    rtt: rtt,
    recentResponse:
        lastResponse != null &&
        DateTime.now().difference(lastResponse!) < const Duration(seconds: 5),
  );
  _CheckRound? transaction;

  int priority(IceRole role) =>
      fixedPriority ??
      IceCandidate.pairPriority(
        local.priority,
        remote.priority,
        controlling: role == IceRole.controlling,
      );

  void cancel() {
    final round = transaction;
    transaction = null;
    round?.cancel();
  }
}

/// Single-component ICE for UDP and TCP transports. Browser-masked addresses
/// are learned from mDNS or authenticated checks, never from unicast DNS.
final class IceAgent {
  IceAgent({WebRtcConfiguration? configuration, this.onDatagram, this.onError})
    : _configuration = configuration ?? WebRtcConfiguration();

  WebRtcConfiguration _configuration;
  WebRtcConfiguration get configuration => _configuration;
  final void Function(Uint8List)? onDatagram;
  final void Function(Object)? onError;
  final _events = StreamController<IceConnectionState>.broadcast();
  final _pairEvents = StreamController<IceCandidatePair>.broadcast();
  final _candidates = StreamController<IceCandidate?>.broadcast();
  int _pairSequence = 0;
  late _IceGeneration _current = _IceGeneration(
    this,
    localUfrag: configuration.localUfrag,
    localPassword: configuration.localPassword,
  );

  /// A null terminates one-shot gathering. Continual gathering stays open.
  Stream<IceCandidate?> get candidates => _candidates.stream;
  Stream<IceCandidatePair> get selectedPairs => _pairEvents.stream;
  List<IceCandidate> get localCandidates => List.unmodifiable(_current._local);
  List<IceCandidate> get remoteCandidates =>
      List.unmodifiable(_current._remote);
  List<IceCandidateStats> _stats(List<IceCandidate> candidates) {
    final now = DateTime.now();
    return [for (final c in candidates) IceCandidateStats._(c, now)];
  }

  List<IceCandidateStats> get localCandidateStats => _stats(_current._local);
  List<IceCandidateStats> get remoteCandidateStats => _stats(_current._remote);
  IceGatheringState get gatheringState => _current._gatheringState;
  int get bytesSent => _current._sent;
  int get bytesReceived => _current._received;

  /// Non-STUN packets discarded after selection for lack of a validated path.
  int get unvalidatedDatagrams => _current._unvalidatedDatagrams;
  Future<IceCandidatePair> renominate(IceCandidatePair pair) =>
      _current._renominate(pair);
  void sendToPair(IceCandidatePair pair, Uint8List bytes) =>
      _current._sendToPair(pair, bytes);

  /// Transfer ownership of a custom packet transport to this generation.
  Future<void> addVirtualCandidate(
    IceCandidate candidate,
    IceTransport transport,
  ) async {
    if (_current._stopped || _current._advertised.length >= 64) {
      throw StateError('ICE generation is unavailable');
    }
    if (_current._gatheringState != IceGatheringState.initial &&
        (configuration.mdnsMode == IceMdnsMode.queryAndGather ||
            configuration.addressRewriteRules.isNotEmpty)) {
      throw StateError('Register virtual mappings before gathering');
    }
    await _current._gatherer.addVirtualCandidate(candidate, transport);
  }

  String get ufrag => _current.ufrag;
  String get password => _current.password;
  IceConnectionState get state => _current._state;
  Stream<IceConnectionState> get states => _events.stream;
  IceRole get role => _current._role;
  Future<IceCandidatePair> get connected => _current._connected.future;
  IceCandidatePair? get selectedPair => _current.selectedPair;

  /// Transport used between the local socket and the current TURN server.
  String? get selectedRelayProtocol => _current._selected?.local.relayProtocol;
  List<IceCandidatePair> get checklist => [
    for (final pair in _current._pairs) IceCandidatePair._(pair, role),
  ];
  List<String> get gatheringErrors =>
      List.unmodifiable(_current._gatherer.problems);
  int get stunResponses => _current._gatherer.stunResponses;
  int get consentResponses => _current._consentResponses;
  int get roleSwitches => _current._roleSwitches;

  Future<List<IceCandidate>> gather() => _current.gather();

  /// Replace the STUN and TURN URLs for future gathering rounds. A current
  /// allocation keeps its credentials until it is released.
  void updateOptions({required List<IceServer> iceServers}) {
    if (_current._stopped) throw StateError('ICE agent stopped');
    final next = configuration.withIceServers(iceServers);
    _current._gatherer.config = next;
    _current.configuration = next;
    _configuration = next;
  }

  /// Start checks without blocking while the peer exchanges candidates.
  IceConnection startDial(String remoteUfrag, String remotePassword) {
    start(
      remoteUfrag: remoteUfrag,
      remotePassword: remotePassword,
      role: IceRole.controlling,
    );
    return connection;
  }

  IceConnection startAccept(String remoteUfrag, String remotePassword) {
    start(remoteUfrag: remoteUfrag, remotePassword: remotePassword);
    return connection;
  }

  IceConnection get connection => _current.connection;
  ({String ufrag, String password})? get remoteCredentials =>
      _current._credentials;

  void setRemoteCredentials(String ufrag, String password) {
    if (_current._stopped || _current._startedChecks) {
      throw StateError('A new ICE generation is required');
    }
    if (!RegExp(r'^[A-Za-z0-9+/]{4,256}$').hasMatch(ufrag) ||
        !RegExp(r'^[A-Za-z0-9+/]{22,256}$').hasMatch(password)) {
      throw const FormatException('Invalid remote ICE credentials');
    }
    _current._credentials = (ufrag: ufrag, password: password);
  }

  void setRemoteIceLite(bool lite) {
    if (_current._stopped || _current._startedChecks) {
      throw StateError('ICE role already determined');
    }
    _current._remoteLite = lite;
  }

  Future<IceConnection> dial(String remoteUfrag, String remotePassword) =>
      _connect(remoteUfrag, remotePassword, IceRole.controlling);
  Future<IceConnection> accept(String remoteUfrag, String remotePassword) =>
      _connect(remoteUfrag, remotePassword, IceRole.controlled);

  Future<IceConnection> _connect(
    String ufrag,
    String password,
    IceRole role,
  ) async {
    final generation = _current;
    start(remoteUfrag: ufrag, remotePassword: password, role: role);
    await generation._connected.future;
    return generation.connection;
  }

  /// Supply authenticated signaling data before, during, or after gathering.
  /// Call gather separately to create local routes. Use controlling
  /// against a remote ICE-lite endpoint. More candidates can arrive later.
  void start({
    String? remoteUfrag,
    String? remotePassword,
    List<IceCandidate> candidates = const [],
    IceRole role = IceRole.controlled,
    bool? remoteLite,
  }) {
    if ((remoteUfrag == null) != (remotePassword == null)) {
      throw const FormatException('Incomplete credentials');
    }
    _current.start(
      remoteLite: remoteLite ?? _current._remoteLite,
      remoteUfrag: remoteUfrag ?? remoteCredentials?.ufrag ?? '',
      remotePassword: remotePassword ?? remoteCredentials?.password ?? '',
      candidates: [..._current._early, ...candidates],
      role: role,
    );
  }

  void addRemoteCandidate(IceCandidate candidate) =>
      _current.addRemoteCandidate(candidate);
  void send(Uint8List bytes) => _current.send(bytes);

  /// Stop the old transport and gather with fresh local credentials.
  /// Exchange the new credentials, call [start] and await [connected] again.
  /// The previous pair is unavailable as soon as restart begins.
  /// New options apply only to this generation. Explicit credentials must
  /// be fresh even if they come from a replacement configuration.
  Future<List<IceCandidate>> restart({
    WebRtcConfiguration? configuration,
    String? localUfrag,
    String? localPassword,
  }) async {
    if (state == IceConnectionState.closed) {
      throw StateError('ICE agent closed');
    }
    localUfrag ??= configuration?.localUfrag;
    localPassword ??= configuration?.localPassword;
    if ((localUfrag == null) != (localPassword == null) ||
        (localUfrag != null &&
            (!RegExp(r'^[A-Za-z0-9+/]{4,256}$').hasMatch(localUfrag) ||
                !RegExp(r'^[A-Za-z0-9+/]{22,256}$').hasMatch(localPassword!) ||
                localUfrag == ufrag ||
                localPassword == password))) {
      throw ArgumentError('Expected fresh ICE credentials');
    }
    final old = _current;
    _configuration = configuration ?? _configuration;
    _current = _IceGeneration(
      this,
      localUfrag: localUfrag,
      localPassword: localPassword,
    );
    final cleanup = old.close(restarting: true);
    try {
      return await _current.gather();
    } finally {
      await cleanup;
    }
  }

  /// Complete after subscribers have drained the state and candidate streams.
  Future<void> gracefulClose() async {
    await close();
    await Future.wait([_events.done, _pairEvents.done, _candidates.done]);
  }

  Future<void> close() {
    final closing = _current.close();
    unawaited(_events.close());
    unawaited(_pairEvents.close());
    unawaited(_candidates.close());
    return closing;
  }
}

// Keep transactions, timers, callbacks and credentials in their own
// generation. A late response can never nominate a pair after a restart.
final class _IceGeneration {
  _IceGeneration(this._agent, {String? localUfrag, String? localPassword})
    : configuration = _agent.configuration {
    ufrag = localUfrag ?? _token(12);
    password = localPassword ?? _token(24);
    _connected.future.ignore();
  }

  final IceAgent _agent;
  late final connection = IceConnection._(this);
  ({String ufrag, String password})? _credentials;
  bool _startedChecks = false;
  final _early = <IceCandidate>[];
  WebRtcConfiguration configuration;
  final _random = Random.secure();
  final _clock = Stopwatch()..start();
  final _connected = Completer<IceCandidatePair>();
  late final _gatherer = IceGatherer(
    configuration,
    _receive,
    _routeFailed,
    lookup: configuration.network.lookup,
    ufrag: ufrag,
    onCandidate: _emitCandidate,
    deferPassive: true,
    onRoute: _routeReady,
  );
  late final String ufrag, password;
  final _local = <IceCandidate>[];
  final _advertised = <(String, int, IceTcpType?)>{};
  bool _refreshing = false;
  IceGatheringState _gatheringState = IceGatheringState.initial;

  void _emitCandidate(IceCandidate c) {
    if (_stopped ||
        _advertised.length >= 64 ||
        !_advertised.add((c.address, c.port, c.tcpType))) {
      return;
    }
    if (!_local.any((local) => local.id == c.id)) {
      _local.add(c);
    }
    _agent._candidates.add(c);
  }

  void _routeReady(IceRoute route) {
    if (!_startedChecks || _stopped) return;
    if (_waitingForInterface.isNotEmpty && _canQueryMdns(route)) {
      for (final pending in _waitingForInterface) {
        unawaited(_resolve(pending));
      }
      _waitingForInterface.clear();
    }
    for (final remote in _remote.where((c) => !c.isMdns)) {
      _pairRemote(remote, only: route);
    }
    if (_state == IceConnectionState.checking && !configuration.lite) {
      scheduleMicrotask(_tick);
    }
  }

  Future<void> _refresh() async {
    if (_stopped || _refreshing || _local.length >= 64) return;
    _refreshing = true;
    try {
      final added = await _gatherer.gather(refresh: true);
      if (_stopped || added.isEmpty) return;
      for (final candidate in added) {
        if (_local.length >= 64) break;
        if (_local.any(
          (c) =>
              c.address == candidate.address &&
              c.port == candidate.port &&
              c.tcpType == candidate.tcpType,
        )) {
          continue;
        }
        _local.add(candidate);
        _emitCandidate(candidate);
      }
      for (final remote in _remote.where((c) => !c.isMdns)) {
        _pairRemote(remote);
      }
    } on Exception catch (error) {
      if (!_stopped) {
        _gatherer.problems.add('ICE refresh failed (${error.runtimeType})');
      }
    } on StateError {
      if (!_stopped) rethrow;
    } finally {
      _refreshing = false;
    }
  }

  int _sent = 0, _received = 0, _nominationSequence = 0;
  int _unvalidatedDatagrams = 0;
  int? _lastRemoteNomination;
  Timer? _renominationTimer, _monitor, _failed, _keepalive;
  bool _renominating = false;
  bool _remoteLite = false;
  bool get _bothLite => configuration.lite && _remoteLite;
  late int _tieBreaker = _newTieBreaker();
  late String _remoteUfrag;
  late String _remotePassword;
  final _remote = <IceCandidate>[];
  final _pairs = <_Pair>[];
  IceMdnsResolver? _mdns;
  final _waitingForInterface = <IceCandidate>[];
  _Pair? _selected;
  _Pair? _nominating;
  IceRole _role = IceRole.controlled;
  IceConnectionState _state = IceConnectionState.initial;
  Timer? _pacer;
  Timer? _deadline;
  Timer? _consentTimer;
  Timer? _expiry;
  Timer? _idle;
  Duration _lastConsent = Duration.zero;
  Duration _started = Duration.zero;
  Future<void>? _closing;
  int _consentResponses = 0;
  int _roleSwitches = 0;

  IceCandidatePair? get selectedPair =>
      _selected == null ? null : IceCandidatePair._(_selected!, _role);

  String _token(int size) =>
      base64.encode(List.generate(size, (_) => _random.nextInt(256)));
  int _newTieBreaker() =>
      (_random.nextInt(1 << 32) << 32) | _random.nextInt(1 << 32);

  bool get _stopped =>
      _state == IceConnectionState.closed ||
      _state == IceConnectionState.failed;

  void _transition(IceConnectionState next) {
    if (_state == next) return;
    _state = next;
    _agent._events.add(next);
  }

  Future<List<IceCandidate>> gather() async {
    if (_stopped || _gatheringState != IceGatheringState.initial) {
      throw StateError('ICE gathering already started or agent stopped');
    }
    _gatheringState = IceGatheringState.gathering;
    if (!_startedChecks) _transition(IceConnectionState.gathering);
    try {
      final candidates = await _gatherer.gather();
      if (_stopped) throw StateError('ICE agent closed during gathering');
      _local
        ..clear()
        ..addAll(candidates);
      for (final c in candidates) {
        _emitCandidate(c);
      }
      final interval = configuration.networkMonitorInterval;
      if (interval != null) {
        _monitor = Timer.periodic(interval, (_) => unawaited(_refresh()));
      } else {
        _gatheringState = IceGatheringState.complete;
        _agent._candidates.add(null);
      }
      if (!_startedChecks) _transition(IceConnectionState.ready);
      return candidates;
    } catch (error) {
      _fail(error);
      rethrow;
    }
  }

  /// Start the checklist independently of gathering. Pass remote credentials
  /// through trusted signaling. When the remote is ICE-lite use controlling.
  void start({
    required String remoteUfrag,
    required String remotePassword,
    required List<IceCandidate> candidates,
    required IceRole role,
    required bool remoteLite,
  }) {
    if (_stopped || _startedChecks) {
      throw StateError('ICE checks already started or agent stopped');
    }
    for (final candidate in candidates) {
      _checkCandidate(candidate, remoteUfrag);
    }
    if (!RegExp(r'^[a-zA-Z0-9+/]{4,256}$').hasMatch(remoteUfrag) ||
        !RegExp(r'^[a-zA-Z0-9+/]{22,256}$').hasMatch(remotePassword) ||
        candidates.length > 64) {
      throw const FormatException('Invalid remote ICE description');
    }
    _remoteUfrag = remoteUfrag;
    _remotePassword = remotePassword;
    if (configuration.lite && remoteLite && !configuration.allowLitePair) {
      throw StateError('Two lite agents require trusted host signaling');
    }
    _remoteLite = remoteLite;
    _credentials = (ufrag: remoteUfrag, password: remotePassword);
    _startedChecks = true;
    _early.clear();
    _role = _bothLite
        ? role
        : remoteLite
        ? IceRole.controlling
        : configuration.lite
        ? IceRole.controlled
        : role;
    _started = _clock.elapsed;
    _transition(IceConnectionState.checking);
    _deadline = Timer(
      configuration.connectionTimeout,
      () => _fail(TimeoutException('ICE nomination timed out')),
    );
    for (final candidate in candidates) {
      addRemoteCandidate(candidate);
    }
    _gatherer.activate();
    if (configuration.lite || _selected != null || _stopped) return;
    _pacer = Timer.periodic(configuration.checkInterval, (_) => _tick());
    scheduleMicrotask(_tick);
  }

  void _checkCandidate(IceCandidate candidate, String expectedUfrag) {
    if (candidate.component != 1) throw ArgumentError('Expected component 1');
    final ufrag = candidate.extensions['ufrag'];
    if (ufrag != null && ufrag != expectedUfrag) {
      throw const FormatException(
        'Candidate belongs to another ICE generation',
      );
    }
  }

  void addRemoteCandidate(IceCandidate remote) {
    if (!_startedChecks && !_stopped) {
      if (remote.component != 1) throw ArgumentError('Expected component 1');
      if (_early.length >= 64) throw StateError('Too many remote candidates');
      _early.add(remote);
      return;
    }
    if (_stopped ||
        (_state != IceConnectionState.checking && _selected == null)) {
      throw StateError('ICE checklist is not active');
    }
    _checkCandidate(remote, _remoteUfrag);
    if (remote.isMdns
        ? configuration.mdnsMode == IceMdnsMode.disabled
        : configuration.remoteIpFilter?.call(InternetAddress(remote.address)) ==
              false) {
      return;
    }
    final index = _remote.indexWhere(
      (c) =>
          c.address == remote.address &&
          c.port == remote.port &&
          c.tcpType == remote.tcpType,
    );
    if (index >= 0) {
      final previous = _remote[index];
      if (previous.type != IceCandidateType.prflx ||
          remote.type == IceCandidateType.prflx) {
        return;
      }
      // RFC 8838 section 11.4. Retarget existing pairs without changing
      // their order, outstanding checks, transport or earlier snapshots.
      _remote[index] = remote;
      for (final pair in _pairs) {
        if (pair.remote.type != IceCandidateType.prflx ||
            pair.address.address != remote.address ||
            pair.remote.port != remote.port ||
            pair.remote.tcpType != remote.tcpType) {
          continue;
        }
        pair.fixedPriority = pair.priority(_role);
        pair.remote = remote;
        if (_selected == pair) _agent._pairEvents.add(selectedPair!);
      }
      _pairRemote(remote);
      return;
    }
    if (_remote.length >= 64) throw StateError('Too many remote candidates');
    _remote.add(remote);
    if (remote.isMdns) {
      if (_gatherer.routes.any(_canQueryMdns)) {
        unawaited(_resolve(remote));
      } else {
        _waitingForInterface.add(remote);
      }
      return;
    }
    _pairRemote(remote);
  }

  bool _canQueryMdns(IceRoute route) =>
      !route.closed &&
      route.base.type == IceCandidateType.host &&
      !route.transport.address.isLoopback;

  Future<void> _resolve(IceCandidate candidate) async {
    final resolver = _mdns ??= IceMdnsResolver(
      bindAddresses: _gatherer.routes
          .where(_canQueryMdns)
          .map((r) => r.transport.address)
          .toSet(),
    );
    final addresses = await resolver.resolve(candidate.address);
    if (_stopped) return;
    for (final address in addresses) {
      if (configuration.remoteIpFilter?.call(address) == false) continue;
      // Never send a browser's locally resolved IP to a TURN server.
      _pairRemote(
        IceCandidate(
          id: candidate.id,
          foundation: candidate.foundation,
          address: address.address,
          port: candidate.port,
          priority: candidate.priority,
          tcpType: candidate.tcpType,
          type: IceCandidateType.host,
        ),
        fromMdns: true,
      );
    }
  }

  void _pairRemote(
    IceCandidate remote, {
    bool fromMdns = false,
    IceRoute? only,
  }) {
    final address = InternetAddress(remote.address);
    for (final route in only == null ? _gatherer.routes : [only]) {
      if (route.closed ||
          route.base.isTcp != remote.isTcp ||
          (remote.isTcp &&
              (remote.tcpType != IceTcpType.passive ||
                  route.base.tcpType != IceTcpType.active)) ||
          (fromMdns && !_canQueryMdns(route)) ||
          !route.accepts(address) ||
          (address == route.transport.address &&
              remote.port == route.transport.port) ||
          _pairs.any(
            (p) =>
                p.route == route &&
                p.address == address &&
                p.remote.port == remote.port,
          )) {
        continue;
      }
      final pair = _addPair(route, remote);
      if (pair == null ||
          configuration.lite ||
          _role != IceRole.controlled ||
          !pair.isHostPath) {
        continue;
      }
      // Browser host addresses can resolve after the first check tick or
      // even after relay selection stopped the pacer. Probe the direct
      // path promptly. Only an authenticated nomination can switch to it.
      final selected = _selected;
      if (selected?.usesRelay ?? fromMdns) {
        unawaited(_check(pair));
      }
    }
  }

  _Pair? _addPair(IceRoute route, IceCandidate remote) {
    final pair = _Pair(++_agent._pairSequence, route, remote);
    // Limit the checklist, retaining the highest priorities. Leave room
    // for a triggered check even with many remote addresses.
    if (_pairs.length >= 100) {
      final lowest = _pairs.reversed
          .where((p) => p.state == IcePairState.waiting && !p.triggered)
          .firstOrNull;
      if (lowest == null ||
          (remote.type != IceCandidateType.prflx &&
              lowest.priority(_role) >= pair.priority(_role))) {
        return null;
      }
      _pairs.remove(lowest);
    }
    _pairs.add(pair);
    _sortPairs();
    if (_bothLite) scheduleMicrotask(_selectLitePair);
    return pair;
  }

  // Pion liteSelector.ContactCandidates. Without a full agent, both roles
  // rely on the best host pair from authenticated signaling. Do not accept
  // an unadvertised source, including another port on the same IP.
  void _selectLitePair() {
    if (_stopped || !_bothLite) return;
    final best = _pairs
        .where(
          (pair) =>
              !pair.route.closed &&
              !pair.local.isTcp &&
              pair.local.type == IceCandidateType.host &&
              pair.remote.type == IceCandidateType.host &&
              pair.state != IcePairState.failed,
        )
        .firstOrNull;
    if (best == null || _selected == best) return;
    best.state = IcePairState.succeeded;
    best.validated = _clock.elapsed;
    _select(best);
  }

  void _sortPairs() =>
      _pairs.sort((a, b) => b.priority(_role).compareTo(a.priority(_role)));

  void _receive(
    IceRoute route,
    Uint8List data,
    InternetAddress address,
    int port,
  ) {
    if (_stopped || data.isEmpty || !route.accepts(address) || port == 0) {
      return;
    }
    if (data.length >= 20 &&
        data[0] < 4 &&
        ByteData.sublistView(data).getUint32(4) == 0x2112a442) {
      try {
        final message = StunMessage.decode(data);
        if (!message.isBindingRequest) {
          route.client.receive(message, address, port);
        } else if (!_bothLite &&
            (_state == IceConnectionState.checking || _selected != null)) {
          if (configuration.remoteIpFilter?.call(address) != false) {
            _handleCheck(route, message, address, port);
          }
        }
      } on FormatException {
        // Unauthenticated malformed traffic cannot end an ICE session.
      } on SocketException {
        // A failed check on one destination does not invalidate others.
      }
      return;
    }
    final selected = _selected;
    if (selected == null || !_hasConsent()) return;
    // A peer can explicitly write to a different validated pair. Never
    // treat a mere SDP address as authorization for application traffic.
    final incoming =
        selected.route == route &&
            selected.address == address &&
            selected.remote.port == port
        ? selected
        : _pairs
              .where(
                (p) =>
                    p.route == route &&
                    p.address == address &&
                    p.remote.port == port &&
                    p.state == IcePairState.succeeded &&
                    _fresh(p),
              )
              .firstOrNull;
    if (incoming == null) {
      _unvalidatedDatagrams++;
      return;
    }
    try {
      incoming.lastPacketReceived = DateTime.now();
      incoming.packetsReceived++;
      incoming.bytesReceived += data.length;
      _received += data.length;
      if (incoming == selected) _markActive();
      final callback = _agent.onDatagram;
      if (callback == null) {
        connection._push(data, incoming);
      } else {
        callback(data);
      }
    } catch (error) {
      _fail(error);
    }
  }

  void send(Uint8List bytes) {
    final pair = _selected;
    if (pair == null || pair.route.closed || _stopped || !_hasConsent()) {
      throw StateError('No nominated ICE pair with consent');
    }
    _write(pair, bytes);
  }

  void _write(_Pair pair, Uint8List bytes) {
    if (StunMessage.isMessage(bytes)) {
      throw ArgumentError('ICE reserves STUN for control traffic');
    }
    if (bytes.isEmpty || bytes.length > 65507) {
      throw ArgumentError('Invalid ICE payload size');
    }
    pair.route.transport.send(bytes, pair.address, pair.remote.port);
    pair.bytesSent += bytes.length;
    pair.lastPacketSent = DateTime.now();
    pair.packetsSent++;
    _sent += bytes.length;
  }

  void _routeFailed(IceRoute route, Object error) {
    if (_stopped) return;
    for (final pair in _pairs.where((p) => p.route == route)) {
      pair.cancel();
      pair.state = IcePairState.failed;
      if (_nominating == pair) _nominating = null;
    }
    if (_selected?.route != route) return;
    final canRecover =
        configuration.renomination &&
        (_role == IceRole.controlled ||
            configuration.automaticRenominationInterval != null) &&
        _gatherer.routes.any((r) => !r.closed);
    if (!canRecover) {
      _fail(error);
      return;
    }
    // Keep the old consent expiry as the upper bound on failover. Closed
    // transports cannot carry data. Only a new signed nomination resumes it.
    _keepalive?.cancel();
    _idle?.cancel();
    _consentTimer?.cancel();
    _transition(IceConnectionState.disconnected);
    if (_bothLite) {
      _selectLitePair();
    } else if (_role == IceRole.controlling) {
      _evaluateAlternatives();
    }
  }

  void _fail(Object error) {
    if (_stopped) return;
    _transition(IceConnectionState.failed);
    _selected = null;
    unawaited(_release(error));
    _pairs.clear();
    _local.clear();
    _remote.clear();
    _agent.onError?.call(error);
  }

  Future<void> close({bool restarting = false}) {
    if (restarting) {
      _state = IceConnectionState.closed;
      return _release(StateError('ICE agent restarted'));
    }
    _transition(IceConnectionState.closed);
    return _release(StateError('ICE agent closed'));
  }

  Future<void> _release(Object error) {
    connection._stop(error);
    for (final pair in _pairs) {
      pair.cancel();
    }
    _deadline?.cancel();
    _pacer?.cancel();
    _expiry?.cancel();
    _idle?.cancel();
    _consentTimer?.cancel();
    _renominationTimer?.cancel();
    _monitor?.cancel();
    _failed?.cancel();
    _keepalive?.cancel();
    if (!_connected.isCompleted) _connected.completeError(error);
    return _closing ??= _closeTransports();
  }

  Future<void> _closeTransports() async {
    await Future.wait([_gatherer.close(), if (_mdns != null) _mdns!.close()]);
  }
}
