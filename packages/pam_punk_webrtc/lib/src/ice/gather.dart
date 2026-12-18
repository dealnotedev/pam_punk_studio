// Portions ported from pion/ice v4.4.10.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../stun/client.dart';
import '../stun/message.dart';
import '../stun/uri.dart';
import 'candidate.dart';
import 'configuration.dart';
import 'mdns.dart';
import 'tcp.dart';
import 'transport.dart';
import 'turn.dart';
import 'udp_mux.dart';

/// One base transport can produce a host and several mapped addresses.
/// Checks for those candidates share the same socket and transaction table.
final class IceRoute {
  IceRoute(this.transport, this.base)
    : client = StunClient(send: transport.send);

  final IceTransport transport;
  final IceCandidate base;
  final StunClient client;
  final mapped = <IceCandidate>[];
  bool closed = false;

  bool accepts(InternetAddress address) =>
      address.type == transport.address.type && acceptsMapping(address);

  // A peer behind an address translator can see our IPv4 socket as IPv6.
  // This address is metadata from a signed reply, never a send destination.
  bool acceptsMapping(InternetAddress address) =>
      address.isLoopback == transport.address.isLoopback &&
      isIceAddress(address);

  IceCandidate validLocal(InternetAddress address, int port) {
    if (transport.address == address && transport.port == port) return base;
    for (final candidate in mapped) {
      if (candidate.address == address.address && candidate.port == port) {
        return candidate;
      }
    }
    return IceCandidate(
      foundation: IceCandidate.foundationFor(
        IceCandidateType.prflx,
        address.address,
        tcpType: base.tcpType,
      ),
      type: IceCandidateType.prflx,
      address: address.address,
      port: port,
      priority: base.peerReflexivePriority,
      tcpType: base.tcpType,
      tcpPriorityOffset: base.tcpPriorityOffset,
      relatedAddress: base.address,
      relatedPort: base.port,
    );
  }

  Future<void> close() {
    closed = true;
    // A transport can disappear with STUN discovery still in flight. Treat
    // those requests as a socket failure local to this route.
    client.close(error: const SocketException.closed());
    return transport.close();
  }
}

typedef IcePacketHandler = void Function(
  IceRoute route,
  Uint8List data,
  InternetAddress address,
  int port,
);

final class IceGatherer {
  IceGatherer(
    this.config,
    this.onPacket,
    this.onFailure, {
    this.lookup = InternetAddress.lookup,
    this.ufrag = '',
    this.onCandidate,
    this.onRoute,
    this._deferPassive = false,
  });

  bool _deferPassive;
  final void Function(IceRoute)? onRoute;

  /// Drain a TCP mux's first-check buffer only when remote credentials and
  /// the role are known. Registration may synchronously deliver a request.
  void activate() {
    if (!_deferPassive || _closed) return;
    _deferPassive = false;
    for (final route in routes.toList()) {
      if (!route.closed && route.base.tcpType == IceTcpType.passive) {
        _listen(route);
      }
    }
  }

  WebRtcConfiguration config;
  final IcePacketHandler onPacket;
  final void Function(IceRoute, Object) onFailure;
  final Future<List<InternetAddress>> Function(String) lookup;
  final routes = <IceRoute>[];
  final problems = <String>[];
  int stunResponses = 0;
  bool _closed = false;
  final _cancelled = Completer<void>();
  final _serverClock = Stopwatch();
  Duration get _remaining => config.gatherTimeout - _serverClock.elapsed;

