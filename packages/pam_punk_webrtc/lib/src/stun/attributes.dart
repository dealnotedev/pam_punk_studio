// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'message.dart';

/// STUN methods use twelve bits. Unregistered methods can also be encoded.
abstract final class StunMethod {
  static const binding = 0x001;
  static const allocate = 0x003;
  static const refresh = 0x004;
  static const send = 0x006;
  static const data = 0x007;
  static const createPermission = 0x008;
  static const channelBind = 0x009;
  static const connect = 0x00a;
  static const connectionBind = 0x00b;
  static const connectionAttempt = 0x00c;

  static String name(int method) =>
      const {
        binding: 'Binding',
        allocate: 'Allocate',
        refresh: 'Refresh',
        send: 'Send',
        data: 'Data',
        createPermission: 'CreatePermission',
        channelBind: 'ChannelBind',
        connect: 'Connect',
        connectionBind: 'ConnectionBind',
        connectionAttempt: 'ConnectionAttempt',
      }[method] ??
      '0x${method.toRadixString(16)}';
}

/// Order is the two-bit class value on the wire.
enum StunClass { request, indication, success, error }

/// Assigned attribute numbers shared by STUN, ICE and TURN.
abstract final class StunAttr {
  static const mappedAddress = 0x0001;
  static const changeRequest = 0x0003;
  static const sourceAddress = 0x0004;
  static const changedAddress = 0x0005;
  static const username = 0x0006;
  static const messageIntegrity = 0x0008;
  static const errorCode = 0x0009;
  static const unknownAttributes = 0x000a;
  static const channelNumber = 0x000c;
  static const lifetime = 0x000d;
  static const xorPeerAddress = 0x0012;
  static const data = 0x0013;
  static const realm = 0x0014;
  static const nonce = 0x0015;
  static const xorRelayedAddress = 0x0016;
  static const requestedAddressFamily = 0x0017;
  static const evenPort = 0x0018;
  static const requestedTransport = 0x0019;
  static const dontFragment = 0x001a;
  static const messageIntegritySha256 = 0x001c;
  static const passwordAlgorithm = 0x001d;
  static const userhash = 0x001e;
  static const xorMappedAddress = 0x0020;
  static const reservationToken = 0x0022;
  static const priority = 0x0024;
  static const useCandidate = 0x0025;
  static const padding = 0x0026;
  static const responsePort = 0x0027;
  static const connectionId = 0x002a;
  static const passwordAlgorithms = 0x8002;
  static const alternateDomain = 0x8003;
  static const software = 0x8022;
  static const alternateServer = 0x8023;
  static const cacheTimeout = 0x8027;
  static const fingerprint = 0x8028;
  static const iceControlled = 0x8029;
  static const iceControlling = 0x802a;
  static const responseOrigin = 0x802b;
  static const otherAddress = 0x802c;
  static const origin = 0x802f;
  static const dtlsInStun = 0xc070;
  static const dtlsInStunAck = 0xc071;

  static const _names = {
    mappedAddress: 'MAPPED-ADDRESS',
    changeRequest: 'CHANGE-REQUEST',
    sourceAddress: 'SOURCE-ADDRESS',
    changedAddress: 'CHANGED-ADDRESS',
    username: 'USERNAME',
    messageIntegrity: 'MESSAGE-INTEGRITY',
    errorCode: 'ERROR-CODE',
    unknownAttributes: 'UNKNOWN-ATTRIBUTES',
    channelNumber: 'CHANNEL-NUMBER',
    lifetime: 'LIFETIME',
    xorPeerAddress: 'XOR-PEER-ADDRESS',
    data: 'DATA',
    realm: 'REALM',
    nonce: 'NONCE',
    xorRelayedAddress: 'XOR-RELAYED-ADDRESS',
    requestedAddressFamily: 'REQUESTED-ADDRESS-FAMILY',
    evenPort: 'EVEN-PORT',
    requestedTransport: 'REQUESTED-TRANSPORT',
    dontFragment: 'DONT-FRAGMENT',
    messageIntegritySha256: 'MESSAGE-INTEGRITY-SHA256',
    passwordAlgorithm: 'PASSWORD-ALGORITHM',
    userhash: 'USERHASH',
    xorMappedAddress: 'XOR-MAPPED-ADDRESS',
    reservationToken: 'RESERVATION-TOKEN',
    priority: 'PRIORITY',
    useCandidate: 'USE-CANDIDATE',
    padding: 'PADDING',
    responsePort: 'RESPONSE-PORT',
    connectionId: 'CONNECTION-ID',
    passwordAlgorithms: 'PASSWORD-ALGORITHMS',
    alternateDomain: 'ALTERNATE-DOMAIN',
    software: 'SOFTWARE',
    alternateServer: 'ALTERNATE-SERVER',
    cacheTimeout: 'CACHE-TIMEOUT',
    fingerprint: 'FINGERPRINT',
    iceControlled: 'ICE-CONTROLLED',
    iceControlling: 'ICE-CONTROLLING',
    responseOrigin: 'RESPONSE-ORIGIN',
    otherAddress: 'OTHER-ADDRESS',
    origin: 'ORIGIN',
    dtlsInStun: 'DTLS-IN-STUN',
    dtlsInStunAck: 'DTLS-IN-STUN-ACKNOWLEDGEMENT',
  };

