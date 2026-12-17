import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../sctp/packet.dart' show sctpMessageLimit;
import 'candidate.dart';

/// A data-only WebRTC offer. With trickle ICE the initial candidate list
/// may be empty until the peer signals further candidates.
final class DataOffer {
  DataOffer._({
    required this.ufrag,
    required this.password,
    required this.iceLite,
    required this.trickle,
    required this.renomination,
    required this.endOfCandidates,
    required this.candidates,
    required this.fingerprint,
    required this.maxMessageSize,
    required this._mid,
    required this._bundle,
  });

  final String ufrag;
  final String password;
  final bool iceLite;
  final bool trickle;
  final bool renomination;
  final bool endOfCandidates;
  final List<IceCandidate> candidates;
  final Uint8List fingerprint;
  final int maxMessageSize;
  final String _mid;
  final bool _bundle;

  static const _maxCandidates = 64;
  static final _ufrag = RegExp(r'^[a-zA-Z0-9+/]{4,256}$');
  static final _password = RegExp(r'^[a-zA-Z0-9+/]{22,256}$');
  static final _fingerprint = RegExp(
    r'^(?:[a-fA-F0-9]{2}:){31}[a-fA-F0-9]{2}$',
  );
  static final _media = RegExp(
    r'^m=application ([0-9]{1,5}) UDP/DTLS/SCTP webrtc-datachannel$',
  );
  static final _attribute = RegExp(r'^a=([a-zA-Z0-9_-]+)(?::(.*))?$');
  static final _connection = RegExp(r'^c=IN IP(4|6) ([^ ]+)$');

  factory DataOffer.parse(String sdp) {
    if (sdp.length > 32768 ||
        sdp.contains(RegExp(r'[^\x20-\x7e\r\n]|\r(?!\n)'))) {
      throw const FormatException('Invalid SDP size or character range');
    }
    final lines = sdp.split(RegExp(r'\r?\n'));
    if (lines.last.isEmpty) lines.removeLast();
    if (lines.length < 5 ||
        lines.length > 128 ||
        lines.first != 'v=0' ||
        !RegExp(r'^o=[^ ]+ [0-9]+ [0-9]+ IN IP[46] [^ ]+$')
            .hasMatch(lines[1]) ||
        !lines[2].startsWith('s=')) {
      throw const FormatException('Invalid SDP session');
    }

    final session = <String, String>{};
    final media = <String, String>{};
    final candidateLines = <String>[];
    var timing = false;
    var inMedia = false;
    for (final line in lines.skip(3)) {
      if (line == 't=0 0' && !inMedia && !timing) {
        timing = true;
        continue;
      }
      if (line.startsWith('m=')) {
        final match = _media.firstMatch(line);
        final port = match == null ? 0 : int.parse(match[1]!);
        if (!timing || inMedia || port == 0 || port > 65535) {
          throw const FormatException(
            'Expected one active data channel section',
          );
        }
        inMedia = true;
        continue;
      }
      final attrs = inMedia ? media : session;
      if (line.startsWith('c=')) {
        // An SDP default connection address is never a transport destination.
        final match = _connection.firstMatch(line);
        final ip = match == null ? null : InternetAddress.tryParse(match[2]!);
        if (ip == null ||
            (match![1] == '4') != (ip.type == InternetAddressType.IPv4) ||
            attrs.containsKey('connection-address')) {
          throw const FormatException('Invalid SDP connection line');
        }
        attrs['connection-address'] = ip.address;
        continue;
      }
      final attribute = _attribute.firstMatch(line);
      if (attribute == null || !timing) {
        throw const FormatException('Unexpected SDP line');
      }
      final key = attribute[1]!;
      final value = attribute[2];
      switch (key) {
        case 'candidate':
          if (!inMedia ||
              media.containsKey('end-of-candidates') ||
              candidateLines.length >= _maxCandidates) {
            throw const FormatException('Unexpected SDP candidate');
          }
          candidateLines.add(line);
          continue;
        case 'ice-mismatch' ||
            'inactive' ||
            'sendonly' ||
            'recvonly' ||
            'bundle-only' ||
            'sctpmap' ||
            'crypto':
          throw const FormatException('Unsupported data channel offer');
        case 'ice-lite' || 'group':
          if (inMedia) {
            throw const FormatException('Expected session attribute');
          }
        case 'sctp-port' || 'mid' || 'max-message-size' || 'end-of-candidates':
          if (!inMedia) throw const FormatException('Expected media attribute');
        case 'setup' ||
            'ice-ufrag' ||
            'ice-pwd' ||
            'fingerprint' ||
            'sendrecv' ||
            'ice-options':
          break;
        default:
          // Ignore unknown extensions that do not affect data negotiation.
          continue;
      }
      final flag = const {
        'ice-lite',
        'sendrecv',
        'end-of-candidates',
      }.contains(key);
      if (attrs.containsKey(key) || flag != (value == null) || value == '') {
        throw const FormatException('Missing, repeated or malformed attribute');
      }
      attrs[key] = value ?? '';
    }

    // Media-level credentials and fingerprints override session defaults.
    final attrs = {...session, ...media};
    final mid = attrs['mid'] ?? '';
    final group = session['group'];
    final ufrag = attrs['ice-ufrag'] ?? '';
    final password = attrs['ice-pwd'] ?? '';
    if (!inMedia ||
        !attrs.containsKey('connection-address') ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(mid) ||
        (group != null && group != 'BUNDLE $mid') ||
        attrs['sctp-port'] != '5000' ||
        attrs['setup'] != 'actpass' ||
        !_ufrag.hasMatch(ufrag) ||
        !_password.hasMatch(password)) {
      throw const FormatException(
        'Incomplete or unsupported data channel offer',
      );
    }

    final fingerprint = (attrs['fingerprint'] ?? '').split(' ');
    if (fingerprint.length != 2 ||
        fingerprint.first.toLowerCase() != 'sha-256' ||
        !_fingerprint.hasMatch(fingerprint.last)) {
      throw const FormatException('Expected a SHA-256 certificate fingerprint');
    }
    final digest = Uint8List.fromList(
      fingerprint.last.split(':').map((b) => int.parse(b, radix: 16)).toList(),
    ).asUnmodifiableView();
    final size = attrs['max-message-size'] ?? '65536';
    if (!RegExp(r'^[0-9]{1,18}$').hasMatch(size)) {
      throw const FormatException('Invalid SCTP message size');
    }
    final limit = int.parse(size);
    final options = (attrs['ice-options'] ?? '').toLowerCase().split(' ');
    final trickle = options.contains('trickle');
    final endOfCandidates = media.containsKey('end-of-candidates');
    final candidates = <IceCandidate>[];
    for (final line in candidateLines) {
      final candidate = IceCandidate.parse(line, ufrag: ufrag);
      // Pion also advertises a redundant component 2 for RTCP.
      if (candidate.component == 1) {
        candidates.add(candidate);
      }
    }
    if (candidates.isEmpty && (!trickle || endOfCandidates)) {
      throw const FormatException('Expected a component 1 ICE candidate');
    }
    return DataOffer._(
      ufrag: ufrag,
      password: password,
      iceLite: session.containsKey('ice-lite'),
      trickle: trickle,
      renomination: options.contains('renomination'),
      endOfCandidates: endOfCandidates,
      candidates: List.unmodifiable(candidates),
      fingerprint: digest,
      maxMessageSize: limit == 0
          ? sctpMessageLimit
          : min(sctpMessageLimit, limit),
      mid: mid,
      bundle: group != null,
    );
  }

