// Adapted from pion/sdp v3.0.20 description types and marshal.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of '../../sdp.dart';

/// One SDP session with independent, ordered attribute and media lists.
///
/// The general parser follows Pion, including partial documents and some
/// nonstandard field orders. Apply the signaling profile before using a
/// description for a connection. Use [marshal] explicitly to access the
/// wire text, which can contain credentials.
final class SessionDescription {
  SessionDescription({
    this.raw = false,
    this.version = 0,
    required this.origin,
    this.sessionName = '-',
    this.sessionInformation,
    this.uri,
    this.emailAddress,
    this.phoneNumber,
    this.connectionInformation,
    List<Bandwidth>? bandwidth,
    List<TimeDescription>? timeDescriptions,
    List<TimeZone>? timeZones,
    this.encryptionKey,
    List<Attribute>? attributes,
    List<MediaDescription>? mediaDescriptions,
  }) : bandwidth = [...?bandwidth],
       timeDescriptions = [...?timeDescriptions],
       timeZones = [...?timeZones],
       attributes = [...?attributes],
       mediaDescriptions = [...?mediaDescriptions];

  /// Creates a JSEP session with a random 63-bit ID and a Unix time version.
  factory SessionDescription.jsep({bool identity = false}) {
    return SessionDescription(
      origin: Origin(
        sessionId: newSessionId(),
        sessionVersion: BigInt.from(
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      ),
      timeDescriptions: [TimeDescription(Timing(BigInt.zero, BigInt.zero))],
      attributes: [if (identity) const Attribute('identity')],
    );
  }

  /// Throws [FormatException] on invalid syntax.
  factory SessionDescription.parse(String text) => _SdpParser(text).parse();

  /// Decodes UTF-8. Set [raw] to preserve arbitrary bytes in the same way as
  /// a Go string, mapping each octet to a single code unit in every field.
  factory SessionDescription.fromBytes(List<int> bytes, {bool raw = false}) {
    if (raw) return _SdpParser(latin1.decode(bytes), raw: true).parse();
    // utf8.decode would silently discard the BOM, unlike the reference.
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      throw const FormatException('Unexpected SDP byte order mark');
    }
    return SessionDescription.parse(utf8.decode(bytes));
  }

  /// When true, fields are byte strings and [marshalBytes] writes one
  /// byte per code unit. Text supplied in this mode must fit in 0..255.
  final bool raw;
  int version;
  Origin origin;
  String sessionName;
  String? sessionInformation;
  String? uri;
  String? emailAddress;
  String? phoneNumber;
  ConnectionInformation? connectionInformation;
  final List<Bandwidth> bandwidth;
  final List<TimeDescription> timeDescriptions;
  final List<TimeZone> timeZones;
  String? encryptionKey;
  final List<Attribute> attributes;
  final List<MediaDescription> mediaDescriptions;

  /// First matching session attribute, empty for a flag and null if absent.
  String? attribute(String key) => _attribute(attributes, key);

  void _writeLines(void Function(String, Object?) line) {
    line('v', version);
    line('o', origin);
    line('s', sessionName);
    line('i', sessionInformation);
    line('u', uri);
    line('e', emailAddress);
    line('p', phoneNumber);
    line('c', connectionInformation);
    for (final b in bandwidth) {
      line('b', b);
    }
    for (final time in timeDescriptions) {
      line('t', time.timing);
      for (final repeat in time.repeatTimes) {
        line('r', repeat);
      }
    }
    if (timeZones.isNotEmpty) line('z', timeZones.join(' '));
    line('k', encryptionKey);
    for (final a in attributes) {
      line('a', a);
    }
    for (final media in mediaDescriptions) {
      line('m', media.mediaName);
      line('i', media.mediaTitle);
      line('c', media.connectionInformation);
      for (final b in media.bandwidth) {
        line('b', b);
      }
      line('k', media.encryptionKey);
      for (final a in media.attributes) {
        line('a', a);
      }
    }
  }

  /// Emits SDP in canonical field order with CRLF after every line.
  String marshal() {
    final output = StringBuffer();
    _writeLines((key, value) {
      if (value != null) output.write('$key=$value\r\n');
    });
    return output.toString();
  }

  Uint8List marshalBytes() =>
      raw ? latin1.encode(marshal()) : utf8.encode(marshal());

  /// Pion v3.0.20's allocation estimate in bytes. Its MediaName.marshalSize
  /// omits one separator per empty list even though marshal emits it.
  /// Use marshalBytes().length for the actual wire length in that case.
  int marshalSize() {
    var size = 0;
    _writeLines((key, value) {
      if (value == null) return;
      final text = value.toString();
      size += 4 + (raw ? text.length : utf8.encode(text).length);
      if (value is MediaName) {
        if (value.formats.isEmpty) size--;
        if (value.protos.isEmpty) size--;
      }
      if (value is ConnectionInformation && value.address != null) {
        // Pion sizes TTL and range as unsigned even on a manually built
        // multicast address with a negative value.
        for (final n in [value.address!.ttl, value.address!.range]) {
          if (n != null && n < 0) size += 20 - n.toString().length;
        }
      }
    });
    return size;
  }
}

