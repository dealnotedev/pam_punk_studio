// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:io';

/// STUN/TURN server URI (RFC 7064 and RFC 7065). Parsing never initiates DNS.
/// Transport support is determined by the caller.
final class StunUri {
  const StunUri._(
    this.scheme,
    this.host,
    this.port,
    this.transport, [
    this.username,
    this.password,
  ]);

  final String scheme;
  final String host;
  final int port;
  final String transport;

  /// Pion keeps credentials separate from the URL. They are neither parsed
  /// from userinfo nor included in [toString].
  final String? username;
  final String? password;
  bool get isSecure => scheme.endsWith('s');
  bool get isTurn => scheme.startsWith('turn');

  StunUri withCredentials(String username, String password) =>
      StunUri._(scheme, host, port, transport, username, password);

  static StunUri? tryParse(String text) {
    try {
      return StunUri.parse(text);
    } on FormatException {
      return null;
    }
  }

  static final _pattern = RegExp(
    r'^(stun|stuns|turn|turns):(\[[a-f0-9:.]+\]|[a-z0-9.-]+)'
    r'(?::([0-9]{1,5}))?(?:\?transport=(udp|tcp))?$',
    caseSensitive: false,
  );
  static final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static final _numeric = RegExp(r'^(?:[0-9]+|0x[0-9a-f]+)$');

  /// Decode Pion's query syntax before applying the same safe host and port
  /// checks as [StunUri.parse]. Go's net/url unescapes query names and
  /// values and skips empty fields. Repeated parameters must agree.
  factory StunUri.parsePion(String text) {
    if (text.length > 1024 || text.contains('#')) {
      throw const FormatException('Invalid STUN or TURN URI');
    }
    final separator = text.indexOf('?');
    if (separator < 0) return StunUri.parse(text);
    final endpoint = text.substring(0, separator);
    String? transport;
    for (final item in text.substring(separator + 1).split('&')) {
      if (item.isEmpty) continue;
      final split = item.indexOf('=');
      if (split < 1) throw const FormatException('Expected a TURN transport');
      final String name, value;
      try {
        name = Uri.decodeQueryComponent(item.substring(0, split));
        value = Uri.decodeQueryComponent(item.substring(split + 1));
      } on ArgumentError {
        throw const FormatException('Invalid TURN query encoding');
      }
      if (name != 'transport' ||
          (value != 'tcp' && value != 'udp') ||
          (transport != null && transport != value)) {
        throw const FormatException('Invalid or conflicting TURN transport');
      }
      transport = value;
    }
    return StunUri.parse(
      transport == null ? endpoint : '$endpoint?transport=$transport',
    );
  }

  factory StunUri.parse(String text) {
    if (text.length > 320 || text.codeUnits.any((unit) => unit >= 128)) {
      throw const FormatException('Invalid STUN server URI');
    }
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
      final labels = name.split('.');
      if (name.length > 253 || !labels.every(_label.hasMatch)) {
        throw const FormatException('Invalid STUN server host');
      }
      // Avoid different operating systems interpreting shortened, octal or
      // hexadecimal numeric hosts as different IPv4 endpoints.
      if (labels.every(_numeric.hasMatch) &&
          InternetAddress.tryParse(name)?.rawAddress.join('.') != host) {
        throw const FormatException('Expected dotted-decimal IPv4');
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
