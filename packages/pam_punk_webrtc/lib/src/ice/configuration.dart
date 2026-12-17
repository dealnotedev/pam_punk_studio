import 'dart:io';

import '../stun/uri.dart';

/// The policy controls the local candidates the agent advertises and uses.
enum IceTransportPolicy { all, directOnly, relay }

/// UDP ICE candidates can use STUN over UDP and TURN over UDP, TCP or TLS.
/// Supply short-lived credentials from signaling for any TURN server.
final class IceServer {
  IceServer({
    required List<String> urls,
    this.username,
    this.credential,
    this.securityContext,
  }) : urls = List.unmodifiable(urls.map(StunUri.parse)) {
    if (urls.isEmpty) {
      throw ArgumentError('An ICE server needs at least one URL');
    }
    for (final url in this.urls) {
      if (url.scheme == 'stuns' ||
          (url.scheme == 'turns' && url.transport != 'tcp')) {
        throw UnsupportedError(
          'Expected STUN over UDP or TURN over UDP, TCP or TLS',
        );
      }
      if (url.scheme != 'stun' &&
          (username == null ||
              username!.isEmpty ||
              credential == null ||
              credential!.isEmpty)) {
        throw ArgumentError('TURN requires a username and password');
      }
    }
  }
  final List<StunUri> urls;
  final String? username;
  final String? credential;

  /// Optional trust roots for TLS connections to turns: URLs. The server
  /// certificate must still match the hostname in the URL.
  final SecurityContext? securityContext;
}

/// A fresh agent gets new credentials, sockets and a tie-breaker.
/// With no bind addresses the agent uses IPv4 and IPv6 interfaces except
/// loopback and link-local addresses. No default third-party servers are used.
final class WebRtcConfiguration {
  WebRtcConfiguration({
    List<IceServer> iceServers = const [],
    List<InternetAddress> bindAddresses = const [],
    this.iceTransportPolicy = IceTransportPolicy.all,
    this.gatherTimeout = const Duration(seconds: 5),
    this.connectionTimeout = const Duration(seconds: 30),
  }) : iceServers = List.unmodifiable(iceServers),
       bindAddresses = List.unmodifiable(bindAddresses.toSet()) {
    if (gatherTimeout <= Duration.zero || connectionTimeout <= Duration.zero) {
      throw ArgumentError('ICE timeouts must be positive');
    }
    if (bindAddresses.length > 32 ||
        bindAddresses.any((a) => !isIceAddress(a))) {
      throw ArgumentError('Expected up to 32 unicast bind addresses');
    }
    final urls = iceServers.expand((server) => server.urls);
    if (urls.length > 16) throw ArgumentError('Too many ICE server URLs');
    if (iceTransportPolicy == IceTransportPolicy.relay &&
        !urls.any((url) => url.scheme == 'turn' || url.scheme == 'turns')) {
      throw ArgumentError('Relay-only ICE requires a TURN server');
    }
  }

  final List<IceServer> iceServers;
  final List<InternetAddress> bindAddresses;
  final IceTransportPolicy iceTransportPolicy;

  /// Shared deadline for DNS resolution, STUN discovery and TURN allocations.
  final Duration gatherTimeout;
  final Duration connectionTimeout;
}

bool isIceAddress(InternetAddress address) {
  if (address.isMulticast || address.isLinkLocal) return false;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return bytes.first != 0 && bytes.first < 224;
  }
  if (address.type != InternetAddressType.IPv6) return false;
  // Exclude unspecified, IPv4-compatible and IPv4-mapped IPv6 addresses.
  if (address == InternetAddress.loopbackIPv6) return true;
  return bytes.take(12).any((b) => b != 0) &&
      !(bytes.take(10).every((b) => b == 0) &&
          bytes[10] == 255 &&
          bytes[11] == 255);
}
