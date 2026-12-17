// Portions ported from pion/sdp v3.0.20 direction.go and extmap.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of '../../sdp.dart';

const defExtMapValueAbsSendTime = 1;
const defExtMapValueTransportCc = 2;
const defExtMapValueSdesMid = 3;
const defExtMapValueSdesRtpStreamId = 4;

const absSendTimeUri =
    'http://www.webrtc.org/experiments/rtp-hdrext/abs-send-time';
const transportCcUri =
    'http://www.ietf.org/id/draft-holmer-rmcat-transport-wide-cc-extensions-01';
const sdesMidUri = 'urn:ietf:params:rtp-hdrext:sdes:mid';
const sdesRtpStreamIdUri = 'urn:ietf:params:rtp-hdrext:sdes:rtp-stream-id';
const sdesRepairRtpStreamIdUri =
    'urn:ietf:params:rtp-hdrext:sdes:repaired-rtp-stream-id';
const audioLevelUri = 'urn:ietf:params:rtp-hdrext:ssrc-audio-level';

enum Direction {
  unknown(''),
  sendRecv(attrKeySendRecv),
  sendOnly(attrKeySendOnly),
  recvOnly(attrKeyRecvOnly),
  inactive(attrKeyInactive);

  const Direction(this._token);
  final String _token;

  static Direction parse(String raw) => switch (raw) {
    attrKeySendRecv => sendRecv,
    attrKeySendOnly => sendOnly,
    attrKeyRecvOnly => recvOnly,
    attrKeyInactive => inactive,
    _ => throw const FormatException('Invalid SDP direction'),
  };

  @override
  String toString() => _token;
}

/// A single RTP header extension mapping, including its optional direction.
final class ExtMap {
  const ExtMap({
    required this.value,
    this.direction = Direction.unknown,
    this.uri,
    this.extAttr,
  });

  final int value;
  final Direction direction;
  final String? uri;
  final String? extAttr;

  String get name => attrKeyExtMap;

  // strings.Fields treats the Unicode White_Space set as separators.
  static final _field = RegExp(
    r'[^\u0009-\u000d \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+',
  );
  static final _positiveId = RegExp(r'^\+?[0-9]+$');

  /// Parse the complete `extmap:...` attribute. Pion accepts any prefix
  /// before the first colon and emits the standard name on serialization.
  factory ExtMap.parse(String raw) {
    final colon = raw.indexOf(':');
    if (colon < 0) throw const FormatException('Missing extmap separator');
    final fields = _field
        .allMatches(raw, colon + 1)
        .take(4)
        .map((field) => field[0]!)
        .toList();
    if (fields.length < 2) {
      throw const FormatException('Expected extmap ID and URI');
    }
    final parts = fields.first.split('/');
    final id = _positiveId.hasMatch(parts.first)
        ? int.tryParse(parts.first, radix: 10)
        : null;
    // The v3.0.20 implementation checks 246, despite its error text.
    if (id == null || id < 1 || id > 246) {
      throw const FormatException('Expected extmap ID in the range 1-246');
    }
    return ExtMap(
      value: id,
      direction: parts.length == 2
          ? Direction.parse(parts.last)
          : Direction.unknown,
      uri: _parseUri(fields[1]),
      extAttr: fields.length == 3 ? fields.last : null,
    );
  }

  String get _body => [
    direction == Direction.unknown ? '$value' : '$value/$direction',
    ?uri,
    ?extAttr,
  ].join(' ');

  Attribute clone() => Attribute(name, _body);
  String marshal() => '$name:$_body';

  @override
  String toString() => marshal();
}
