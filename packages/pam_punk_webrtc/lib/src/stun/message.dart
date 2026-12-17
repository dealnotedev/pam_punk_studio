// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

part 'attributes.dart';
part 'raw_message.dart';

const _cookie = 0x2112a442;
const _header = 20;
const _mi = StunAttr.messageIntegrity;
const _mi256 = StunAttr.messageIntegritySha256;
const _fp = StunAttr.fingerprint;

/// An immutable STUN message with exact wire bytes for integrity verification.
/// The decoder accepts one complete datagram and validates attribute framing.
/// Call [checkFingerprint] and [checkIntegrity] to validate credentials.
final class StunMessage {
  StunMessage._(this.raw);
  final StunRawMessage raw;
  int get method => raw.type.method;
  StunClass get messageClass => raw.type.messageClass;
  StunMessageType get type => raw.type;
  Uint8List get bytes => raw.bytes;
  int get length => raw.length;
  List<StunAttribute> get attributes => raw.attributes;
  Uint8List get transactionId => raw.transactionId;

  static const headerSize = _header;
  static const transactionIdSize = 12;
  static const magicCookie = _cookie;

  static Uint8List shortTermKey(String password) => utf8.encode(password);
  static int fingerprintValue(Uint8List prefix) => _crc(prefix, prefix.length);

