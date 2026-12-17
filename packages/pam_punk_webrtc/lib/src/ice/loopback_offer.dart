import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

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

  static final _fingerprint = RegExp(
    r'^(?:[a-fA-F0-9]{2}:){31}[a-fA-F0-9]{2}$',
  );
  static final _candidate = RegExp(
    r'^a=candidate:[a-zA-Z0-9+/]{1,32} ([12]) udp ([0-9]{1,10}) '
    r'127\.0\.0\.1 ([0-9]{1,5}) typ host'
    r'(?: ufrag ([a-zA-Z0-9+/]{4,256}))?(?: generation [0-9]{1,10})?$',
  );
  // Chrome masks host addresses with random mDNS names. They are opaque
  // labels here. Only signaled UDP ports on 127.0.0.1 can pass ICE checks.
  static final _browserCandidate = RegExp(
    r'^a=candidate:[a-zA-Z0-9+/]{1,32} 1 udp ([0-9]{1,10}) '
    r'(?:127\.0\.0\.1|[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\.local) '
    r'([0-9]{1,5}) typ host generation 0'
    r'(?: ufrag ([a-zA-Z0-9+/]{4,256}))?'
    r'(?: network-id [0-9]{1,5})?(?: network-cost [0-9]{1,3})?$',
  );

  factory LoopbackOffer.parse(String sdp) {
    if (sdp.length > 32768 ||
        sdp.contains(RegExp(r'[^\x20-\x7e\r\n]|\r(?!\n)'))) {
      throw const FormatException('Invalid SDP size or character range');
    }
    final lines = sdp.split(RegExp(r'\r?\n'));
    if (lines.last.isEmpty) lines.removeLast();
    if (lines.length < 5 ||
        lines.length > 128 ||
        lines.first != 'v=0' ||
        !RegExp(r'^o=- [0-9]+ [0-9]+ IN IP4 (?:0\.0\.0\.0|127\.0\.0\.1)$')
            .hasMatch(lines[1]) ||
        !lines[2].startsWith('s=') ||
        lines[3] != 't=0 0') {
      throw const FormatException('Invalid loopback SDP session');
    }
    final attributes = <String, String>{};
    final candidates = <String>[];
    var inMedia = false;
    var connection = false;
    for (final line in lines.skip(4)) {
      if (line == 'm=application 9 UDP/DTLS/SCTP webrtc-datachannel' &&
          !inMedia) {
        inMedia = true;
      } else if (line == 'c=IN IP4 0.0.0.0' && inMedia && !connection) {
        connection = true;
      } else if (line.startsWith('a=candidate:') &&
          inMedia &&
          !attributes.containsKey('end-of-candidates')) {
        candidates.add(line);
      } else if (line.startsWith('a=')) {
        final colon = line.indexOf(':');
        final key = line.substring(2, colon < 0 ? line.length : colon);
        final value = colon < 0 ? '' : line.substring(colon + 1);
        final allowed = switch (key) {
          'msid-semantic' || 'extmap-allow-mixed' || 'group' => !inMedia,
          'ice-ufrag' || 'ice-pwd' || 'fingerprint' || 'setup' => true,
          'ice-options' => inMedia && value == 'trickle',
          'sctp-port' || 'max-message-size' || 'mid' => inMedia,
          'sendrecv' || 'end-of-candidates' => inMedia && colon < 0,
          _ => false,
        };
        if (!allowed || attributes.containsKey(key)) {
          throw const FormatException('Unexpected or repeated SDP attribute');
        }
        attributes[key] = value;
      } else {
        throw const FormatException('Unexpected SDP line');
      }
    }

    final mid = attributes['mid'] ?? '';
    final group = attributes['group'];
    final ufrag = attributes['ice-ufrag'] ?? '';
    final browser = attributes.containsKey('ice-options');
    if (!connection ||
        (!browser && !attributes.containsKey('end-of-candidates')) ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(mid) ||
        (group != null && group != 'BUNDLE $mid') ||
        attributes['sctp-port'] != '5000' ||
        attributes['setup'] != 'actpass' ||
        !RegExp(r'^[a-zA-Z0-9+/]{4,256}$').hasMatch(ufrag) ||
        !RegExp(r'^[a-zA-Z0-9+/]{22,256}$')
            .hasMatch(attributes['ice-pwd'] ?? '')) {
      throw const FormatException('Incomplete or unsupported loopback offer');
    }

    final fingerprint = attributes['fingerprint'] ?? '';
    const algorithm = 'sha-256 ';
    if (!fingerprint.startsWith(algorithm) ||
        !_fingerprint.hasMatch(fingerprint.substring(algorithm.length))) {
      throw const FormatException('Expected a SHA-256 certificate fingerprint');
    }
    final digest = Uint8List.fromList(
      fingerprint
          .substring(algorithm.length)
          .split(':')
          .map((b) => int.parse(b, radix: 16))
          .toList(),
    ).asUnmodifiableView();

    final size = attributes['max-message-size'] ?? '65536';
    if (!RegExp(r'^[0-9]{1,15}$').hasMatch(size)) {
      throw const FormatException('Invalid SCTP message limit');
    }
    final limit = int.parse(size);
    final ports = browser
        ? _browserPorts(candidates, ufrag)
        : {_parseCandidates(candidates, ufrag)};
    return LoopbackOffer._(
      Set.unmodifiable(ports),
      ufrag,
      digest,
      limit == 0 ? localLimit : min(localLimit, limit),
      mid,
      group != null,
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
    if (!_fingerprint.hasMatch(fingerprint)) {
      throw const FormatException('Invalid local certificate fingerprint');
    }
    final random = Random.secure();
    String token(int length) =>
        base64.encode(List.generate(length, (_) => random.nextInt(256)));
    final localUfrag = token(12);
    final password = token(24);
    final session = (random.nextInt(1 << 30) << 32) | random.nextInt(1 << 32);
    final lines = [
      'v=0',
      'o=- $session 1 IN IP4 127.0.0.1',
      's=-',
      't=0 0',
      'a=ice-lite',
      'a=fingerprint:sha-256 $fingerprint',
      if (_bundle) 'a=group:BUNDLE $_mid',
      'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
      'c=IN IP4 0.0.0.0',
      'a=setup:passive',
      'a=mid:$_mid',
      'a=sendrecv',
      'a=sctp-port:5000',
      'a=max-message-size:$localLimit',
      'a=ice-ufrag:$localUfrag',
      'a=ice-pwd:$password',
      'a=candidate:1 1 udp 2130706431 127.0.0.1 $port typ host',
      'a=end-of-candidates',
      '',
    ];
    return (ufrag: localUfrag, password: password, sdp: lines.join('\r\n'));
  }
}