  /// Advertise gathered candidates for the current local ICE generation.
  /// A peer-reflexive candidate is learned during checks and never advertised.
  String answer({
    required String ufrag,
    required String password,
    required List<IceCandidate> candidates,
    required String fingerprint,
    bool lite = false,
    bool renomination = false,
  }) {
    if (!_fingerprint.hasMatch(fingerprint) ||
        !_ufrag.hasMatch(ufrag) ||
        ufrag.length > 32 ||
        !_password.hasMatch(password)) {
      throw const FormatException('Invalid local ICE or DTLS credentials');
    }
    if (candidates.isEmpty ||
        candidates.length > _maxCandidates ||
        candidates.any(
          (c) =>
              c.component != 1 ||
              c.type == IceCandidateType.prflx ||
              (c.extensions['ufrag'] != null && c.extensions['ufrag'] != ufrag),
        )) {
      throw const FormatException('Invalid local candidate list');
    }
    final random = Random.secure();
    final session = (random.nextInt(1 << 30) << 32) | random.nextInt(1 << 32);
    final options = [if (trickle) 'trickle', if (renomination) 'renomination'];
    final sdp = [
      'v=0',
      'o=- $session 1 IN IP4 0.0.0.0',
      's=-',
      't=0 0',
      if (lite) 'a=ice-lite',
      if (options.isNotEmpty) 'a=ice-options:${options.join(" ")}',
      'a=fingerprint:sha-256 $fingerprint',
      if (_bundle) 'a=group:BUNDLE $_mid',
      'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
      'c=IN IP4 0.0.0.0',
      'a=setup:passive',
      'a=mid:$_mid',
      'a=sendrecv',
      'a=sctp-port:5000',
      'a=max-message-size:$sctpMessageLimit',
      'a=ice-ufrag:$ufrag',
      'a=ice-pwd:$password',
      for (final candidate in candidates) candidate.toSdp(),
      'a=end-of-candidates',
      '',
    ].join('\r\n');
    if (sdp.length > 32768) throw const FormatException('SDP answer too large');
    return sdp;
  }
}