final class Origin {
  Origin({
    this.username = '-',
    required this.sessionId,
    required this.sessionVersion,
    this.networkType = 'IN',
    this.addressType = 'IP4',
    this.unicastAddress = '0.0.0.0',
  });

  String username;
  BigInt sessionId;
  BigInt sessionVersion;
  String networkType;
  String addressType;
  String unicastAddress;

  @override
  String toString() =>
      '$username ${_uint64(sessionId)} ${_uint64(sessionVersion)} '
      '$networkType $addressType $unicastAddress';
}

// Keep the upper half of the uint64 domain exact on the Dart VM.
BigInt _uint64(BigInt value) {
  if (value.isNegative || value.bitLength > 64) {
    throw ArgumentError.value(
      value,
      'value',
      'Expected an unsigned 64-bit integer',
    );
  }
  return value;
}

final class ConnectionInformation {
  const ConnectionInformation({
    this.networkType = 'IN',
    this.addressType = 'IP4',
    this.address,
  });

  final String networkType;
  final String addressType;
  final Address? address;

  @override
  String toString() => address == null
      ? '$networkType $addressType'
      : '$networkType $addressType $address';
}

/// Pion keeps a parsed multicast suffix in [address]. [ttl] and [range]
/// allow callers to add the suffix when constructing a new description.
final class Address {
  const Address(this.address, {this.ttl, this.range});

  final String address;
  final int? ttl;
  final int? range;

  @override
  String toString() => [address, ?ttl, ?range].join('/');
}

final class Bandwidth {
  const Bandwidth(this.type, this.bandwidth, {this.experimental = false});

  final String type;
  final BigInt bandwidth;
  final bool experimental;

  @override
  String toString() => '${experimental ? "X-" : ""}$type:${_uint64(bandwidth)}';
}

final class TimeDescription {
  TimeDescription(this.timing, {List<RepeatTime>? repeatTimes})
    : repeatTimes = [...?repeatTimes];

  final Timing timing;
  final List<RepeatTime> repeatTimes;
}

final class Timing {
  const Timing(this.startTime, this.stopTime);

  final BigInt startTime;
  final BigInt stopTime;

  @override
  String toString() => '${_uint64(startTime)} ${_uint64(stopTime)}';
}

final class RepeatTime {
  RepeatTime(this.interval, this.duration, {List<int>? offsets})
    : offsets = [...?offsets];

  final int interval;
  final int duration;
  final List<int> offsets;

  @override
  String toString() => [interval, duration, ...offsets].join(' ');
}

final class TimeZone {
  const TimeZone(this.adjustmentTime, this.offset);

  final BigInt adjustmentTime;
  final int offset;

  @override
  String toString() => '${_uint64(adjustmentTime)} $offset';
}

final class Attribute {
  const Attribute(this.key, [this.value = '']);

  factory Attribute.parse(String text) {
    final colon = text.indexOf(':');
    if (colon <= 0) return Attribute(text);
    return Attribute(text.substring(0, colon), text.substring(colon + 1));
  }

  final String key;
  final String value;

  bool get isIceCandidate => key == 'candidate';

  @override
  String toString() => value.isEmpty ? key : '$key:$value';
}

String? _attribute(List<Attribute> attributes, String key) {
  for (final attribute in attributes) {
    if (attribute.key == key) return attribute.value;
  }
  return null;
}

final class MediaDescription {
  MediaDescription({
    required this.mediaName,
    this.mediaTitle,
    this.connectionInformation,
    List<Bandwidth>? bandwidth,
    this.encryptionKey,
    List<Attribute>? attributes,
  }) : bandwidth = [...?bandwidth],
       attributes = [...?attributes];

  /// Pion accepts the second argument for compatibility and ignores it.
  factory MediaDescription.jsep(
    String codecType, [
    List<String> protocols = const [],
  ]) => MediaDescription(
    mediaName: MediaName(
      media: codecType,
      port: const RangedPort(9),
      protos: const ['UDP', 'TLS', 'RTP', 'SAVPF'],
    ),
    connectionInformation: const ConnectionInformation(
      address: Address('0.0.0.0'),
    ),
  );

  MediaName mediaName;
  String? mediaTitle;
  ConnectionInformation? connectionInformation;
  final List<Bandwidth> bandwidth;
  String? encryptionKey;
  final List<Attribute> attributes;

  /// Does not inherit session defaults.
  String? attribute(String key) => _attribute(attributes, key);
}

final class MediaName {
  MediaName({
    required this.media,
    required this.port,
    required List<String> protos,
    List<String>? formats,
  }) : protos = [...protos],
       formats = [...?formats];

  String media;
  RangedPort port;
  final List<String> protos;
  final List<String> formats;

  @override
  String toString() => '$media $port ${protos.join("/")} ${formats.join(" ")}';
}

final class RangedPort {
  const RangedPort(this.value, {this.range});

  final int value;
  final int? range;

  @override
  String toString() => range == null ? '$value' : '$value/$range';
}
