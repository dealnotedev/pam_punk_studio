// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'message.dart';

enum StunDecodeIssue {
  header,
  cookie,
  length,
  type,
  attribute,
  order,
  duplicate,
  role,
}

/// Structured wire errors without embedding a potentially sensitive packet.
final class StunDecodeException extends FormatException {
  const StunDecodeException(
    this.issue,
    String detail, {
    this.attributeType,
    int? at,
  }) : super(detail, null, at);
  final StunDecodeIssue issue;
  final int? attributeType;
  bool get isInvalidCookie => issue == StunDecodeIssue.cookie;
}

/// RFC 8489 interleaves the 12 method bits and two class bits.
final class StunMessageType {
  StunMessageType(this.method, this.messageClass) {
    RangeError.checkValueInInterval(method, 0, 4095, 'method');
  }

  factory StunMessageType.fromValue(int value) {
    RangeError.checkValueInInterval(value, 0, 0x3fff, 'value');
    return StunMessageType(
      (value & 0xf) | ((value >> 1) & 0x70) | ((value >> 2) & 0xf80),
      StunClass.values[((value >> 4) & 1) | ((value >> 7) & 2)],
    );
  }

  final int method;
  final StunClass messageClass;

  int get value =>
      (method & 0xf) |
      ((method & 0x70) << 1) |
      ((method & 0xf80) << 2) |
      ((messageClass.index & 1) << 4) |
      ((messageClass.index & 2) << 7);

  @override
  int get hashCode => value;

  @override
  bool operator ==(Object other) =>
      other is StunMessageType && other.value == value;

  @override
  String toString() => '${StunMethod.name(method)} ${messageClass.name}';
}

/// A framing-only view for extensions and wire diagnostics. No authentication,
/// typed length or uniqueness guarantees. The original [bytes] include padding
/// and any trailing attributes dropped from [attributes] after integrity.
/// Pass through [validate] before use by ICE or the transaction client.
final class StunRawMessage {
  StunRawMessage._(this.type, this.bytes, this.attributes, this._validOrder);

  factory StunRawMessage({
    int method = StunMethod.binding,
    StunClass messageClass = StunClass.request,
    Uint8List? transactionId,
    Iterable<StunAttribute> attributes = const [],
  }) => StunMessage._encode(
    method: method,
    messageClass: messageClass,
    transactionId: transactionId,
    attributes: attributes,
    strict: false,
  );

  final StunMessageType type;
  final Uint8List bytes;
  final List<StunAttribute> attributes;
  final bool _validOrder;
  int get length => ByteData.sublistView(bytes).getUint16(2);
  int get frameLength => _header + length;
  Uint8List get transactionId =>
      Uint8List.sublistView(bytes, 8, _header).asUnmodifiableView();

  /// Cookie-only discriminator matching pion/stun.IsMessage. Applications
  /// multiplexing other protocols should use [StunMessage.isMessage].
  static bool isMessage(Uint8List data) =>
      data.length >= _header &&
      ByteData.sublistView(data).getUint32(4) == _cookie;

  factory StunRawMessage.decode(Uint8List data, {bool allowTrailing = false}) =>
      StunRawMessage._decode(data, allowTrailing: allowTrailing, pion: false);

  /// Mirrors Pion Decode on captured bytes. The two unassigned high bits are
  /// ignored when interpreting the type. Only the declared frame is parsed,
  /// while [bytes] preserves the complete input. [strict] mirrors Pion
  /// ReadFrom's additional rejection of type zero.
  factory StunRawMessage.decodePion(Uint8List data, {bool strict = false}) {
    final raw = StunRawMessage._decode(data, allowTrailing: true, pion: true);
    if (strict && raw.type.value == 0) {
      throw const StunDecodeException(
        StunDecodeIssue.type,
        'Reserved STUN type',
        at: 0,
      );
    }
    return raw;
  }

  factory StunRawMessage._decode(
    Uint8List data, {
    required bool allowTrailing,
    required bool pion,
  }) {
    if (data.length < _header || (!pion && data.first & 0xc0 != 0)) {
      throw const StunDecodeException(
        StunDecodeIssue.header,
        'Invalid STUN header',
      );
    }
    final fields = ByteData.sublistView(data);
    if (fields.getUint32(4) != _cookie) {
      throw const StunDecodeException(
        StunDecodeIssue.cookie,
        'Invalid STUN magic cookie',
        at: 4,
      );
    }
    final end = _header + fields.getUint16(2);
    if (end > data.length ||
        (!allowTrailing && end != data.length) ||
        end % 4 != 0) {
      throw const StunDecodeException(
        StunDecodeIssue.length,
        'Invalid STUN length',
        at: 2,
      );
    }
    return StunRawMessage._parse(
      data.sublist(0, pion ? data.length : end).asUnmodifiableView(),
    );
  }