  /// One interface must be usable even if a different adapter cannot bind
  /// or an optional STUN server times out.
  Future<List<IceCandidate>> gather({bool refresh = false}) async {
    final firstRoute = refresh ? routes.length : 0;
    final needInterfaces =
        config.bindAddresses.isEmpty ||
        config.interfaceFilter != null ||
        config.addressRewriteRules.any((r) => r.interfaceName != null);
    final names = <InternetAddress, String>{};
    if (needInterfaces) {
      final interfaces = await config.network.interfaces();
      for (final entry in interfaces.entries) {
        if (config.interfaceFilter?.call(entry.value) != false) {
          names[entry.key] = entry.value;
        }
      }
    }
    final addresses =
        (config.bindAddresses.isNotEmpty ? config.bindAddresses : names.keys)
            .where(
              (ip) =>
                  isIceAddress(ip) &&
                  (config.ipFilter?.call(ip) ?? true) &&
                  (config.interfaceFilter == null || names.containsKey(ip)) &&
                  (config.bindAddresses.isNotEmpty ||
                      config.includeLoopback ||
                      !ip.isLoopback),
            )
            .where((ip) => !_seenAddresses.contains(ip))
            .take(32 - _seenAddresses.length)
            .toList();
    if (refresh && addresses.isEmpty) return const [];
    _seenAddresses.addAll(addresses);
    _interfaces.addAll(names);
    if (addresses.isEmpty && routes.isEmpty) {
      throw const SocketException('No usable ICE interfaces');
    }
    if (_closed) throw StateError('ICE gathering closed');
    final types = config.candidateTypes;
    if (types.contains(IceCandidateType.host) ||
        types.contains(IceCandidateType.srflx)) {
      await Future.wait([
        for (final (i, ip) in addresses.indexed) ...[
          if (config.networkTypes.contains(IceNetworkType.forAddress(ip)))
            _guard('UDP host', () async {
              if (config.udpMuxes.isNotEmpty) {
                for (final mux in config.udpMuxes.where(
                  (m) => m.supports(ip),
                )) {
                  await _register(
                    mux.attach(ufrag, address: ip),
                    IceCandidateType.host,
                    i,
                  );
                }
              } else {
                await _register(await _bindUdp(ip), IceCandidateType.host, i);
              }
            }),
          if (types.contains(IceCandidateType.host) &&
              config.networkTypes.contains(
                IceNetworkType.forAddress(ip, tcp: true),
              )) ...[
            if (!config.lite &&
                !config.disableActiveTcp &&
                config.tcpType != IceTcpType.passive)
              _register(
                TcpTransport.active(
                  ip,
                  timeout: config.connectionTimeout,
                  cancelled: _cancelled.future,
                ),
                IceCandidateType.host,
                i,
              ),
            if (config.advertiseTcp && config.tcpType != IceTcpType.active)
              _guard('TCP host', () async {
                if (config.tcpMuxes.isNotEmpty) {
                  for (final mux in config.tcpMuxes.where(
                    (m) => m.supports(ip),
                  )) {
                    await _register(
                      mux.attach(ufrag, address: ip),
                      IceCandidateType.host,
                      i,
                    );
                  }
                } else {
                  await _register(
                    await TcpTransport.bind(
                      ip,
                      timeout: config.connectionTimeout,
                      cancelled: _cancelled.future,
                    ),
                    IceCandidateType.host,
                    i,
                  );
                }
              }),
          ],
        ],
      ]);
    }
    if (_closed) throw StateError('ICE gathering closed');
    _serverClock
      ..reset()
      ..start();
    await Future.wait([
      for (final server in config.iceServers)
        for (final url in server.urls)
          if (url.scheme == 'stun'
              ? types.contains(IceCandidateType.srflx)
              : types.contains(IceCandidateType.relay))
            _guard('ICE server', () => _gatherServer(server, url, addresses)),
    ]);
    _serverClock.stop();
    if (_closed) throw StateError('ICE gathering closed');
    final active = routes.skip(firstRoute).where((r) => !r.closed);
    if (config.mdnsMode == IceMdnsMode.queryAndGather) {
      final hosts = active
          .where((r) => r.base.type == IceCandidateType.host)
          .map((r) => r.transport.address)
          .toSet();
      if (hosts.isNotEmpty) {
        final publisher = await IceMdnsPublisher.bind(
          hosts,
          hostname: config.mdnsHostName,
          cancelled: _cancelled.future,
        );
        if (_closed) {
          await publisher.close();
          throw StateError('ICE gathering closed');
        }
        _publisher = publisher;
        _publishers.add(publisher);
      }
    }
    final advertised = <IceCandidate>[];
    for (final route in active) {
      if (route.base.isTcp && !config.advertiseTcp) continue;
      final candidates = _applyRules(route);
      for (final candidate in candidates) {
        if (!types.contains(candidate.type)) continue;
        advertised.add(_signal(route, candidate));
      }
    }
    int byPriority(IceCandidate a, IceCandidate b) =>
        b.priority.compareTo(a.priority);
    advertised.sort(byPriority);
    final seen = <(String, int, IceTcpType?)>{};
    final candidates = <IceCandidate>[];
    // Preserve available relay paths when the SDP candidate budget is tight.
    for (final candidate in [
      ...advertised.where((c) => c.type == IceCandidateType.relay),
      ...advertised,
    ]) {
      if (seen.add((candidate.address, candidate.port, candidate.tcpType))) {
        candidates.add(candidate);
        if (candidates.length == 64) break;
      }
    }
    if (candidates.isEmpty) {
      throw SocketException('No usable ICE candidates. ${problems.join(', ')}');
    }
    candidates.sort(byPriority);
    return List.unmodifiable(candidates);
  }

