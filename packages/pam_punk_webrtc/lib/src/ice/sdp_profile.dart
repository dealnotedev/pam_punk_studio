import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../sdp.dart';
import 'candidate.dart';

const _maxSize = 32768;
const maxSdpCandidates = 64;
final _ufrag = RegExp(r'^[a-zA-Z0-9+/]{4,256}$');
final _password = RegExp(r'^[a-zA-Z0-9+/]{22,256}$');
final _fingerprint = RegExp(r'^(?:[a-fA-F0-9]{2}:){31}[a-fA-F0-9]{2}$');
final _mid = RegExp(r'^[a-zA-Z0-9_-]{1,32}$');
final _origin = RegExp(r'^o=[^ ]+ [0-9]+ [0-9]+ IN IP[46] [^ ]+$');
final _media = RegExp(r'^m=[^ ]+ [0-9]{1,5} [^ ]+ [^ ]+$');
final _connection = RegExp(r'^c=IN IP[46] [^ ]+$');
final _attribute = RegExp(r'^a=[a-zA-Z0-9_-]+(?::.*)?$');

/// The general SDP parser accepts missing origin fields, extra whitespace
/// and repeated media connections. Bound the input and check wire details
/// that would otherwise be lost during normalization.
SessionDescription parseDataSession(String input, {bool loopback = false}) {
  if (input.length > _maxSize ||
      input.contains(RegExp(r'[^\x20-\x7e\r\n]|\r(?!\n)'))) {
    throw const FormatException('Invalid SDP size or character range');
  }
  final lines = input.split(RegExp(r'\r?\n'));
  if (lines.last.isEmpty) lines.removeLast();
  if (lines.length < 5 ||
      lines.length > 128 ||
      lines.first != 'v=0' ||
      !_origin.hasMatch(lines[1]) ||
      !lines[2].startsWith('s=')) {
    throw const FormatException('Invalid SDP session');
  }
  var connections = 0;
  for (final line in lines.skip(3)) {
    if (_connection.hasMatch(line)) {
      connections++;
    } else if (_media.hasMatch(line)) {
      if (loopback && !line.startsWith('m=application 9 ')) {
        throw const FormatException('Invalid loopback media line');
      }
    } else if (line != 't=0 0' &&
        (!_attribute.hasMatch(line) ||
            line == 'a=ice-lite:' ||
            line == 'a=sendrecv:' ||
            line == 'a=end-of-candidates:')) {
      throw const FormatException('Unexpected SDP line');
    }
  }

  final session = SessionDescription.parse(
    input.endsWith('\n') ? input : '$input\r\n',
  );
  if (session.timeDescriptions.length != 1 ||
      session.mediaDescriptions.length != 1) {
    throw const FormatException('Expected one timing and one media section');
  }
  final media = session.mediaDescriptions.single;
  final name = media.mediaName;
  if (name.media != 'application' ||
      name.port.value == 0 ||
      name.protos.join('/') != 'UDP/DTLS/SCTP' ||
      name.formats.length != 1 ||
      name.formats.single != 'webrtc-datachannel') {
    throw const FormatException('Expected an active data channel section');
  }

  // A default connection address is never used as an ICE destination.
  final defaults = [
    ?session.connectionInformation,
    ?media.connectionInformation,
  ];
  if (defaults.isEmpty || defaults.length != connections) {
    throw const FormatException('Missing or repeated SDP connection line');
  }
  for (final connection in defaults) {
    final ip = InternetAddress.tryParse(connection.address?.address ?? '');
    if (ip == null ||
        (connection.addressType == 'IP4') !=
            (ip.type == InternetAddressType.IPv4)) {
      throw const FormatException('Invalid SDP connection address');
    }
  }
  if (loopback &&
      (session.origin.username != '-' ||
          session.origin.addressType != 'IP4' ||
          !const {
            '0.0.0.0',
            '127.0.0.1',
          }.contains(session.origin.unicastAddress) ||
          session.connectionInformation != null ||
          media.connectionInformation?.address?.address != '0.0.0.0')) {
    throw const FormatException('Invalid loopback SDP origin or connection');
  }
  return session;
}

bool _validCredentials(String ufrag, String password) =>
    _ufrag.hasMatch(ufrag) && _password.hasMatch(password);