  static String name(int type) => _names[type] ?? '0x${type.toRadixString(16)}';
  static bool known(int type) => _names.containsKey(type);
}

abstract final class StunErrorCode {
  static const tryAlternate = 300;
  static const badRequest = 400;
  static const unauthorized = 401;
  static const forbidden = 403;
  static const unknownAttribute = 420;
  static const allocationMismatch = 437;
  static const staleNonce = 438;
  static const addressFamilyNotSupported = 440;
  static const wrongCredentials = 441;
  static const unsupportedTransportProtocol = 442;
  static const peerAddressFamilyMismatch = 443;
  static const connectionAlreadyExists = 446;
  static const connectionTimeoutOrFailure = 447;
  static const allocationQuotaReached = 486;
  static const roleConflict = 487;
  static const serverError = 500;
  static const insufficientCapacity = 508;

  static String? reason(int code) => StunAttribute._reasons[code];
}

typedef StunAddress = ({InternetAddress address, int port});

/// Raw attribute values exclude the TLV header and padding.
final class StunAttribute {
  StunAttribute._(this.type, this.value);
  factory StunAttribute(int type, List<int> value) {
    RangeError.checkValueInInterval(type, 0, 65535, 'type');
    RangeError.checkValueInInterval(value.length, 0, 65535, 'length');
    return StunAttribute._(
      type,
      Uint8List.fromList(value).asUnmodifiableView(),
    );
  }

  factory StunAttribute.text(int type, String text, {int? maxBytes}) {
    final encoded = utf8.encode(text);
    if (maxBytes != null && encoded.length > maxBytes) {
      throw FormatException('${StunAttr.name(type)} exceeds $maxBytes bytes');
    }
    return StunAttribute(type, encoded);
  }

  factory StunAttribute.username(String name) =>
      StunAttribute.text(StunAttr.username, name, maxBytes: 513);
  factory StunAttribute.realm(String realm) =>
      StunAttribute.text(StunAttr.realm, realm, maxBytes: 763);
  factory StunAttribute.nonce(String nonce) =>
      StunAttribute.text(StunAttr.nonce, nonce, maxBytes: 763);
  factory StunAttribute.software(String software) =>
      StunAttribute.text(StunAttr.software, software, maxBytes: 763);

  factory StunAttribute.mappedAddress(InternetAddress ip, int port) =>
      StunAttribute.address(StunAttr.mappedAddress, ip, port);
  factory StunAttribute.alternateServer(InternetAddress ip, int port) =>
      StunAttribute.address(StunAttr.alternateServer, ip, port);
  factory StunAttribute.responseOrigin(InternetAddress ip, int port) =>
      StunAttribute.address(StunAttr.responseOrigin, ip, port);
  factory StunAttribute.otherAddress(InternetAddress ip, int port) =>
      StunAttribute.address(StunAttr.otherAddress, ip, port);
  factory StunAttribute.xorMappedAddress(
    InternetAddress ip,
    int port,
    Uint8List id,
  ) => StunAttribute.address(
    StunAttr.xorMappedAddress,
    ip,
    port,
    transactionId: id,
  );

  /// Pion ICE sped.go keeps embedded DTLS opaque to the STUN codec.
  factory StunAttribute.dtlsInStun(List<int> packet) =>
      StunAttribute(StunAttr.dtlsInStun, packet);

  factory StunAttribute.dtlsInStunAck(List<int> values) {
    RangeError.checkValueInInterval(values.length, 0, 4, 'length');
    final data = ByteData(values.length * 4);
    for (var i = 0; i < values.length; i++) {
      RangeError.checkValueInInterval(values[i], 0, 0xffffffff, 'ack');
      data.setUint32(i * 4, values[i]);
    }
    return StunAttribute(StunAttr.dtlsInStunAck, data.buffer.asUint8List());
  }

  factory StunAttribute.uint32(int type, int n) {
    RangeError.checkValueInInterval(n, 0, 0xffffffff, 'n');
    return StunAttribute(
      type,
      (ByteData(4)..setUint32(0, n)).buffer.asUint8List(),
    );
  }

  /// Preserves all 64 bits, including the sign bit of Dart VM integers.
  factory StunAttribute.uint64(int type, int n) =>
      StunAttribute(type, (ByteData(8)..setUint64(0, n)).buffer.asUint8List());

