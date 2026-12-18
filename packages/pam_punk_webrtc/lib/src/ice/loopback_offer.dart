import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'candidate.dart';
import 'sdp_profile.dart';

/// A complete offer from Pion or Chrome. The harness waits for gathering to
/// finish even when the browser advertises trickle support.
final class LoopbackOffer {
  static const localLimit = 16 * 1024;

  final Set<int> ports;
  final String ufrag;
  final Uint8List fingerprint;
  final int maxMessageSize;
  final String _mid;
  final bool _bundle;

  LoopbackOffer._(
    this.ports,
    this.ufrag,
    this.fingerprint,
    this.maxMessageSize,
    this._mid,
    this._bundle,
  );

  static final _candidate = RegExp(
    r'^[a-zA-Z0-9+/]{1,32} ([12]) udp ([0-9]{1,10}) '
    r'127\.0\.0\.1 ([0-9]{1,5}) typ host'
    r'(?: ufrag ([a-zA-Z0-9+/]{4,256}))?(?: generation [0-9]{1,10})?$',
  );
  // Chrome masks host addresses with random mDNS names. They are opaque
  // labels here. Only signaled UDP ports on 127.0.0.1 can pass ICE checks.
  static final _browserCandidate = RegExp(
    r'^[a-zA-Z0-9+/]{1,32} 1 udp ([0-9]{1,10}) '
    r'(?:127\.0\.0\.1|[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\.local) '
    r'([0-9]{1,5}) typ host generation 0'
    r'(?: ufrag ([a-zA-Z0-9+/]{4,256}))?'
    r'(?: network-id [0-9]{1,5})?(?: network-cost [0-9]{1,3})?$',
  );

  factory LoopbackOffer.parse(String sdp) {
    final description = parseDataSession(sdp, loopback: true);
    final attributes = <String, String>{};
    final candidates = <String>[];
    for (final (inMedia, scope) in [
      (false, description.attributes),
      (true, description.mediaDescriptions.single.attributes),
    ]) {
      for (final attribute in scope) {
        final key = attribute.key;
        final value = attribute.value;
        if (attribute.isIceCandidate &&
            inMedia &&
            !attributes.containsKey('end-of-candidates')) {
          candidates.add(value);
          continue;
        }
        final allowed = switch (key) {
          'msid-semantic' || 'extmap-allow-mixed' || 'group' => !inMedia,
          'ice-ufrag' || 'ice-pwd' || 'fingerprint' || 'setup' => true,
          'ice-options' => inMedia && value == 'trickle',
          'sctp-port' || 'max-message-size' || 'mid' => inMedia,
          'sendrecv' || 'end-of-candidates' => inMedia && value.isEmpty,
          _ => false,
        };
        if (!allowed || attributes.containsKey(key)) {
          throw const FormatException('Unexpected or repeated SDP attribute');
        }
        attributes[key] = value;
      }
    }

    final remote = parseDataAttributes(
      attributes,
      localLimit: localLimit,
      loopback: true,
    );
    final browser = attributes.containsKey('ice-options');
    if (!browser && !attributes.containsKey('end-of-candidates')) {
      throw const FormatException('Incomplete loopback offer');
    }
    final ports = browser
        ? _browserPorts(candidates, remote.ufrag)
        : {_parseCandidates(candidates, remote.ufrag)};
    return LoopbackOffer._(
      Set.unmodifiable(ports),
      remote.ufrag,
      remote.fingerprint,
      remote.maxMessageSize,
      remote.mid,
      remote.bundle,
    );
  }

  static Set<int> _browserPorts(List<String> lines, String ufrag) {
    if (lines.isEmpty || lines.length > 16) {
      throw const FormatException('Expected 1 to 16 Chrome host candidates');
    }
    final ports = <int>{};
    for (final line in lines) {
      final match = _browserCandidate.firstMatch(line);
      if (match == null || (match[3] != null && match[3] != ufrag)) {
        throw const FormatException(
          'Expected a Chrome loopback host candidate',
        );
      }
      final priority = int.parse(match[1]!);
      final port = int.parse(match[2]!);
      if (priority < 1 || priority > 0x7fffffff || port < 1 || port > 65535) {
        throw const FormatException('Invalid Chrome ICE candidate');
      }
      ports.add(port);
    }
    return ports;
  }

  static int _parseCandidates(List<String> lines, String ufrag) {
    // Pion also advertises a redundant component 2 on the same UDP endpoint.
    final ports = <String, int>{};
    for (final line in lines) {
      final match = _candidate.firstMatch(line);
      if (match == null) {
        throw const FormatException('Expected a loopback UDP host candidate');
      }
      final component = match[1]!;
      final priority = int.parse(match[2]!);
      final port = int.parse(match[3]!);
      if (priority < 1 ||
          priority > 0x7fffffff ||
          port < 1 ||
          port > 65535 ||
          (match[4] != null && match[4] != ufrag) ||
          ports.containsKey(component)) {
        throw const FormatException('Invalid loopback ICE candidate');
      }
      ports[component] = port;
    }
    final port = ports['1'];
    if (port == null || (ports['2'] != null && ports['2'] != port)) {
      throw const FormatException('Expected a single loopback UDP endpoint');
    }
    return port;
  }

  ({String ufrag, String password, String sdp}) answer(
    int port,
    String fingerprint,
  ) {
    final random = Random.secure();
    String token(int length) =>
        base64.encode(List.generate(length, (_) => random.nextInt(256)));
    final localUfrag = token(12);
    final password = token(24);
    final sdp = createDataAnswer(
      mid: _mid,
      bundle: _bundle,
      ufrag: localUfrag,
      password: password,
      fingerprint: fingerprint,
      candidates: [
        IceCandidate(
          foundation: '1',
          type: IceCandidateType.host,
          priority: 2130706431,
          address: '127.0.0.1',
          port: port,
        ),
      ],
      maxMessageSize: localLimit,
      lite: true,
      loopback: true,
    );
    return (ufrag: localUfrag, password: password, sdp: sdp);
  }
}