  final _interfaces = <InternetAddress, String>{};
  final String ufrag;
  final void Function(IceCandidate)? onCandidate;
  final _seenAddresses = <InternetAddress>{};
  final _publishers = <IceMdnsPublisher>[];
  IceMdnsPublisher? _publisher;

  Future<IceTransport> _bindUdp(InternetAddress ip) async {
    if (config.portMin == 0) return config.network.bindUdp(ip, 0);
    final count = config.portMax - config.portMin + 1;
    final start = Random.secure().nextInt(count);
    for (var i = 0; i < count && !_closed; i++) {
      try {
        return await config.network.bindUdp(
          ip,
          config.portMin + (start + i) % count,
        );
      } on SocketException {
        if (i == count - 1) rethrow;
      }
    }
    throw const SocketException('ICE port allocation cancelled');
  }

  List<IceCandidate> _applyRules(IceRoute route) {
    final original = route.base;
    final output = [original, ...route.mapped];
    final chosen = <IceCandidateType, IceAddressRewriteRule>{};
    final ip = route.transport.address;
    final iface = _interfaces[ip];
    for (final rule in config.addressRewriteRules) {
      if (!config.candidateTypes.contains(rule.type) ||
          (rule.type == IceCandidateType.relay) !=
              (original.type == IceCandidateType.relay) ||
          (original.isTcp && rule.type != IceCandidateType.host)) {
        continue;
      }
      if (!rule.matches(ip, iface, original) ||
          !rule.external.any((addr) => addr.type == ip.type)) {
        continue;
      }
      final previous = chosen[rule.type];
      if (previous == null ||
          rule.specificity(iface) > previous.specificity(iface)) {
        chosen[rule.type] = rule;
      }
    }
    for (final rule in chosen.values) {
      final external = rule.external.where((addr) => addr.type == ip.type);
      if (rule.mode == IceAddressRewriteMode.replace) {
        output.removeWhere((c) => c.type == rule.type);
      }
      for (final addr in external) {
        final alias = IceCandidate(
          type: rule.type,
          relayProtocol: original.relayProtocol,
          address: addr.address,
          port: rule.newPort == 0 ? original.port : rule.newPort,
          tcpType: original.tcpType,
          tcpPriorityOffset: config.tcpPriorityOffset,
          foundation: IceCandidate.foundationFor(
            rule.type,
            addr.address,
            tcpType: original.tcpType,
          ),
          priority: rule.type == original.type
              ? original.priority
              : IceCandidate.priorityFor(
                  rule.type,
                  localPreference: (original.priority >> 8) & 0xffff,
                ),
          relatedAddress: rule.type == IceCandidateType.host
              ? null
              : original.address,
          relatedPort: rule.type == IceCandidateType.host
              ? null
              : original.port,
        );
        route.mapped.add(alias);
        output.add(alias);
      }
    }
    return output;
  }

