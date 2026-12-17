// Portions ported from pion/sdp v3.0.20 util.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of '../../sdp.dart';

/// RTP payload metadata. Empty fields in a lookup request are wildcards.
final class Codec {
  const Codec({
    this.payloadType = 0,
    this.name = '',
    this.clockRate = 0,
    this.encodingParameters = '',
    this.fmtp = '',
    this.rtcpFeedback = const [],
  });

  final int payloadType;
  final String name;
  final int clockRate;
  final String encodingParameters;
  final String fmtp;
  final List<String> rtcpFeedback;

  bool _matches(Codec wanted) =>
      (wanted.name.isEmpty ||
          wanted.name.toLowerCase() == name.toLowerCase()) &&
      (wanted.clockRate == 0 || wanted.clockRate == clockRate) &&
      (wanted.encodingParameters.isEmpty ||
          wanted.encodingParameters == encodingParameters) &&
      (wanted.fmtp.isEmpty || _equivalentFmtp(wanted.fmtp, fmtp));

  static bool _equivalentFmtp(String wanted, String actual) {
    // Pion sorts before trimming and preserves repeated parameters.
    final left = wanted.split(';')..sort();
    final right = actual.split(';')..sort();
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i].trim() != right[i].trim()) return false;
    }
    return true;
  }

  @override
  String toString() =>
      '$payloadType $name/$clockRate/$encodingParameters ($fmtp) [${rtcpFeedback.join(', ')}]';
}

extension CodecLookup on SessionDescription {
  /// Build a snapshot across all media sections, including the static
  /// assignments for PCMU, PCMA and G722. Malformed attributes are ignored.
  Map<int, Codec> getCodecMap() {
    final table = _CodecTable();
    for (final media in mediaDescriptions) {
      for (final attribute in media.attributes) {
        // Callers may store the entire line in the property key.
        table.add(attribute.toString());
      }
    }
    return table.build();
  }

  Codec getCodecForPayloadType(int payloadType) =>
      getCodecMap()[payloadType] ??
      (throw StateError('Payload type not found'));

  /// Preserve the request order and duplicates, skipping unknown types.
  List<Codec> getCodecsForPayloadTypes(Iterable<int> payloadTypes) {
    final codecs = getCodecMap();
    return [for (final type in payloadTypes) ?codecs[type]];
  }

  /// Match name, clock rate, encoding parameters and format parameters.
  /// If several payloads match, Dart uses their insertion order.
  int getPayloadTypeForCodec(Codec wanted) {
    for (final codec in getCodecMap().values) {
      if (codec._matches(wanted)) return codec.payloadType;
    }
    throw StateError('Codec not found');
  }
}

// A payload's metadata can be spread across multiple attributes and media
// sections. Each scalar keeps the first nonempty value seen for that payload.
final class _CodecFields {
  _CodecFields([this.name = '', this.rate = 0]);

  String name;
  int rate;
  String parameters = '';
  String fmtp = '';
  final feedback = <String>[];

  Codec build(int payloadType, Set<String> wildcard) => Codec(
    payloadType: payloadType,
    name: name,
    clockRate: rate,
    encodingParameters: parameters,
    fmtp: fmtp,
    // Retain explicit duplicates. Only wildcard feedback is deduplicated.
    rtcpFeedback: [...feedback, ...wildcard.difference(feedback.toSet())],
  );
}

final class _CodecTable {
  static final _header = RegExp(
    r'^(rtpmap|fmtp|rtcp-fb):([0-9]+|\*) (.*)$',
    dotAll: true,
  );
  static final _digits = RegExp(r'^[0-9]+$');

  final _fields = {
    0: _CodecFields('PCMU', 8000),
    8: _CodecFields('PCMA', 8000),
    9: _CodecFields('G722', 8000),
  };
  final _wildcard = <String>{};

  void add(String attribute) {
    final match = _header.firstMatch(attribute);
    if (match == null) return;
    final kind = match[1]!;
    final payload = match[2]!;
    final value = match[3]!;
    if (payload == '*') {
      if (kind == 'rtcp-fb') _wildcard.add(value);
      return;
    }
    final type = int.tryParse(payload, radix: 10);
    if (type == null || type > 0xff) return;
    switch (kind) {
      case 'rtpmap':
        if (value.contains(' ')) return;
        final parts = value.split('/');
        var rate = 0;
        if (parts.length > 1) {
          if (!_digits.hasMatch(parts[1])) return;
          final parsed = int.tryParse(parts[1], radix: 10);
          if (parsed == null || parsed > 0xffffffff) return;
          rate = parsed;
        }
        final codec = _fields[type] ??= _CodecFields();
        if (codec.name.isEmpty) codec.name = parts.first;
        if (codec.rate == 0) codec.rate = rate;
        if (codec.parameters.isEmpty && parts.length > 2) {
          codec.parameters = parts[2];
        }
      case 'fmtp':
        final codec = _fields[type] ??= _CodecFields();
        if (codec.fmtp.isEmpty) codec.fmtp = value;
      case 'rtcp-fb':
        final codec = _fields[type] ??= _CodecFields();
        codec.feedback.add(value);
    }
  }

  Map<int, Codec> build() => _fields.map(
    (type, fields) => MapEntry(type, fields.build(type, _wildcard)),
  );
}
