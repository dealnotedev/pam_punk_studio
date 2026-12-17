// Portions ported from pion/ice v4.4.10.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../stun/message.dart';
import 'candidate.dart';
import 'configuration.dart';
import 'gather.dart';
import 'mdns.dart';

part 'checks.dart';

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

/// A snapshot of a checked route. The local address can be mapped by NAT,
/// while the socket stays bound to the original host candidate.
final class IceCandidatePair {
  IceCandidatePair._(_Pair pair, IceRole role)
    : local = pair.local,
      remote = pair.remote,
      state = pair.state,
      priority = pair.priority(role),
      roundTripTime = pair.rtt,
      requestsSent = pair.requests,
      responsesReceived = pair.responses;
  final IceCandidate local;
  final IceCandidate remote;
  final IcePairState state;
  final int priority;
  final Duration? roundTripTime;
  final int requestsSent;
  final int responsesReceived;
}

final class _Pair {
  _Pair(this.route, this.remote)
    : local = route.base,
      address = InternetAddress(remote.address);
  final IceRoute route;
  final IceCandidate remote;
  final InternetAddress address;
  IceCandidate local;
  IcePairState state = IcePairState.waiting;
  bool remoteNominated = false;
  bool triggered = false;
  Duration? rtt;
  int requests = 0;
  int responses = 0;
  Uint8List? transaction;

  int priority(IceRole role) => IceCandidate.pairPriority(
    local.priority,
    remote.priority,
    controlling: role == IceRole.controlling,
  );

  void cancel() {
    final id = transaction;
    transaction = null;
    if (id != null) route.client.cancel(id);
  }
}

/// Single-component full ICE for a UDP transport. Browser-masked addresses
/// are learned from mDNS or authenticated checks, never from unicast DNS.
final class IceAgent {
  IceAgent({
    WebRtcConfiguration? configuration,
    required this.onDatagram,
    this.onError,
  }) : configuration = configuration ?? WebRtcConfiguration();

  final WebRtcConfiguration configuration;
  final void Function(Uint8List) onDatagram;
  final void Function(Object)? onError;
  final _events = StreamController<IceConnectionState>.broadcast();
  late _IceGeneration _current = _IceGeneration(this);

  String get ufrag => _current.ufrag;
  String get password => _current.password;
  IceConnectionState get state => _current._state;
  Stream<IceConnectionState> get states => _events.stream;
  IceRole get role => _current._role;
  Future<IceCandidatePair> get connected => _current._connected.future;
  IceCandidatePair? get selectedPair => _current.selectedPair;
  List<IceCandidatePair> get checklist => [
    for (final pair in _current._pairs) IceCandidatePair._(pair, role),
  ];
  List<String> get gatheringErrors =>
      List.unmodifiable(_current._gatherer.problems);
  int get stunResponses => _current._gatherer.stunResponses;
  int get consentResponses => _current._consentResponses;
  int get roleSwitches => _current._roleSwitches;

  Future<List<IceCandidate>> gather() => _current.gather();

  /// Supply authenticated signaling data after gathering. Use controlling
  /// against a remote ICE-lite endpoint. More candidates can arrive later.
  void start({
    required String remoteUfrag,
    required String remotePassword,
    required List<IceCandidate> candidates,
    IceRole role = IceRole.controlled,
  }) => _current.start(
    remoteUfrag: remoteUfrag,
    remotePassword: remotePassword,
    candidates: candidates,
    role: role,
  );

  void addRemoteCandidate(IceCandidate candidate) =>
      _current.addRemoteCandidate(candidate);
  void send(Uint8List bytes) => _current.send(bytes);

  /// Stop the old transport and gather with fresh local credentials.
  /// Exchange the new credentials, call [start] and await [connected] again.
  /// The previous pair is unavailable as soon as restart begins.
  Future<List<IceCandidate>> restart() async {
    if (state == IceConnectionState.closed) {
      throw StateError('ICE agent closed');
    }
    final old = _current;
    _current = _IceGeneration(this);
    final cleanup = old.close(restarting: true);
    try {
      return await _current.gather();
    } finally {
      await cleanup;
    }
  }

  Future<void> close() {
    final closing = _current.close();
    unawaited(_events.close());
    return closing;
  }
}

// Keep transactions, timers, callbacks and credentials in their own
// generation. A late response can never nominate a pair after a restart.
final class _IceGeneration {
  _IceGeneration(this._agent) {
    _connected.future.ignore();
  }

