// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:io';

/// STUN/TURN server URI (RFC 7064 and RFC 7065). Parsing never initiates DNS.
/// Transport support is determined by the caller.
final class StunUri {
  const StunUri._(this.scheme, this.host, this.port, this.transport);

  final String scheme;
  final String host;
  final int port;
  final String transport;
  bool get isSecure => scheme.endsWith('s');

  static final _pattern = RegExp(
    r'^(stun|stuns|turn|turns):(\[[a-f0-9:.]+\]|[a-z0-9.-]+)'
    r'(?::([0-9]{1,5}))?(?:\?transport=(udp|tcp))?$',
    caseSensitive: false,
  );
  static final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

  factory StunUri.parse(String text) {
    final match = _pattern.firstMatch(text.toLowerCase());
    if (match == null || match.end != text.length) {
      throw const FormatException('Invalid STUN or TURN URI');
    }
    final scheme = match[1]!;
    var host = match[2]!;
    if (host.startsWith('[')) {
      host = host.substring(1, host.length - 1);
      if (InternetAddress.tryParse(host)?.type != InternetAddressType.IPv6) {
        throw const FormatException('Invalid IPv6 server address');
      }
    } else {
      final name = host.endsWith('.')
          ? host.substring(0, host.length - 1)
          : host;
      if (name.length > 253 ||
          !name.split('.').every(_label.hasMatch) ||
          (RegExp(r'^[0-9.]+$').hasMatch(name) &&
              InternetAddress.tryParse(name) == null)) {
        throw const FormatException('Invalid STUN server host');
      }
    }
    if (scheme.startsWith('stun') && match[4] != null) {
      throw const FormatException('A STUN URI cannot specify a transport');
    }
    final secure = scheme.endsWith('s');
    final port = match[3] == null
        ? (secure ? 5349 : 3478)
        : int.parse(match[3]!);
    if (port == 0 || port > 65535) {
      throw const FormatException('Invalid STUN server port');
    }
    return StunUri._(scheme, host, port, match[4] ?? (secure ? 'tcp' : 'udp'));
  }

  @override
  String toString() {
    final authority = host.contains(':') ? '[$host]' : host;
    final query = scheme.startsWith('turn') ? '?transport=$transport' : '';
    return '$scheme:$authority:$port$query';
  }
}