  IceCandidate _signal(IceRoute route, IceCandidate c) {
    final host = c.type == IceCandidateType.host;
    final mask = _publisher != null;
    // Pion hides the base endpoint by default, even when separate host
    // candidates are present. RFC 8839 uses the discard port, not port 0.
    final hideRelated =
        !host &&
        (mask ||
            !config.revealRelatedAddresses ||
            config.iceTransportPolicy == IceTransportPolicy.relay);
    if (!mask && !hideRelated) return c;
    final address = mask && host
        ? _publisher!.nameFor(route.transport.address)
        : c.address;
    return IceCandidate(
      id: c.id,
      relayProtocol: c.relayProtocol,
      type: c.type,
      address: address,
      port: c.port,
      priority: c.priority,
      tcpType: c.tcpType,
      tcpPriorityOffset: c.tcpPriorityOffset,
      extensions: c.extensions,
      foundation: mask && host
          ? IceCandidate.foundationFor(c.type, address, tcpType: c.tcpType)
          : c.foundation,
      relatedAddress: hideRelated
          ? (c.address.contains(':') ? '::' : '0.0.0.0')
          : c.relatedAddress,
      relatedPort: hideRelated ? 9 : c.relatedPort,
    );
  }

  /// A live virtual route joins the same checklist as a newly bound socket.
  Future<void> addVirtualCandidate(
    IceCandidate candidate,
    IceTransport transport,
  ) async {
    if (_closed ||
        routes.any(
          (r) =>
              !r.closed &&
              (identical(r.transport, transport) ||
                  (r.base.address == candidate.address &&
                      r.base.port == candidate.port &&
                      r.base.tcpType == candidate.tcpType)),
        ) ||
        candidate.component != 1 ||
        candidate.isMdns ||
        candidate.port != transport.port ||
        InternetAddress(candidate.address) != transport.address ||
        !config.candidateTypes.contains(candidate.type) ||
        !config.networkTypes.contains(
          IceNetworkType.forAddress(transport.address, tcp: candidate.isTcp),
        ) ||
        config.ipFilter?.call(transport.address) == false) {
      throw ArgumentError('Incompatible virtual ICE candidate');
    }
    await _register(transport, candidate.type, 0, candidateOverride: candidate);
  }

  Future<void> _gatherServer(
    IceServer server,
    StunUri url,
    List<InternetAddress> addresses,
  ) async {
    final numeric = InternetAddress.tryParse(url.host);
    final resolved = numeric != null
        ? [numeric]
        : await Future.any([
            lookup(url.host),
            _cancelled.future.then((_) => <InternetAddress>[]),
          ]).timeout(_remaining);
    if (_closed) return;
    final endpoints = resolved.where(isIceAddress).toSet();
    if (endpoints.isEmpty) throw const SocketException('No unicast address');
    if (url.scheme == 'stun') {
      await Future.wait([
        for (final route in routes.where(
          (r) =>
              !r.closed &&
              r.base.type == IceCandidateType.host &&
              !r.base.isTcp &&
              addresses.contains(r.transport.address),
        ))
          for (final endpoint in endpoints.where(route.accepts).take(4))
            _guard('STUN binding', () => _discover(route, endpoint, url.port)),
      ]);
      return;
    }
    // Each address family has independent permissions, routes and allocation.
    final attempts = <Future<void>>[];
    for (final family in [InternetAddressType.IPv4, InternetAddressType.IPv6]) {
      final locals = addresses
          .where(
            (a) =>
                a.type == family &&
                config.networkTypes.contains(IceNetworkType.forAddress(a)) &&
                config.turnTransportProtocols.contains(
                  IceNetworkType.forAddress(a, tcp: url.transport == 'tcp'),
                ),
          )
          .toList();
      final targets = endpoints
          .where(
            (e) =>
                e.type == family &&
                locals.any((a) => a.isLoopback == e.isLoopback),
          )
          .take(4)
          .toList();
      if (targets.isEmpty) continue;
      attempts.add(
        _guard(
          'TURN allocation',
          () => _allocateRelay(server, url, locals, targets),
        ),
      );
    }
    if (attempts.isEmpty) {
      throw const SocketException('No compatible TURN route');
    }
    await Future.wait(attempts);
  }

