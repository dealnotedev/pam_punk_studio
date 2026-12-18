// Portions ported from pion/ice v4.4.10 external_ip_mapper.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'configuration.dart';

enum IceAddressRewriteMode { replace, append }

/// 1:1 NAT mappings affect signaling. Checks keep the original socket.
final class IceAddressRewriteRule {
  IceAddressRewriteRule({
    required Iterable<InternetAddress> external,
    this.local,
    this.interfaceName,
    String? cidr,
    this.type = IceCandidateType.host,
    IceAddressRewriteMode? mode,
    Set<IceNetworkType> networks = const {},
    this.originalPort = 0,
    this.newPort = 0,
  }) : external = List.unmodifiable(external.toSet()),
       networks = Set.unmodifiable(networks),
       mode =
           mode ??
           (type == IceCandidateType.host
               ? IceAddressRewriteMode.replace
               : IceAddressRewriteMode.append) {
    if (this.external.isEmpty ||
        this.external.any((ip) => !isIceAddress(ip)) ||
        type == IceCandidateType.prflx ||
        (local != null && !isIceAddress(local!)) ||
        originalPort < 0 ||
        originalPort > 65535 ||
        newPort < 0 ||
        newPort > 65535 ||
        (originalPort != 0 && newPort == 0)) {
      throw ArgumentError('Invalid ICE address rewrite');
    }
    if (cidr != null) {
      final parts = cidr.split('/');
      final ip = InternetAddress.tryParse(parts.first);
      final bits = parts.length == 2 ? int.tryParse(parts.last) : null;
      if (ip == null ||
          bits == null ||
          bits < 0 ||
          bits > ip.rawAddress.length * 8) {
        throw ArgumentError.value(cidr, 'cidr');
      }
      _scope = (ip, bits);
    }
  }
  final List<InternetAddress> external;
  final InternetAddress? local;
  final String? interfaceName;
  final IceCandidateType type;
  final IceAddressRewriteMode mode;
  final Set<IceNetworkType> networks;
  final int originalPort, newPort;
  (InternetAddress, int)? _scope;

  /// Mirrors catchAllSpecificity and explicit local mappings in Pion.
  int specificity(String? iface) {
    if (local != null) return 4;
    if (interfaceName != null) return _scope == null ? 2 : 3;
    return (iface == null || iface.isEmpty) && _scope != null ? 1 : 0;
  }

  bool matches(InternetAddress ip, String? iface, IceCandidate candidate) {
    if ((local != null && local != ip) ||
        (interfaceName != null && interfaceName != iface) ||
        (originalPort != 0 && candidate.port != originalPort) ||
        (networks.isNotEmpty &&
            !networks.contains(
              IceNetworkType.forAddress(ip, tcp: candidate.isTcp),
            ))) {
      return false;
    }
    if (_scope case (final network, final bits)) {
      if (ip.type != network.type) return false;
      final first = network.rawAddress;
      final second = ip.rawAddress;
      for (var i = 0; i < bits; i++) {
        if ((first[i ~/ 8] ^ second[i ~/ 8]) & (128 >> (i % 8)) != 0) {
          return false;
        }
      }
    }
    return true;
  }
}