  static Uint8List newTransactionId() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(12, (_) => random.nextInt(256)));
  }

  /// Inputs are already prepared per the server's credential profile.
  /// MD5 is the original STUN long-term key derivation algorithm, independent
  /// of the selected HMAC. RFC 8489 also defines SHA-256 key derivation.
  static Uint8List longTermKey(
    String username,
    String realm,
    String password, {
    bool useSha256 = false,
  }) {
    final hash = useSha256 ? sha256 : md5;
    return Uint8List.fromList(
      hash.convert(utf8.encode('$username:$realm:$password')).bytes,
    );
  }

  /// Supply the raw key for MESSAGE-INTEGRITY. The encoder appends the
  /// integrity and fingerprint attributes in protocol order, when requested.
  factory StunMessage({
    int method = StunMethod.binding,
    StunClass messageClass = StunClass.request,
    Uint8List? transactionId,
    Iterable<StunAttribute> attributes = const [],
    List<int>? integrityKey,
    bool useSha256 = false,
    bool fingerprint = false,
  }) {
    return _encode(
      method: method,
      messageClass: messageClass,
      transactionId: transactionId,
      attributes: attributes,
      integrityKey: integrityKey,
      useSha256: useSha256,
      fingerprint: fingerprint,
      strict: true,
    ).validate();
  }

  static StunRawMessage _encode({
    required int method,
    required StunClass messageClass,
    required Uint8List? transactionId,
    required Iterable<StunAttribute> attributes,
    required bool strict,
    List<int>? integrityKey,
    bool useSha256 = false,
    bool fingerprint = false,
  }) {
    RangeError.checkValueInInterval(method, strict ? 1 : 0, 4095, 'method');
    final id = transactionId ?? newTransactionId();
    if (id.length != 12) {
      throw ArgumentError('Expected a 96-bit transaction ID');
    }
    if (useSha256 && integrityKey == null) {
      throw ArgumentError('Missing STUN integrity key');
    }
    final attrs = attributes.toList(growable: false);
    final macSize = useSha256 ? 32 : 20;
    final length =
        attrs.fold<int>(0, (total, a) => total + a._size) +
        (integrityKey == null ? 0 : 4 + macSize) +
        (fingerprint ? 8 : 0);
    RangeError.checkValueInInterval(length, 0, 65532, 'length');
    final bytes = Uint8List(_header + length)..setAll(8, id);
    final type = StunMessageType(method, messageClass).value;
    final data = ByteData.sublistView(bytes)
      ..setUint16(0, type)
      ..setUint16(2, length)
      ..setUint32(4, _cookie);
    var offset = _header;
    for (final attr in attrs) {
      if (strict &&
          (attr.type == _mi || attr.type == _mi256 || attr.type == _fp)) {
        throw ArgumentError(
          'Use integrityKey or fingerprint to sign STUN messages',
        );
      }
      data
        ..setUint16(offset, attr.type)
        ..setUint16(offset + 2, attr.value.length);
      bytes.setAll(offset + 4, attr.value);
      offset += attr._size;
    }
    if (integrityKey != null) {
      data
        ..setUint16(offset, useSha256 ? _mi256 : _mi)
        ..setUint16(offset + 2, macSize);
      bytes.setAll(offset + 4, _mac(bytes, offset, integrityKey, useSha256));
      offset += 4 + macSize;
    }
    if (fingerprint) {
      data
        ..setUint16(offset, _fp)
        ..setUint16(offset + 2, 4)
        ..setUint32(offset + 4, _crc(bytes, offset));
    }
    return StunRawMessage._parse(bytes.asUnmodifiableView());
  }

  factory StunMessage.bindingRequest({
    String? username,
    int? priority,
    int? iceControlling,
    int? iceControlled,
    bool useCandidate = false,
    String? password,
    bool fingerprint = true,
    Uint8List? transactionId,
    List<StunAttribute> attributes = const [],
  }) => StunMessage(
    transactionId: transactionId,
    integrityKey: password == null ? null : utf8.encode(password),
    fingerprint: fingerprint,
    attributes: [
      if (username != null) StunAttribute.text(StunAttr.username, username),
      if (useCandidate) StunAttribute(StunAttr.useCandidate, []),
      if (iceControlling != null)
        StunAttribute.uint64(StunAttr.iceControlling, iceControlling),
      if (iceControlled != null)
        StunAttribute.uint64(StunAttr.iceControlled, iceControlled),
      if (priority != null) StunAttribute.uint32(StunAttr.priority, priority),
      ...attributes,
    ],
  );

  StunMessage success(
    InternetAddress address,
    int port, {
    String? password,
    bool fingerprint = true,
    List<StunAttribute> attributes = const [],
  }) {
    if (!isBindingRequest) throw StateError('Expected a Binding request');
    return StunMessage(
      messageClass: StunClass.success,
      transactionId: transactionId,
      integrityKey: password == null ? null : utf8.encode(password),
      fingerprint: fingerprint,
      attributes: [
        StunAttribute.xorMappedAddress(address, port, transactionId),
        ...attributes,
      ],
    );
  }

  StunMessage error(
    int code, {
    String? password,
    String? reason,
    bool fingerprint = true,
    List<StunAttribute> attributes = const [],
  }) {
    if (messageClass != StunClass.request) {
      throw StateError('Expected a request');
    }
    return StunMessage(
      method: method,
      messageClass: StunClass.error,
      transactionId: transactionId,
      integrityKey: password == null ? null : utf8.encode(password),
      fingerprint: fingerprint,
      attributes: [
        StunAttribute.error(code, reason: reason),
        if (code == 420)
          StunAttribute.unknownAttributes(unknownRequiredAttributes),
        ...attributes,
      ],
    );
  }

  static bool isMessage(Uint8List bytes) =>
      bytes.length >= _header &&
      bytes.first & 0xc0 == 0 &&
      ByteData.sublistView(bytes).getUint32(4) == _cookie;

  factory StunMessage.decode(Uint8List data) {
    return StunRawMessage.decode(data).validate();
  }

  /// Replies carry the same transaction ID and method as the request.
  StunMessage reply({
    Iterable<StunAttribute> attributes = const [],
    List<int>? integrityKey,
    bool useSha256 = false,
    bool fingerprint = false,
  }) {
    if (messageClass != StunClass.request) {
      throw StateError('Expected a request');
    }
    final attrs = attributes.toList(growable: false);
    return StunMessage(
      method: method,
      transactionId: transactionId,
      messageClass: attrs.any((a) => a.type == StunAttr.errorCode)
          ? StunClass.error
          : StunClass.success,
      attributes: attrs,
      integrityKey: integrityKey,
      useSha256: useSha256,
      fingerprint: fingerprint,
    );
  }

  static const _unique = {
    _mi,
    _mi256,
    _fp,
    StunAttr.username,
    StunAttr.priority,
    StunAttr.useCandidate,
    StunAttr.iceControlled,
    StunAttr.iceControlling,
    StunAttr.errorCode,
    StunAttr.realm,
    StunAttr.nonce,
    StunAttr.mappedAddress,
    StunAttr.xorMappedAddress,
  };

  bool get isBindingRequest =>
      method == StunMethod.binding && messageClass == StunClass.request;
  bool get isBindingSuccess =>
      method == StunMethod.binding && messageClass == StunClass.success;
  bool get isBindingError =>
      method == StunMethod.binding && messageClass == StunClass.error;

  Uint8List? get(int type) => raw.get(type);
  Iterable<Uint8List> getAll(int type) => raw.getAll(type);
  bool contains(int type) => raw.get(type) != null;

  @override
  String toString() => raw.toString();

  List<int> get unknownRequiredAttributes => {
    for (final attr in attributes)
      if (attr.required && !attr.known) attr.type,
  }.toList(growable: false);

  List<int> get unknownAttributes {
    final value = get(StunAttr.unknownAttributes);
    if (value == null) return const [];
    final data = ByteData.sublistView(value);
    return [for (var i = 0; i < value.length; i += 2) data.getUint16(i)];
  }

  String? text(int type) {
    final value = get(type);
    if (value == null) return null;
    // The UTF-8 decoder silently strips an initial BOM. An ICE username
    // must match the authenticated wire text exactly.
    if (value.length >= 3 &&
        value[0] == 0xef &&
        value[1] == 0xbb &&
        value[2] == 0xbf) {
      return '\uFEFF${utf8.decode(value)}';
    }
    return utf8.decode(value);
  }

  int? uint32(int type) {
    final value = get(type);
    if (value == null) return null;
    if (value.length != 4) {
      throw const FormatException('Expected a uint32 STUN attribute');
    }
    return ByteData.sublistView(value).getUint32(0);
  }

  int? uint64(int type) {
    final value = get(type);
    if (value == null) return null;
    if (value.length != 8) {
      throw const FormatException('Expected a uint64 STUN attribute');
    }
    return ByteData.sublistView(value).getUint64(0);
  }

  String? get username => text(StunAttr.username);
  String? get realm => text(StunAttr.realm);
  String? get nonce => text(StunAttr.nonce);
  String? get software => text(StunAttr.software);
  int? get priority => uint32(StunAttr.priority);
  int? get iceControlled => uint64(StunAttr.iceControlled);
  int? get iceControlling => uint64(StunAttr.iceControlling);
  bool get useCandidate => get(StunAttr.useCandidate) != null;
  Uint8List? get dtlsInStun => get(StunAttr.dtlsInStun);
  List<int>? get dtlsInStunAck {
    final bytes = get(StunAttr.dtlsInStunAck);
    if (bytes == null) return null;
    final data = ByteData.sublistView(bytes);
    return [for (var i = 0; i < bytes.length; i += 4) data.getUint32(i)];
  }

  int? get errorCode {
    final value = get(StunAttr.errorCode);
    return value == null ? null : (value[2] & 7) * 100 + value[3];
  }

  String? get errorReason {
    final value = get(StunAttr.errorCode);
    return value == null ? null : utf8.decoder.convert(value, 4);
  }

  StunAddress? address(int type, {bool xor = true}) {
    final value = get(type);
    if (value == null) return null;
    StunAttribute._validateAddress(value);
    final decoded = Uint8List.fromList(value);
    if (xor) StunAttribute._xor(decoded, transactionId);
    return (
      address: InternetAddress.fromRawAddress(decoded.sublist(4)),
      port: ByteData.sublistView(decoded).getUint16(2),
    );
  }

  StunAddress? get mappedAddress => address(StunAttr.mappedAddress, xor: false);
  StunAddress? get xorMappedAddress => address(StunAttr.xorMappedAddress);
  StunAddress? get alternateServer =>
      address(StunAttr.alternateServer, xor: false);
  StunAddress? get otherAddress => address(StunAttr.otherAddress, xor: false);
  StunAddress? get responseOrigin =>
      address(StunAttr.responseOrigin, xor: false);
  StunAddress? get xorRelayedAddress => address(StunAttr.xorRelayedAddress);
  StunAddress? get xorPeerAddress => address(StunAttr.xorPeerAddress);

  void throwIfError() {
    if (messageClass == StunClass.error) {
      throw StunResponseException(this);
    }
  }

  bool get hasFingerprint => get(_fp) != null;
  bool checkFingerprint() =>
      hasFingerprint && uint32(_fp) == _crc(bytes, bytes.length - 8);
  bool checkIntegrity(String password) =>
      checkIntegrityKey(utf8.encode(password));

  bool checkIntegrityKey(List<int> key, {bool useSha256 = false}) {
    final value = get(useSha256 ? _mi256 : _mi);
    if (value == null) return false;
    final offset = value.offsetInBytes - bytes.offsetInBytes - 4;
    final expected = _mac(bytes, offset, key, useSha256);
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected[i] ^ value[i];
    }
    return diff == 0;
  }

  static List<int> _mac(
    Uint8List bytes,
    int offset,
    List<int> key,
    bool useSha256,
  ) {
    // The length includes this integrity TLV. The HMAC input stops before it.
    final prefix = bytes.sublist(0, offset);
    ByteData.sublistView(prefix)
        .setUint16(2, offset - _header + 4 + (useSha256 ? 32 : 20));
    return Hmac(useSha256 ? sha256 : sha1, key).convert(prefix).bytes;
  }

  static int _crc(Uint8List bytes, int end) {
    var crc = 0xffffffff;
    for (var i = 0; i < end; i++) {
      crc ^= bytes[i];
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
      }
    }
    return crc ^ 0xffffffff ^ 0x5354554e;
  }
}
