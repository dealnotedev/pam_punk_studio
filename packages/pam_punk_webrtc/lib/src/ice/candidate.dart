// Portions ported from pion/ice v4 candidate_base.go, candidatepair.go and candidatetype.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:io';
import 'dart:math';

enum IceCandidateType {
  host(126),
  srflx(100),
  prflx(110),
  relay(0);

  const IceCandidateType(this.preference);
  final int preference;
}

/// ICE-TCP direction (RFC 6544). SO is simultaneous-open.
enum IceTcpType { active, passive, so }

/// An immutable ICE transport address. The related address is metadata
/// only. An mDNS label is never passed to DNS or used as a socket destination.
final class IceCandidate {
  IceCandidate({
    required this.foundation,
    required String address,
    required this.port,
    required this.priority,
    required this.type,
    this.tcpType,
    this.tcpPriorityOffset = 27,
    this.component = 1,
    this.relayProtocol,
    String? id,
    String? relatedAddress,
    this.relatedPort,
    Map<String, String> extensions = const {},
  }) : id = id ?? _newId(),
       address = _address(address, mdns: type == IceCandidateType.host),
       relatedAddress = relatedAddress == null
           ? null
           : _address(relatedAddress, related: true),
       extensions = Map.unmodifiable({
         for (final entry in extensions.entries)
           entry.key.toLowerCase(): entry.value,
       }) {
    RangeError.checkValueInInterval(
      tcpPriorityOffset,
      0,
      65535,
      'tcpPriorityOffset',
    );
    if (!_foundation.hasMatch(foundation) ||
        component < 1 ||
        component > 256 ||
        port < 1 ||
        port > 65535 ||
        priority < 1 ||
        priority > 0x7fffffff) {
      throw const FormatException(
        'Invalid ICE foundation, component, port or priority',
      );
    }
    if ((relatedAddress == null) != (relatedPort == null) ||
        (relatedPort != null &&
            (type == IceCandidateType.host ||
                relatedPort! < 0 ||
                relatedPort! > 65535))) {
      throw const FormatException('Invalid ICE related address');
    }
    if (extensions.length > 32 || this.extensions.length != extensions.length) {
      throw const FormatException(
        'Excessive or duplicate ICE candidate extensions',
      );
    }
    for (final entry in extensions.entries) {
      if (!_key.hasMatch(entry.key) ||
          !_value.hasMatch(entry.value) ||
          const {
            'raddr',
            'rport',
            'tcptype',
            'typ',
          }.contains(entry.key.toLowerCase()) ||
          (entry.key.toLowerCase() == 'ufrag' &&
              !_ufrag.hasMatch(entry.value))) {
        throw const FormatException('Invalid ICE candidate extension');
      }
    }
    if (toSdp().length > 2048) {
      throw const FormatException('ICE candidate exceeds line limit');
    }
  }

  final String foundation;
  final String address;
  final int port;
  final int priority;
  final IceCandidateType type;
  final IceTcpType? tcpType;
  final int tcpPriorityOffset;
  static final _random = Random.secure();
  static String _newId() => List.generate(
    4,
    (_) => _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ).join();

  /// Local statistics identity. Never serialized in the SDP.
  final String id;
  final String? relayProtocol;
  final int component;
  final String? relatedAddress;
  final int? relatedPort;
  final Map<String, String> extensions;

  bool get isMdns => address.endsWith('.local');
  bool get isTcp => tcpType != null;

  static final _foundation = RegExp(r'^[a-zA-Z0-9+/]{1,32}$');
  static final _ufrag = RegExp(r'^[a-zA-Z0-9+/]{4,256}$');
  static final _mdns = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.local$');
  static final _key = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');
  static final _value = RegExp(r'^[!-~]{1,256}$');