  Future<void> _allocateRelay(
    IceServer server,
    StunUri url,
    List<InternetAddress> locals,
    List<InternetAddress> targets,
  ) async {
    // Rotate DNS results across interfaces so that a blackholed VPN or
    // unreachable first DNS result cannot monopolize the gathering window.
    final paths = <(InternetAddress, InternetAddress)>[];
    for (var pass = 0; pass < targets.length; pass++) {
      for (final (i, local) in locals.indexed) {
        final target = targets[(i + pass) % targets.length];
        if (local.isLoopback == target.isLoopback) paths.add((local, target));
      }
    }
    final stop = Completer<void>();
    void cancel() {
      if (!stop.isCompleted) stop.complete();
    }

    unawaited(_cancelled.future.then((_) => cancel()));
    var next = 0;
    var allocated = false;
    Exception? lastError;

    // Two concurrent sockets per family, at most 32 attempts. Reassign
    // unused time after immediate failures such as a rejected local bind.
    final count = paths.length.clamp(0, 32);
    Future<void> worker() async {
      while (!stop.isCompleted && !_closed && next < count) {
        final remaining = _remaining;
        if (remaining <= Duration.zero) return;
        final rounds = (count - next + 1) ~/ 2;
        final (local, target) = paths[next++];
        final expired = Completer<void>();
        final timer = Timer(remaining ~/ rounds, expired.complete);
        try {
          final relay = await TurnTransport.allocate(
            bindAddress: local,
            server: target,
            serverPort: url.port,
            url: url,
            context: server.securityContext,
            dtlsDialer: server.dtlsDialer,
            proxyDialer: server.proxyDialer,
            username: server.username!,
            password: server.credential!,
            timeout: config.gatherTimeout,
            cancelled: Future.any([stop.future, expired.future]),
          );
          if (stop.isCompleted || _closed) {
            await relay.close();
            return;
          }
          allocated = true;
          cancel();
          await _register(
            relay,
            IceCandidateType.relay,
            routes.where((r) => r.base.type == IceCandidateType.relay).length,
            relayProtocol: url.isSecure
                ? (url.transport == 'udp' ? 'dtls' : 'tls')
                : url.transport,
          );
        } on Exception catch (error) {
          lastError = error;
        } finally {
          timer.cancel();
        }
      }
    }

    // Give a responsive first path a head start to avoid creating and
    // immediately discarding a second allocation on the same server.
    final first = worker();
    if (count > 1) {
      final delay = (_remaining.inMilliseconds ~/ (count * 2)).clamp(0, 100);
      final ready = Completer<void>();
      final timer = Timer(Duration(milliseconds: delay), ready.complete);
      await Future.any([first, stop.future, ready.future]);
      timer.cancel();
    }
    await Future.wait([first, worker()]);
    cancel();
    if (!allocated && !_closed) {
      throw lastError ?? TimeoutException('TURN gathering timed out');
    }
  }

  Future<void> _guard(String name, Future<void> Function() work) async {
    try {
      await work();
    } on Exception catch (error) {
      // Credentials and local IPs must not be accidentally logged.
      problems.add('$name failed (${error.runtimeType})');
    }
  }