  factory StunRawMessage._parse(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final type = StunMessageType.fromValue(data.getUint16(0) & 0x3fff);
    final frameEnd = _header + data.getUint16(2);
    final attributes = <StunAttribute>[];
    var order = true;
    var sha1Seen = false;
    var sha256Seen = false;
    for (var offset = _header; offset < frameEnd;) {
      final rawType = data.getUint16(offset);
      // Early MS-TURN implementations used the draft type number.
      final kind = rawType == 0x8020 ? StunAttr.xorMappedAddress : rawType;
      final size = data.getUint16(offset + 2);
      final start = offset + 4;
      final end = start + size;
      offset = (end + 3) & ~3;
      if (offset > frameEnd) {
        throw StunDecodeException(
          StunDecodeIssue.attribute,
          'Truncated STUN attribute',
          attributeType: kind,
          at: start,
        );
      }
      if ((sha1Seen && kind != _mi256 && kind != _fp) ||
          (sha256Seen && kind != _fp)) {
        order = false;
        continue;
      }
      if (kind == _fp && end != frameEnd) order = false;
      if (kind == _mi) sha1Seen = true;
      if (kind == _mi256) sha256Seen = true;
      attributes.add(
        StunAttribute._(
          kind,
          Uint8List.sublistView(bytes, start, end).asUnmodifiableView(),
        ),
      );
    }
    return StunRawMessage._(type, bytes, List.unmodifiable(attributes), order);
  }

  /// Validate syntax and ordering. Integrity and fingerprint still require the
  /// caller's key and policy, as with [StunMessage.decode].
  StunMessage validate() {
    if (bytes.first & 0xc0 != 0) {
      throw const StunDecodeException(
        StunDecodeIssue.header,
        'Reserved STUN header bits',
      );
    }
    if (frameLength != bytes.length) {
      throw const StunDecodeException(
        StunDecodeIssue.length,
        'Trailing STUN data',
      );
    }
    if (type.method == 0) {
      throw const StunDecodeException(
        StunDecodeIssue.type,
        'Reserved STUN method',
        at: 0,
      );
    }
    if (!_validOrder) {
      throw const StunDecodeException(
        StunDecodeIssue.order,
        'Invalid STUN integrity attribute order',
      );
    }
    final seen = <int>{};
    for (final attr in attributes) {
      if (!seen.add(attr.type) && StunMessage._unique.contains(attr.type)) {
        throw StunDecodeException(
          StunDecodeIssue.duplicate,
          'Duplicate STUN attribute ${attr.type}',
          attributeType: attr.type,
        );
      }
      try {
        attr._validate();
      } on FormatException catch (error) {
        throw StunDecodeException(
          StunDecodeIssue.attribute,
          error.message,
          attributeType: attr.type,
          at: attr.value.offsetInBytes - bytes.offsetInBytes,
        );
      }
    }
    if (seen.contains(StunAttr.iceControlled) &&
        seen.contains(StunAttr.iceControlling)) {
      throw const StunDecodeException(
        StunDecodeIssue.role,
        'Conflicting ICE roles',
      );
    }
    return StunMessage._(this);
  }

  Uint8List? get(int type) {
    for (final attr in attributes) {
      if (attr.type == type) return attr.value;
    }
    return null;
  }

  Iterable<Uint8List> getAll(int type) =>
      attributes.where((a) => a.type == type).map((a) => a.value);

  /// Compare logical fields independent of order and wire padding.
  bool equivalentTo(StunRawMessage other) {
    if (type != other.type ||
        length != other.length ||
        attributes.length != other.attributes.length ||
        !_sameBytes(transactionId, other.transactionId)) {
      return false;
    }
    final counts = <StunAttribute, int>{};
    for (final attr in attributes) {
      counts.update(attr, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final attr in other.attributes) {
      final count = counts[attr] ?? 0;
      if (count == 0) return false;
      counts[attr] = count - 1;
    }
    return true;
  }

  @override
  String toString() => '$type, $length bytes, ${attributes.length} attributes';
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final class StunResponseException implements Exception {
  StunResponseException(this.response);
  final StunMessage response;
  int? get code => response.errorCode;
  String? get reason => response.errorReason;
  @override
  String toString() =>
      '${response.type} (error ${code ?? "unknown"}: ${reason ?? ""})';
}
