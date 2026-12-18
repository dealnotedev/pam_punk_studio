import 'dart:typed_data';

import '../sctp/packet.dart' show sctpMessageLimit;
import 'candidate.dart';
import 'sdp_profile.dart';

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

  factory DataOffer.parse(String sdp) {
    final description = parseDataSession(sdp);
    final session = <String, String>{};
    final media = <String, String>{};
    final candidateLines = <String>[];
    for (final (inMedia, attributes) in [
      (false, description.attributes),
      (true, description.mediaDescriptions.single.attributes),
    ]) {
      final attrs = inMedia ? media : session;
      for (final attribute in attributes) {
        final key = attribute.key;
        final value = attribute.value;
        switch (key) {
          case 'candidate':
            if (!inMedia ||
                media.containsKey('end-of-candidates') ||
                candidateLines.length >= maxSdpCandidates) {
              throw const FormatException('Unexpected SDP candidate');
            }
            candidateLines.add('a=$attribute');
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
          case 'sctp-port' ||
              'mid' ||
              'max-message-size' ||
              'end-of-candidates':
            if (!inMedia) {
              throw const FormatException('Expected media attribute');
            }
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
        if (attrs.containsKey(key) || flag != value.isEmpty) {
          throw const FormatException(
            'Missing, repeated or malformed attribute',
          );
        }
        attrs[key] = value;
      }
    }

    // Media-level credentials and fingerprints override session defaults.
    final attrs = {...session, ...media};
    final remote = parseDataAttributes(attrs, localLimit: sctpMessageLimit);
    final options = (attrs['ice-options'] ?? '').toLowerCase().split(' ');
    final trickle = options.contains('trickle');
    final endOfCandidates = media.containsKey('end-of-candidates');
    final candidates = <IceCandidate>[];
    for (final line in candidateLines) {
      final candidate = IceCandidate.parse(line, ufrag: remote.ufrag);
      // Pion also advertises a redundant component 2 for RTCP.
      if (candidate.component == 1) {
        candidates.add(candidate);
      }
    }
    if (candidates.isEmpty && (!trickle || endOfCandidates)) {
      throw const FormatException('Expected a component 1 ICE candidate');
    }
    return DataOffer._(
      ufrag: remote.ufrag,
      password: remote.password,
      iceLite: session.containsKey('ice-lite'),
      trickle: trickle,
      renomination: options.contains('renomination'),
      endOfCandidates: endOfCandidates,
      candidates: List.unmodifiable(candidates),
      fingerprint: remote.fingerprint,
      maxMessageSize: remote.maxMessageSize,
      mid: remote.mid,
      bundle: remote.bundle,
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
  }) => createDataAnswer(
    mid: _mid,
    bundle: _bundle,
    ufrag: ufrag,
    password: password,
    fingerprint: fingerprint,
    candidates: candidates,
    maxMessageSize: sctpMessageLimit,
    lite: lite,
    trickle: trickle,
    renomination: renomination,
  );
}