  Future<void> _register(
    IceTransport transport,
    IceCandidateType type,
    int index, {
    String? relayProtocol,
    IceCandidate? candidateOverride,
  }) async {
    if (_closed) {
      await transport.close();
      return;
    }
    final ip = transport.address.address;
    final tcp = transport is TcpTransport ? transport.tcpType : null;
    final preference = IceCandidate.localPreferenceFor(
      transport.address,
      step: index,
      relayProtocol: relayProtocol,
    );
    final mapped =
        config.revealRelatedAddresses &&
            transport is TurnTransport &&
            config.iceTransportPolicy != IceTransportPolicy.relay
        ? transport.mapped
        : null;
    final candidate =
        candidateOverride ??
        IceCandidate(
          foundation: IceCandidate.foundationFor(type, ip, tcpType: tcp),
          relayProtocol: relayProtocol,
          tcpType: tcp,
          tcpPriorityOffset: config.tcpPriorityOffset,
          address: ip,
          port: transport.port,
          priority: IceCandidate.priorityFor(
            type,
            localPreference: preference,
            tcpType: tcp,
            tcpPriorityOffset: config.tcpPriorityOffset,
          ),
          type: type,
          // Related relay addresses are opt-in and never exposed in relay-only mode.
          relatedAddress: type == IceCandidateType.relay
              ? mapped?.address.address ??
                    (transport.address.type == InternetAddressType.IPv4
                        ? '0.0.0.0'
                        : '::')
              : null,
          relatedPort: type == IceCandidateType.relay
              ? mapped?.port ?? 9
              : null,
        );
    final route = IceRoute(transport, candidate);
    routes.add(route);
    if (onCandidate != null &&
        config.mdnsMode != IceMdnsMode.queryAndGather &&
        config.addressRewriteRules.isEmpty &&
        (!candidate.isTcp || config.advertiseTcp) &&
        config.candidateTypes.contains(candidate.type)) {
      onCandidate!(_signal(route, candidate));
    }
    if (!_deferPassive || candidate.tcpType != IceTcpType.passive) {
      _listen(route);
    }
    if (!_closed && !route.closed) onRoute?.call(route);
  }

  void _listen(IceRoute route) {
    route.transport.listen(
      (data, address, port) {
        if (!_closed && !route.closed) onPacket(route, data, address, port);
      },
      (error) {
        if (_closed || route.closed) return;
        unawaited(route.close());
        onFailure(route, error);
      },
    );
  }

  Future<void> _discover(
    IceRoute route,
    InternetAddress server,
    int port,
  ) async {
    final timeout = _remaining;
    if (timeout <= Duration.zero) {
      throw TimeoutException('STUN gathering timed out');
    }
    final StunAddress? mapped;
    if (route.transport case final MuxRoute mux) {
      mapped = await mux.getXorMappedAddress(
        server,
        port,
        timeout: timeout,
        cancelled: _cancelled.future,
      );
    } else {
      final reply = await route.client.transact(
        StunMessage.bindingRequest(),
        server,
        port,
        timeout: timeout,
      );
      if (!reply.isBindingSuccess ||
          reply.unknownRequiredAttributes.isNotEmpty) {
        throw const FormatException('STUN discovery failed');
      }
      mapped = reply.xorMappedAddress ?? reply.mappedAddress;
    }
    if (mapped == null || !route.accepts(mapped.address) || mapped.port == 0) {
      throw const FormatException('Invalid reflexive address');
    }
    stunResponses++;
    if (route.transport.address == mapped.address &&
        route.transport.port == mapped.port) {
      return;
    }
    route.mapped.add(
      IceCandidate(
        foundation: IceCandidate.foundationFor(
          IceCandidateType.srflx,
          mapped.address.address,
        ),
        address: mapped.address.address,
        port: mapped.port,
        type: IceCandidateType.srflx,
        priority: IceCandidate.priorityFor(
          IceCandidateType.srflx,
          localPreference: (route.base.priority >> 8) & 0xffff,
        ),
        relatedAddress: route.base.address,
        relatedPort: route.base.port,
      ),
    );
    if (config.mdnsMode != IceMdnsMode.queryAndGather &&
        config.addressRewriteRules.isEmpty) {
      onCandidate?.call(_signal(route, route.mapped.last));
    }
  }

  Future<void> close() async {
    _closed = true;
    if (!_cancelled.isCompleted) _cancelled.complete();
    await Future.wait([
      for (final publisher in _publishers) publisher.close(),
      for (final r in routes)
        if (!r.closed) r.close(),
    ]);
  }
}
