import 'dart:io';

import '../stun/connection.dart' show StunDtlsDialer;
import '../stun/message.dart';
import '../stun/uri.dart';
import 'candidate.dart';
import 'tcp.dart';
import 'transport.dart' show IceNetwork;
import 'turn_stream.dart' show IceProxyDialer;
import 'udp_mux.dart';

part 'rewrite.dart';

enum IceNetworkType {
  udp4,
  udp6,
  tcp4,
  tcp6;

  static IceNetworkType forAddress(InternetAddress ip, {bool tcp = false}) =>
      ip.type == InternetAddressType.IPv4
      ? (tcp ? tcp4 : udp4)
      : (tcp ? tcp6 : udp6);
}

enum IceGatheringPolicy { once, continually }

enum IceMdnsMode { disabled, queryOnly, queryAndGather }

typedef IceBindingHandler = bool Function(
  StunMessage request,
  IceCandidate local,
  IceCandidate remote,
);

/// The policy controls the local candidates the agent advertises and uses.
enum IceTransportPolicy { all, directOnly, relay }

/// UDP ICE candidates can use STUN over UDP and TURN over UDP, TCP, TLS
/// or an explicitly configured DTLS provider.
/// Supply short-lived credentials from signaling for any TURN server.
final class IceServer {
  IceServer({
    required List<String> urls,
    this.username,
    this.credential,
    this.securityContext,
    this.dtlsDialer,
    this.proxyDialer,
  }) : urls = List.unmodifiable(urls.map(StunUri.parse)) {
    if (urls.isEmpty) {
      throw ArgumentError('An ICE server needs at least one URL');
    }
    for (final url in this.urls) {
      if (url.scheme == 'stuns') {
        throw UnsupportedError('ICE host bindings require STUN over UDP');
      }
      if (url.scheme == 'turns' &&
          url.transport == 'udp' &&
          dtlsDialer == null) {
        throw UnsupportedError(
          'Secure UDP TURN requires an authenticated DTLS dialer',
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

  /// Required for secure TURN over UDP. Verify the server chain and hostname
  /// or use a trusted leaf certificate pin for the exact TURN URI host.
  /// [securityContext] applies to TCP/TLS only.
  final StunDtlsDialer? dtlsDialer;
  final IceProxyDialer? proxyDialer;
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
    this.checkInterval = const Duration(milliseconds: 200),
    this.keepaliveInterval = const Duration(seconds: 2),
    Duration? disconnectedTimeout,
    this.failedTimeout = const Duration(seconds: 25),
    this.maxBindingRequests = 7,
    this.paddedCheckSize = 0,
    this.lite = false,
    this.allowLitePair = false,
    this.renomination = false,
    this.automaticRenominationInterval,
    this.nominationAttribute = 0xc001,
    this.nominationValueGenerator,
    bool? checkNominationPriority,
    this.bindingRequestHandler,
    this.tcpType,
    this.tcpPriorityOffset = 27,
    this.disableActiveTcp = false,
    this.portMin = 0,
    this.portMax = 0,
    this.localUfrag,
    this.localPassword,
    this.includeLoopback = false,
    this.revealRelatedAddresses = false,
    this.mdnsMode = IceMdnsMode.queryOnly,
    this.mdnsHostName,
    this.ipFilter,
    this.remoteIpFilter,
    this.interfaceFilter,
    this.network = const IceNetwork(),
    IceGatheringPolicy? gatheringPolicy,
    Duration? networkMonitorInterval,
    List<IceAddressRewriteRule> addressRewriteRules = const [],
    List<IceUdpMux> udpMuxes = const [],
    List<IceTcpMux> tcpMuxes = const [],
    Set<IceNetworkType>? networkTypes,
    Set<IceNetworkType>? turnTransportProtocols,
    Set<IceCandidateType>? candidateTypes,
    Map<IceCandidateType, Duration> acceptanceMinWait = const {},
  }) : checkNominationPriority = checkNominationPriority ?? !lite,
       networkMonitorInterval = gatheringPolicy == IceGatheringPolicy.once
           ? null
           : networkMonitorInterval ??
                 (gatheringPolicy == IceGatheringPolicy.continually
                     ? const Duration(seconds: 2)
                     : null),
       iceServers = List.unmodifiable(iceServers),
       bindAddresses = List.unmodifiable(bindAddresses.toSet()),
       addressRewriteRules = List.unmodifiable(addressRewriteRules),
       udpMuxes = List.unmodifiable(udpMuxes),
       tcpMuxes = List.unmodifiable(tcpMuxes),
       networkTypes = Set.unmodifiable(networkTypes ?? IceNetworkType.values),
       turnTransportProtocols = Set.unmodifiable(
         turnTransportProtocols ?? IceNetworkType.values,
       ),
       advertiseTcp =
           networkTypes != null || tcpType != null || tcpMuxes.isNotEmpty,
       disconnectedTimeout =
           disconnectedTimeout ?? Duration(seconds: lite ? 10 : 5),
       candidateTypes = Set.unmodifiable(
         candidateTypes ??
             (lite
                 ? {IceCandidateType.host}
                 : switch (iceTransportPolicy) {
                     IceTransportPolicy.relay => {IceCandidateType.relay},
                     IceTransportPolicy.directOnly => {
                       IceCandidateType.host,
                       IceCandidateType.srflx,
                     },
                     IceTransportPolicy.all => {
                       IceCandidateType.host,
                       IceCandidateType.srflx,
                       IceCandidateType.relay,
                     },
                   }),
       ),
       acceptanceMinWait = Map.unmodifiable(acceptanceMinWait) {
    if ((allowLitePair && !lite) ||
        this.networkTypes.isEmpty ||
        this.candidateTypes.isEmpty ||
        this.candidateTypes.contains(IceCandidateType.prflx) ||
        (lite &&
            (this.candidateTypes.length != 1 ||
                !this.candidateTypes.contains(IceCandidateType.host))) ||
        (iceTransportPolicy == IceTransportPolicy.relay &&
            this.candidateTypes.any((t) => t != IceCandidateType.relay)) ||
        (iceTransportPolicy == IceTransportPolicy.directOnly &&
            this.candidateTypes.contains(IceCandidateType.relay))) {
      throw ArgumentError('Incompatible ICE candidate policy');
    }
    if (tcpType == IceTcpType.so ||
        (tcpType == IceTcpType.active && disableActiveTcp)) {
      throw ArgumentError('Choose an enabled active or passive TCP direction');
    }
    if (checkInterval <= Duration.zero ||
        this.disconnectedTimeout.isNegative ||
        failedTimeout.isNegative ||
        keepaliveInterval.isNegative ||
        acceptanceMinWait.values.any((d) => d.isNegative) ||
        (networkMonitorInterval != null &&
            networkMonitorInterval <= Duration.zero) ||
        (automaticRenominationInterval != null &&
            (!renomination ||
                lite ||
                automaticRenominationInterval! <= Duration.zero))) {
      throw ArgumentError('Invalid ICE timing options');
    }
    if (portMin < 0 ||
        portMax > 65535 ||
        portMin > portMax ||
        ((portMin == 0) != (portMax == 0))) {
      throw ArgumentError('Invalid ICE port range');
    }
    if (maxBindingRequests < 1 ||
        maxBindingRequests > 16 ||
        paddedCheckSize < 0 ||
        paddedCheckSize > 65504 ||
        nominationAttribute < 0x8000 ||
        nominationAttribute > 65535 ||
        nominationAttribute == StunAttr.fingerprint ||
        nominationAttribute == StunAttr.iceControlled ||
        nominationAttribute == StunAttr.iceControlling ||
        tcpPriorityOffset < 0 ||
        tcpPriorityOffset > 65535) {
      throw ArgumentError('Invalid ICE check options');
    }
    if ((localUfrag == null) != (localPassword == null) ||
        (localUfrag != null &&
            (!RegExp(r'^[A-Za-z0-9+/]{4,256}$').hasMatch(localUfrag!) ||
                !RegExp(r'^[A-Za-z0-9+/]{22,256}$')
                    .hasMatch(localPassword!)))) {
      throw ArgumentError('Invalid local ICE credentials');
    }
    if (mdnsHostName != null &&
        !RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.local$')
            .hasMatch(mdnsHostName!)) {
      throw ArgumentError('Invalid mDNS host name');
    }
    if (mdnsMode == IceMdnsMode.queryAndGather &&
        (revealRelatedAddresses || addressRewriteRules.isNotEmpty)) {
      throw ArgumentError(
        'Masked ICE hosts cannot publish related or rewritten addresses',
      );
    }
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

  /// Match Pion UpdateOptions, which allows changing server URLs at runtime.
  WebRtcConfiguration withIceServers(List<IceServer> servers) =>
      WebRtcConfiguration(
        iceServers: servers,
        bindAddresses: bindAddresses,
        iceTransportPolicy: iceTransportPolicy,
        gatherTimeout: gatherTimeout,
        connectionTimeout: connectionTimeout,
        checkInterval: checkInterval,
        keepaliveInterval: keepaliveInterval,
        disconnectedTimeout: disconnectedTimeout,
        failedTimeout: failedTimeout,
        maxBindingRequests: maxBindingRequests,
        paddedCheckSize: paddedCheckSize,
        lite: lite,
        allowLitePair: allowLitePair,
        renomination: renomination,
        automaticRenominationInterval: automaticRenominationInterval,
        nominationAttribute: nominationAttribute,
        nominationValueGenerator: nominationValueGenerator,
        checkNominationPriority: checkNominationPriority,
        bindingRequestHandler: bindingRequestHandler,
        tcpType: tcpType,
        tcpPriorityOffset: tcpPriorityOffset,
        disableActiveTcp: disableActiveTcp,
        portMin: portMin,
        portMax: portMax,
        localUfrag: localUfrag,
        localPassword: localPassword,
        includeLoopback: includeLoopback,
        revealRelatedAddresses: revealRelatedAddresses,
        mdnsMode: mdnsMode,
        mdnsHostName: mdnsHostName,
        ipFilter: ipFilter,
        remoteIpFilter: remoteIpFilter,
        interfaceFilter: interfaceFilter,
        network: network,
        networkMonitorInterval: networkMonitorInterval,
        addressRewriteRules: addressRewriteRules,
        udpMuxes: udpMuxes,
        tcpMuxes: tcpMuxes,
        networkTypes: advertiseTcp ? networkTypes : null,
        turnTransportProtocols: turnTransportProtocols,
        candidateTypes: candidateTypes,
        acceptanceMinWait: acceptanceMinWait,
      );

  IceGatheringPolicy get gatheringPolicy => networkMonitorInterval == null
      ? IceGatheringPolicy.once
      : IceGatheringPolicy.continually;
  final IceNetwork network;
  final List<IceServer> iceServers;
  final List<InternetAddress> bindAddresses;
  final IceTransportPolicy iceTransportPolicy;

  /// Shared deadline for DNS resolution, STUN discovery and TURN allocations.
  final Duration gatherTimeout;
  final Duration connectionTimeout;
  final Duration checkInterval,
      keepaliveInterval,
      disconnectedTimeout,
      failedTimeout;
  final Duration? automaticRenominationInterval, networkMonitorInterval;
  final Map<IceCandidateType, Duration> acceptanceMinWait;
  final int maxBindingRequests,
      paddedCheckSize,
      nominationAttribute,
      tcpPriorityOffset;
  final int portMin, portMax;

  /// Trust explicitly signaled UDP host endpoints in lite-to-lite sessions.
  /// Both peers must rely on authenticated signaling in lieu of ICE checks.
  final bool allowLitePair;
  final bool lite, renomination, disableActiveTcp;

  /// Prefer the current pair over a lower-priority unnumbered nomination.
  /// Defaults to true for full agents and false for lite agents.
  final bool checkNominationPriority;
  final bool includeLoopback, revealRelatedAddresses, advertiseTcp;
  final int Function()? nominationValueGenerator;
  final IceBindingHandler? bindingRequestHandler;
  final IceTcpType? tcpType;
  final String? localUfrag, localPassword;
  final IceMdnsMode mdnsMode;
  final String? mdnsHostName;
  final bool Function(InternetAddress)? ipFilter, remoteIpFilter;
  final bool Function(String)? interfaceFilter;
  final List<IceAddressRewriteRule> addressRewriteRules;
  final List<IceUdpMux> udpMuxes;
  final List<IceTcpMux> tcpMuxes;
  final Set<IceNetworkType> networkTypes, turnTransportProtocols;
  final Set<IceCandidateType> candidateTypes;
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