  final IceAgent _agent;
  WebRtcConfiguration get configuration => _agent.configuration;
  final _random = Random.secure();
  final _clock = Stopwatch()..start();
  final _connected = Completer<IceCandidatePair>();
  late final _gatherer = IceGatherer(configuration, _receive, _routeFailed);
  late final String ufrag = _token(12);
  late final String password = _token(24);
  late int _tieBreaker = _newTieBreaker();
  late String _remoteUfrag;
  late String _remotePassword;
  final _remote = <IceCandidate>[];
  final _pairs = <_Pair>[];
  IceMdnsResolver? _mdns;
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
    if (_state != IceConnectionState.initial) {
      throw StateError('ICE gathering already started');
    }
    _transition(IceConnectionState.gathering);
    try {
      final candidates = await _gatherer.gather();
      if (_stopped) throw StateError('ICE agent closed during gathering');
      _transition(IceConnectionState.ready);
      return candidates;
    } catch (error) {
      _fail(error);
      rethrow;
    }
  }

  /// Start the checklist after gathering. Pass the other agent's credentials
  /// through trusted signaling. When the remote is ICE-lite use controlling.
  void start({
    required String remoteUfrag,
    required String remotePassword,
    required List<IceCandidate> candidates,
    required IceRole role,
  }) {
    if (_state != IceConnectionState.ready) {
      throw StateError('ICE agent is not ready');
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
    _role = role;
    _started = _clock.elapsed;
    _transition(IceConnectionState.checking);
    _deadline = Timer(
      configuration.connectionTimeout,
      () => _fail(TimeoutException('ICE nomination timed out')),
    );
    for (final candidate in candidates) {
      addRemoteCandidate(candidate);
    }
    // Contact the best remaining pair on each tick instead of sending a
    // burst to every combination of local and remote interfaces.
    _pacer = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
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
    if (_state != IceConnectionState.checking) {
      throw StateError('ICE checklist is not active');
    }
    _checkCandidate(remote, _remoteUfrag);
    if (_remote.any(
      (c) => c.address == remote.address && c.port == remote.port,
    )) {
      return;
    }
    if (_remote.length >= 64) throw StateError('Too many remote candidates');
    _remote.add(remote);
    if (remote.isMdns) {
      if (_gatherer.routes.any(_canQueryMdns)) {
        unawaited(_resolve(remote));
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
    final resolver = _mdns ??= IceMdnsResolver();
    final addresses = await resolver.resolve(candidate.address);
    if (_state != IceConnectionState.checking) return;
    for (final address in addresses) {
      // Never send a browser's locally resolved IP to a TURN server.
      _pairRemote(
        IceCandidate(
          foundation: candidate.foundation,
          address: address.address,
          port: candidate.port,
          priority: candidate.priority,
          type: IceCandidateType.host,
        ),
        fromMdns: true,
      );
    }
  }

  void _pairRemote(IceCandidate remote, {bool fromMdns = false}) {
    final address = InternetAddress(remote.address);
    for (final route in _gatherer.routes) {
      if (route.closed ||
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
      _addPair(route, remote);
    }
  }

  _Pair? _addPair(IceRoute route, IceCandidate remote) {
    final pair = _Pair(route, remote);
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
    return pair;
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
        } else if (_state == IceConnectionState.checking || _selected != null) {
          _handleCheck(route, message, address, port);
        }
      } on FormatException {
        // Unauthenticated malformed traffic cannot end an ICE session.
      } on SocketException {
        // A failed check on one destination does not invalidate others.
      }
      return;
    }
    final selected = _selected;
    if (selected == null ||
        selected.route != route ||
        selected.address != address ||
        selected.remote.port != port ||
        !_hasConsent()) {
      return;
    }
    try {
      _agent.onDatagram(data);
    } catch (error) {
      _fail(error);
    }
  }

  void send(Uint8List bytes) {
    final pair = _selected;
    if (pair == null || _stopped || !_hasConsent()) {
      throw StateError('No nominated ICE pair with consent');
    }
    pair.route.transport.send(bytes, pair.address, pair.remote.port);
  }

  void _routeFailed(IceRoute route, Object error) {
    if (_selected?.route == route) {
      _fail(error);
    } else {
      for (final pair in _pairs.where((p) => p.route == route)) {
        pair.cancel();
        pair.state = IcePairState.failed;
        if (_nominating == pair) _nominating = null;
      }
    }
  }

  void _fail(Object error) {
    if (_stopped) return;
    _transition(IceConnectionState.failed);
    unawaited(_release(error));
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
    _deadline?.cancel();
    _pacer?.cancel();
    _expiry?.cancel();
    _idle?.cancel();
    _consentTimer?.cancel();
    if (!_connected.isCompleted) _connected.completeError(error);
    return _closing ??= _closeTransports();
  }

  Future<void> _closeTransports() async {
    await Future.wait([_gatherer.close(), if (_mdns != null) _mdns!.close()]);
  }
}