  static String _address(
    String value, {
    bool mdns = false,
    bool related = false,
  }) {
    if (mdns && _mdns.hasMatch(value.toLowerCase())) return value.toLowerCase();
    if (related && (value == '0.0.0.0' || value == '::')) return value;
    final ip = InternetAddress.tryParse(value);
    if (ip == null || value.contains('%') || ip.isMulticast) {
      throw const FormatException('Expected an ICE unicast address');
    }
    final bytes = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      if (value != bytes.join('.') || bytes.first == 0 || bytes.first >= 224) {
        throw const FormatException('Invalid IPv4 ICE address');
      }
    } else if (bytes.take(10).every((b) => b == 0) &&
        ((bytes[10] == 255 && bytes[11] == 255) ||
            (bytes[10] == 0 && bytes[11] == 0 && !ip.isLoopback))) {
      // Unspecified, IPv4-compatible and IPv4-mapped IPv6 addresses must
      // never bypass the address policy of an IPv4 socket.
      throw const FormatException('Invalid IPv6 ICE address');
    }
    return InternetAddress.fromRawAddress(bytes).address;
  }

  /// Accept the raw Pion representation, the browser's candidate string or
  /// a complete SDP attribute without its trailing line break.
  factory IceCandidate.parse(String line, {String? ufrag}) {
    if (line.length > 2048 || line.contains(RegExp(r'[^ -~]'))) {
      throw const FormatException('Invalid ICE candidate length or characters');
    }
    final fields = line
        .replaceFirst(RegExp(r'^(?:a=)?candidate:'), '')
        .split(RegExp(' +'));
    if (fields.length < 8 || fields.length.isOdd || fields[6] != 'typ') {
      throw const FormatException('Malformed ICE candidate');
    }
    final transport = fields[2].toLowerCase();
    final type = IceCandidateType.values
        .where((t) => t.name == fields[7])
        .firstOrNull;
    if (type == null || (transport != 'udp' && transport != 'tcp')) {
      throw const FormatException(
        'Unsupported ICE candidate type or transport',
      );
    }
    final extensions = <String, String>{};
    for (var i = 8; i < fields.length; i += 2) {
      final name = fields[i].toLowerCase();
      if (extensions.containsKey(name)) {
        throw const FormatException('Duplicate ICE candidate extension');
      }
      extensions[name] = fields[i + 1];
    }
    final candidateUfrag = extensions['ufrag'];
    if (ufrag != null && candidateUfrag != null && candidateUfrag != ufrag) {
      throw const FormatException(
        'Candidate belongs to another ICE generation',
      );
    }
    final direction = extensions.remove('tcptype')?.toLowerCase();
    final tcpType = IceTcpType.values
        .where((t) => t.name == direction)
        .firstOrNull;
    if (transport == 'tcp' ? tcpType == null : direction != null) {
      throw const FormatException('Missing or invalid ICE TCP type');
    }
    int number(String value, int length) {
      if (value.length > length || !RegExp(r'^[0-9]+$').hasMatch(value)) {
        throw const FormatException('Expected an unsigned ICE field');
      }
      return int.parse(value);
    }

    final rport = extensions.remove('rport');
    return IceCandidate(
      foundation: fields[0],
      component: number(fields[1], 3),
      priority: number(fields[3], 10),
      address: fields[4],
      port: number(fields[5], 5),
      type: type,
      tcpType: tcpType,
      relatedAddress: extensions.remove('raddr'),
      relatedPort: rport == null ? null : number(rport, 5),
      extensions: extensions,
    );
  }

  /// Skip valid TCP alternatives in UDP-only consumers.
  static IceCandidate? parseUdp(String line, {String? ufrag}) {
    final candidate = IceCandidate.parse(line, ufrag: ufrag);
    return candidate.isTcp ? null : candidate;
  }

  String toSdp() => [
    'a=candidate:$foundation $component ${isTcp ? "tcp" : "udp"} $priority $address $port typ ${type.name}',
    if (relatedAddress != null) 'raddr $relatedAddress rport $relatedPort',
    if (tcpType != null) 'tcptype ${tcpType!.name}',
    for (final entry in extensions.entries) '${entry.key} ${entry.value}',
  ].join(' ');

  /// Pion foundations use IEEE CRC-32 of the type, address and network.
  static String foundationFor(
    IceCandidateType type,
    String address, {
    IceTcpType? tcpType,
  }) {
    final network =
        '${tcpType == null ? "udp" : "tcp"}${address.contains(":") ? 6 : 4}';
    var crc = 0xffffffff;
    for (final byte in '${type.name}$address$network'.codeUnits) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
      }
    }
    return (crc ^ 0xffffffff).toString();
  }

  /// Pion separates candidates of the same family with a descending step
  /// and the address precedence from addr.go. Relays prefer UDP, DTLS,
  /// TCP, then TLS connections to the TURN server.
  static int localPreferenceFor(
    InternetAddress address, {
    int step = 0,
    String? relayProtocol,
  }) {
    final raw = address.rawAddress;
    final precedence = switch (raw) {
      _ when address.type == InternetAddressType.IPv4 => 30,
      _ when address.isLoopback => 60,
      _ when raw[0] & 0xfe == 0xfc => 50,
      [0x20, 0x02, ...] => 20,
      [0x20, 0x01, 0, 0, ...] => 10,
      [0x3f, 0xfe, ...] => 1,
      _ when raw[0] == 0xfe && raw[1] & 0xc0 == 0xc0 => 1,
      _ when raw.take(12).every((b) => b == 0) => 1,
      _ => 40,
    };
    final upper = switch (relayProtocol) {
      null => 255,
      'udp' => 127,
      'dtls' => 95,
      'tcp' => 63,
      'tls' => 31,
      _ => throw ArgumentError.value(relayProtocol, 'relayProtocol'),
    };
    RangeError.checkValueInInterval(
      step,
      0,
      relayProtocol == null ? 255 : 31,
      'step',
    );
    return ((upper - step) << 8) | precedence;
  }

  static int priorityFor(
    IceCandidateType type, {
    int localPreference = 65535,
    int component = 1,
    IceTcpType? tcpType,
    int tcpPriorityOffset = 27,
  }) {
    RangeError.checkValueInInterval(
      localPreference,
      0,
      65535,
      'localPreference',
    );
    RangeError.checkValueInInterval(component, 1, 256, 'component');
    RangeError.checkValueInInterval(
      tcpPriorityOffset,
      0,
      65535,
      'tcpPriorityOffset',
    );
    var preference = type.preference;
    if (tcpType != null && type != IceCandidateType.relay) {
      preference = max(0, preference - tcpPriorityOffset);
      final host = type == IceCandidateType.host;
      final direction = switch (tcpType) {
        IceTcpType.active => host ? 6 : 4,
        IceTcpType.passive => host ? 4 : 2,
        IceTcpType.so => host ? 2 : 6,
      };
      localPreference = (direction << 13) | (localPreference & 0x1fff);
    }
    final priority =
        (preference << 24) + (localPreference << 8) + (256 - component);
    return RangeError.checkValueInInterval(priority, 1, 0x7fffffff, 'priority');
  }

  /// RFC 8445 section 7.1.1 retains the base preference and component.
  int get peerReflexivePriority {
    final offset = isTcp ? tcpPriorityOffset : 0;
    final preference = max(0, IceCandidateType.prflx.preference - offset);
    return (preference << 24) | (priority & 0xffffff);
  }

  static int pairPriority(
    int localPriority,
    int remotePriority, {
    required bool controlling,
  }) {
    RangeError.checkValueInInterval(
      localPriority,
      1,
      0x7fffffff,
      'localPriority',
    );
    RangeError.checkValueInInterval(
      remotePriority,
      1,
      0x7fffffff,
      'remotePriority',
    );
    final g = controlling ? localPriority : remotePriority;
    final d = controlling ? remotePriority : localPriority;
    // Match pion/ice v4.4.10's overflow-safe multiplier and tie breaker.
    return 0xffffffff * min<int>(g, d) + 2 * max<int>(g, d) + (g > d ? 1 : 0);
  }
}
