// Portions ported from pion/ice v4.4.10.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../stun/client.dart';
import '../stun/message.dart';
import '../stun/uri.dart';
import 'candidate.dart';
import 'configuration.dart';
import 'transport.dart';
import 'turn.dart';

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
      address.type == transport.address.type &&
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
      ),
      type: IceCandidateType.prflx,
      address: address.address,
      port: port,
      priority: base.peerReflexivePriority,
      relatedAddress: base.address,
      relatedPort: base.port,
    );
  }

  Future<void> close() {
    closed = true;
    client.close();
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
  });
  final WebRtcConfiguration config;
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
  Future<List<IceCandidate>> gather() async {
    final addresses = config.bindAddresses.isNotEmpty
        ? config.bindAddresses
        : (await NetworkInterface.list())
              .expand((n) => n.addresses)
              .where((ip) => isIceAddress(ip) && !ip.isLoopback)
              .toSet()
              .take(32)
              .toList();
    if (addresses.isEmpty) {
      throw const SocketException('No usable ICE interfaces');
    }
    if (_closed) throw StateError('ICE gathering closed');
    if (config.iceTransportPolicy != IceTransportPolicy.relay) {
      await Future.wait([
        for (final (i, ip) in addresses.indexed)
          _guard('Host', () async {
            final transport = await UdpTransport.bind(ip);
            await _register(transport, IceCandidateType.host, i);
          }),
      ]);
    }
    if (_closed) throw StateError('ICE gathering closed');
    _serverClock.start();
    await Future.wait([
      for (final server in config.iceServers)
        for (final url in server.urls)
          if (url.scheme == 'stun'
              ? config.iceTransportPolicy != IceTransportPolicy.relay
              : config.iceTransportPolicy != IceTransportPolicy.directOnly)
            _guard('ICE server', () => _gatherServer(server, url, addresses)),
    ]);
    _serverClock.stop();
    if (_closed) throw StateError('ICE gathering closed');
    // A complete SDP answer fits 64 candidates. Reserve a place for every
    // active transport (32 hosts and at most two relays per server URL)
    // before filling spare slots with the highest priority mapped addresses.
    final active = routes.where((r) => !r.closed);
    int byPriority(IceCandidate a, IceCandidate b) =>
        b.priority.compareTo(a.priority);
    final mapped = active.expand((r) => r.mapped).toList()..sort(byPriority);
    final seen = <(String, int)>{};
    final candidates = <IceCandidate>[];
    for (final candidate in [for (final r in active) r.base, ...mapped]) {
      if (seen.add((candidate.address, candidate.port))) {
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
          (r) => r.base.type == IceCandidateType.host,
        ))
          for (final endpoint in endpoints.where(route.accepts).take(4))
            _guard('STUN binding', () => _discover(route, endpoint, url.port)),
      ]);
      return;
    }
    // Each address family has independent permissions, routes and allocation.
    final attempts = <Future<void>>[];
    for (final family in [InternetAddressType.IPv4, InternetAddressType.IPv6]) {
      final locals = addresses.where((a) => a.type == family).toList();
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
          await _register(relay, IceCandidateType.relay, routes.length);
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
    int index,
  ) async {
    if (_closed) {
      await transport.close();
      return;
    }
    final ip = transport.address.address;
    final candidate = IceCandidate(
      foundation: IceCandidate.foundationFor(type, ip),
      address: ip,
      port: transport.port,
      priority: IceCandidate.priorityFor(type, localPreference: 65535 - index),
      type: type,
      // Never disclose the address behind a TURN allocation through raddr.
      relatedAddress: type == IceCandidateType.relay
          ? (transport.address.type == InternetAddressType.IPv4
                ? '0.0.0.0'
                : '::')
          : null,
      relatedPort: type == IceCandidateType.relay ? 0 : null,
    );
    final route = IceRoute(transport, candidate);
    routes.add(route);
    transport.listen(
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
    final reply = await route.client.transact(
      StunMessage.bindingRequest(),
      server,
      port,
      timeout: timeout,
    );
    if (!reply.isBindingSuccess || reply.unknownRequiredAttributes.isNotEmpty) {
      throw const FormatException('STUN discovery failed');
    }
    final mapped = reply.xorMappedAddress ?? reply.mappedAddress;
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
  }

  Future<void> close() async {
    _closed = true;
    if (!_cancelled.isCompleted) _cancelled.complete();
    await Future.wait([
      for (final r in routes)
        if (!r.closed) r.close(),
    ]);
  }
}