  /// Provide the enclosing message's transaction ID to encode an XOR address.
  factory StunAttribute.address(
    int type,
    InternetAddress address,
    int port, {
    Uint8List? transactionId,
  }) {
    RangeError.checkValueInInterval(port, 0, 65535, 'port');
    final raw = address.rawAddress;
    final bytes = Uint8List(4 + raw.length);
    ByteData.sublistView(bytes)
      ..setUint8(1, raw.length == 4 ? 1 : 2)
      ..setUint16(2, port);
    bytes.setAll(4, raw);
    if (transactionId != null) _xor(bytes, transactionId);
    return StunAttribute(type, bytes);
  }

  factory StunAttribute.error(int code, {String? reason}) {
    RangeError.checkValueInInterval(code, 300, 699, 'code');
    final text = reason ?? _reasons[code] ?? '';
    return StunAttribute(StunAttr.errorCode, [
      0,
      0,
      code ~/ 100,
      code % 100,
      ...utf8.encode(text),
    ]);
  }

  factory StunAttribute.unknownAttributes(Iterable<int> types) =>
      StunAttribute(StunAttr.unknownAttributes, [
        for (final type in types) ...[
          RangeError.checkValueInInterval(type, 0, 65535) >> 8,
          type & 255,
        ],
      ]);

  final int type;
  final Uint8List value;
  bool get required => type < 0x8000;
  bool get optional => !required;
  bool get known => StunAttr.known(type);
  int get length => value.length;

  @override
  int get hashCode => Object.hash(type, Object.hashAll(value));

  @override
  bool operator ==(Object other) =>
      other is StunAttribute &&
      type == other.type &&
      _sameBytes(value, other.value);
  int get _size => 4 + ((value.length + 3) & ~3);

  @override
  String toString() => '${StunAttr.name(type)} ($length bytes)';

  static const _reasons = {
    300: 'Try Alternate',
    400: 'Bad Request',
    401: 'Unauthorized',
    403: 'Forbidden',
    420: 'Unknown Attribute',
    437: 'Allocation Mismatch',
    438: 'Stale Nonce',
    440: 'Address Family not Supported',
    441: 'Wrong Credentials',
    442: 'Unsupported Transport Protocol',
    443: 'Peer Address Family Mismatch',
    446: 'Connection Already Exists',
    447: 'Connection Timeout or Failure',
    486: 'Allocation Quota Reached',
    487: 'Role Conflict',
    500: 'Server Error',
    508: 'Insufficient Capacity',
  };

  static void _xor(Uint8List value, Uint8List transactionId) {
    if (transactionId.length != 12) {
      throw ArgumentError('Expected a 96-bit transaction ID');
    }
    value[2] ^= 0x21;
    value[3] ^= 0x12;
    const cookie = [0x21, 0x12, 0xa4, 0x42];
    for (var i = 4; i < value.length; i++) {
      value[i] ^= i < 8 ? cookie[i - 4] : transactionId[i - 8];
    }
  }

  static void _validateAddress(Uint8List value) {
    if (!((value.length == 8 && value[1] == 1) ||
        (value.length == 20 && value[1] == 2))) {
      throw const FormatException('Invalid STUN address family or length');
    }
  }

  void _validate() {
    final n = value.length;
    final valid = switch (type) {
      StunAttr.fingerprint ||
      StunAttr.priority ||
      StunAttr.channelNumber ||
      StunAttr.requestedTransport ||
      StunAttr.lifetime ||
      StunAttr.connectionId => n == 4,
      StunAttr.useCandidate || StunAttr.dontFragment => n == 0,
      StunAttr.iceControlled ||
      StunAttr.iceControlling ||
      StunAttr.reservationToken => n == 8,
      StunAttr.messageIntegrity => n == 20,
      StunAttr.messageIntegritySha256 || StunAttr.userhash => n == 32,
      StunAttr.unknownAttributes => n.isEven,
      StunAttr.dtlsInStunAck => n <= 16 && n % 4 == 0,
      StunAttr.username => n <= 513,
      StunAttr.realm || StunAttr.nonce || StunAttr.software => n <= 763,
      StunAttr.errorCode =>
        n >= 4 &&
            n <= 767 &&
            (value[2] & 7) >= 3 &&
            (value[2] & 7) < 7 &&
            value[3] < 100,
      _ => true,
    };
    if (!valid) throw FormatException('Malformed STUN attribute $type');
    switch (type) {
      case StunAttr.username ||
          StunAttr.realm ||
          StunAttr.nonce ||
          StunAttr.software:
        utf8.decode(value);
      case StunAttr.errorCode:
        utf8.decoder.convert(value, 4);
      case StunAttr.mappedAddress ||
          StunAttr.xorMappedAddress ||
          StunAttr.xorPeerAddress ||
          StunAttr.xorRelayedAddress ||
          StunAttr.alternateServer ||
          StunAttr.otherAddress ||
          StunAttr.responseOrigin:
        _validateAddress(value);
    }
  }
}