/// Check the effective attributes after applying the peer's scope rules.
({
  String mid,
  bool bundle,
  String ufrag,
  String password,
  Uint8List fingerprint,
  int maxMessageSize,
})
parseDataAttributes(
  Map<String, String> attributes, {
  required int localLimit,
  bool loopback = false,
}) {
  final mid = attributes['mid'] ?? '';
  final group = attributes['group'];
  final ufrag = attributes['ice-ufrag'] ?? '';
  final password = attributes['ice-pwd'] ?? '';
  if (!_mid.hasMatch(mid) ||
      (group != null && group != 'BUNDLE $mid') ||
      attributes['sctp-port'] != '5000' ||
      attributes['setup'] != 'actpass' ||
      !_validCredentials(ufrag, password)) {
    throw const FormatException('Incomplete or unsupported data channel offer');
  }
  final fingerprint = (attributes['fingerprint'] ?? '').split(' ');
  if (fingerprint.length != 2 ||
      (loopback ? fingerprint.first : fingerprint.first.toLowerCase()) !=
          'sha-256' ||
      !_fingerprint.hasMatch(fingerprint.last)) {
    throw const FormatException('Expected a SHA-256 certificate fingerprint');
  }
  final digest = Uint8List.fromList(
    fingerprint.last.split(':').map((b) => int.parse(b, radix: 16)).toList(),
  ).asUnmodifiableView();
  final size = attributes['max-message-size'] ?? '65536';
  if (size.length > (loopback ? 15 : 18) ||
      !RegExp(r'^[0-9]+$').hasMatch(size)) {
    throw const FormatException('Invalid SCTP message size');
  }
  final limit = int.parse(size);
  return (
    mid: mid,
    bundle: group != null,
    ufrag: ufrag,
    password: password,
    fingerprint: digest,
    maxMessageSize: limit == 0 ? localLimit : min(localLimit, limit),
  );
}

/// Build a fresh passive answer. Never reflect untrusted offer extensions.
String createDataAnswer({
  required String mid,
  required bool bundle,
  required String ufrag,
  required String password,
  required String fingerprint,
  required List<IceCandidate> candidates,
  required int maxMessageSize,
  required bool lite,
  bool loopback = false,
  bool trickle = false,
  bool renomination = false,
}) {
  if (!_mid.hasMatch(mid) ||
      !_fingerprint.hasMatch(fingerprint) ||
      !_validCredentials(ufrag, password)) {
    throw const FormatException('Invalid local ICE or DTLS credentials');
  }
  if (candidates.isEmpty ||
      candidates.length > maxSdpCandidates ||
      candidates.any(
        (c) =>
            c.component != 1 ||
            c.type == IceCandidateType.prflx ||
            (c.extensions['ufrag'] != null && c.extensions['ufrag'] != ufrag),
      )) {
    throw const FormatException('Invalid local candidate list');
  }
  final session = SessionDescription(
    origin: Origin(
      sessionId: newSessionId(),
      sessionVersion: BigInt.one,
      unicastAddress: loopback ? '127.0.0.1' : '0.0.0.0',
    ),
    timeDescriptions: [TimeDescription(Timing(BigInt.zero, BigInt.zero))],
  );
  if (lite) session.withPropertyAttribute(attrKeyIceLite);
  if (trickle) session.withIceTrickleAdvertised();
  if (renomination) session.withIceRenomination();
  session.withFingerprint('sha-256', fingerprint);
  if (bundle) session.withValueAttribute(attrKeyGroup, 'BUNDLE $mid');
  final media =
      MediaDescription(
          mediaName: MediaName(
            media: 'application',
            port: const RangedPort(9),
            protos: const ['UDP', 'DTLS', 'SCTP'],
            formats: const ['webrtc-datachannel'],
          ),
          connectionInformation: const ConnectionInformation(
            address: Address('0.0.0.0'),
          ),
        )
        ..withValueAttribute(
          attrKeyConnectionSetup,
          ConnectionRole.passive.name,
        )
        ..withValueAttribute(attrKeyMid, mid)
        ..withPropertyAttribute(attrKeySendRecv)
        ..withValueAttribute('sctp-port', '5000')
        ..withValueAttribute('max-message-size', '$maxMessageSize')
        ..withIceCredentials(ufrag, password);
  for (final candidate in candidates) {
    media.withCandidate(candidate.toSdp().substring('a=candidate:'.length));
  }
  media.withPropertyAttribute(attrKeyEndOfCandidates);
  final output = session.withMedia(media).marshal();
  if (output.length > _maxSize) {
    throw const FormatException('SDP answer too large');
  }
  return output;
}
