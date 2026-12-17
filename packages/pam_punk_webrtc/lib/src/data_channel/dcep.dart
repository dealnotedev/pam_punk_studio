// Portions ported from pion/datachannel v1.6.4.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'message.dart';

/// The lower seven bits select the reliability policy. The high bit
/// indicates unordered delivery.
enum DataChannelType {
  reliable(0x00, 'ReliableOrdered'),
  reliableUnordered(0x80, 'ReliableUnordered'),
  partialReliableRexmit(0x01, 'PartialReliableRexmit'),
  partialReliableRexmitUnordered(0x81, 'PartialReliableRexmitUnordered'),
  partialReliableTimed(0x02, 'PartialReliableTimed'),
  partialReliableTimedUnordered(0x82, 'PartialReliableTimedUnordered');

  const DataChannelType(this.value, this._description);
  final int value;
  final String _description;
  bool get unordered => value & 0x80 != 0;
  bool get retransmitLimited => value & 0x7f == 1;
  bool get timed => value & 0x7f == 2;

  static DataChannelType fromValue(int value) => values.firstWhere(
    (type) => type.value == value,
    orElse: () => throw FormatException('Invalid DataChannel type', value),
  );

  @override
  String toString() => _description;
}

abstract final class DataChannelPriority {
  static const belowNormal = 128, normal = 256, high = 512, extraHigh = 1024;
}

/// In-band channels exchange these parameters in a DCEP OPEN. Negotiated
/// channels use the locally supplied values on both endpoints without DCEP.
final class DataChannelConfig {
  const DataChannelConfig({
    this.channelType = DataChannelType.reliable,
    this.negotiated = false,
    this.priority = DataChannelPriority.normal,
    this.reliabilityParameter = 0,
    this.label = '',
    this.protocol = '',
  });

  final DataChannelType channelType;
  final bool negotiated;
  final int priority;

  /// Retransmissions for a retransmit-limited channel or milliseconds for a
  /// timed channel. Reliable channels preserve this field but ignore its value.
  final int reliabilityParameter;
  final String label, protocol;

  void validate() {
    RangeError.checkValueInInterval(priority, 0, 65535, 'priority');
    RangeError.checkValueInInterval(
      reliabilityParameter,
      0,
      0xffffffff,
      'reliabilityParameter',
    );
  }
}

/// RFC 8832 control messages always use SCTP PPID 50.
sealed class DcepMessage {
  const DcepMessage();
  static const ppid = DataChannelPpid.dcep;
  Uint8List encode();

  static DcepMessage decode(Uint8List bytes) {
    if (bytes.isEmpty) throw const FormatException('Empty DCEP message');
    return switch (bytes.first) {
      2 => const DcepAck(),
      3 => DcepOpen.decode(bytes),
      _ => throw FormatException('Unknown DCEP message type', bytes.first),
    };
  }

  /// Equivalent to Pion's TryMarshalUnmarshal fuzz entry point. Checks
  /// wire structure only. [decode] additionally validates types and UTF-8.
  static bool canRoundTrip(Uint8List bytes) {
    try {
      if (bytes.isNotEmpty && bytes.first == 3) {
        _OpenFields.parse(bytes).encode();
      } else {
        decode(bytes).encode();
      }
      return true;
    } on FormatException {
      return false;
    }
  }
}

final class DcepAck extends DcepMessage {
  const DcepAck();
  // Pion sends three reserved zero bytes after the discriminator. Accept
  // both its representation and the single-byte ACK used by browsers.
  @override
  Uint8List encode() => Uint8List(4)..[0] = 2;
  @override
  String toString() => 'ACK';
}

final class DcepOpen extends DcepMessage {
  const DcepOpen(this.config);
  static const headerLength = 12;
  final DataChannelConfig config;

  factory DcepOpen.decode(Uint8List bytes) {
    final fields = _OpenFields.parse(bytes);
    return DcepOpen(
      DataChannelConfig(
        channelType: DataChannelType.fromValue(fields.type),
        priority: fields.priority,
        reliabilityParameter: fields.parameter,
        label: decodeChannelText(fields.label),
        protocol: decodeChannelText(fields.protocol),
      ),
    );
  }

  @override
  Uint8List encode() {
    config.validate();
    return _OpenFields(
      config.channelType.value,
      config.priority,
      config.reliabilityParameter,
      utf8.encode(config.label),
      utf8.encode(config.protocol),
    ).encode();
  }

  @override
  String toString() =>
      'Open ChannelType(${config.channelType}) Priority(${config.priority}) '
      'ReliabilityParameter(${config.reliabilityParameter}) Label(${config.label}) Protocol(${config.protocol})';
}

// Pion's wire parser retains the type byte and both raw strings until the
// channel is created. Keep wire validation separate from WebRTC validation.
final class _OpenFields {
  _OpenFields(
    this.type,
    this.priority,
    this.parameter,
    this.label,
    this.protocol,
  );

  final int type, priority, parameter;
  final Uint8List label, protocol;

  factory _OpenFields.parse(Uint8List bytes) {
    if (bytes.length < DcepOpen.headerLength || bytes.first != 3) {
      throw const FormatException('Expected a DCEP OPEN header');
    }
    final fields = ByteData.sublistView(bytes);
    final split = DcepOpen.headerLength + fields.getUint16(8);
    if (split + fields.getUint16(10) != bytes.length) {
      throw const FormatException('Incorrect DCEP OPEN length');
    }
    return _OpenFields(
      bytes[1],
      fields.getUint16(2),
      fields.getUint32(4),
      Uint8List.sublistView(bytes, DcepOpen.headerLength, split),
      Uint8List.sublistView(bytes, split),
    );
  }

  Uint8List encode() {
    RangeError.checkValueInInterval(
      label.length,
      0,
      65535,
      'label byte length',
    );
    RangeError.checkValueInInterval(
      protocol.length,
      0,
      65535,
      'protocol byte length',
    );
    final out = Uint8List(
      DcepOpen.headerLength + label.length + protocol.length,
    );
    ByteData.sublistView(out)
      ..setUint8(0, 3)
      ..setUint8(1, type)
      ..setUint16(2, priority)
      ..setUint32(4, parameter)
      ..setUint16(8, label.length)
      ..setUint16(10, protocol.length);
    return out
      ..setAll(DcepOpen.headerLength, label)
      ..setAll(DcepOpen.headerLength + label.length, protocol);
  }
}
