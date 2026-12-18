// Portions ported from pion/datachannel v1.6.4.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/datachannel.dart';
import 'package:test/test.dart';

void main() {
  // Canonical vectors and field limits from pion/datachannel message_test.go.
  final open = Uint8List.fromList([
    3,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    3,
    0,
    3,
    102,
    111,
    111,
    98,
    97,
    114,
  ]);

  test(
    'Pion wire fixtures distinguish parser acceptance from a usable channel',
    () async {
      final json = await File('test/fixtures/pion/dcep.json').readAsString();
      final vectors = jsonDecode(json) as List;
      expect(vectors, isNotEmpty);
      for (final item in vectors.cast<Map<String, dynamic>>()) {
        final hex = item['hex'] as String;
        final data = Uint8List.fromList([
          for (var i = 0; i < hex.length; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ]);
        final name = item['name'] as String;
        expect(DcepMessage.canRoundTrip(data), item['wire'], reason: name);
        if (item['typed'] as bool) {
          final decoded = DcepMessage.decode(data);
          expect(
            DcepMessage.canRoundTrip(decoded.encode()),
            isTrue,
            reason: name,
          );
        } else {
          expect(
            () => DcepMessage.decode(data),
            throwsFormatException,
            reason: name,
          );
        }
      }
    },
  );

  test('Pion OPEN vector and field descriptions', () {
    const sample = DcepOpen(
      DataChannelConfig(label: 'foo', protocol: 'bar', priority: 0),
    );
    expect(sample.encode(), open);
    final decoded = DcepMessage.decode(open) as DcepOpen;
    expect(decoded.encode(), open);
    expect(decoded.config.channelType, DataChannelType.reliable);
    expect(decoded.config.priority, 0);
    expect(decoded.config.reliabilityParameter, 0);
    expect(decoded.config.label, 'foo');
    expect(decoded.config.protocol, 'bar');
    expect(decoded.config.negotiated, isFalse);
    expect(
      decoded.toString(),
      'Open ChannelType(ReliableOrdered) Priority(0) ReliabilityParameter(0) Label(foo) Protocol(bar)',
    );
  });

  test('Pion ACK has reserved padding and accepts the browser single byte', () {
    const ack = DcepAck();
    expect(ack.encode(), [2, 0, 0, 0]);
    expect(ack.toString(), 'ACK');
    for (final bytes in [
      [2],
      [2, 0, 0, 0],
      [2, 1, 2],
    ]) {
      expect(DcepMessage.decode(Uint8List.fromList(bytes)), isA<DcepAck>());
    }
    expect(() => DcepOpen.decode(ack.encode()), throwsFormatException);
  });

  test('Maximum OPEN preserves both unsigned 16-bit string lengths', () {
    final label = 'a' * 65535, protocol = 'b' * 65535;
    final bytes = DcepOpen(DataChannelConfig(label: label, protocol: protocol))
        .encode();
    expect(bytes.length, 131082);
    expect(bytes.sublist(8, 12), [255, 255, 255, 255]);
    final decoded = DcepOpen.decode(bytes).config;
    expect(decoded.label, label);
    expect(decoded.protocol, protocol);
  });

  test('Label and protocol limits count encoded bytes independently', () {
    final long = '\u00e9' * 32768;
    expect(
      () => DcepOpen(DataChannelConfig(label: long)).encode(),
      throwsRangeError,
    );
    expect(
      () => DcepOpen(DataChannelConfig(protocol: long)).encode(),
      throwsRangeError,
    );
    final label = '\u00e9' * 32767 + '!';
    expect(
      DcepOpen.decode(DcepOpen(DataChannelConfig(label: label)).encode())
          .config
          .label,
      label,
    );
  });

  test('A BOM, embedded null and supplementary characters survive OPEN', () {
    const config = DataChannelConfig(
      label: '\uFEFF\u0000\u{1F310}',
      protocol: '\uFEFF\u03a9',
    );
    final bytes = const DcepOpen(config).encode();
    expect(bytes.sublist(8, 12), [0, 8, 0, 5]);
    final padded = Uint8List.fromList([0, ...bytes, 0]);
    final decoded = DcepOpen.decode(
      Uint8List.sublistView(padded, 1, padded.length - 1),
    ).config;
    expect(decoded.label, config.label);
    expect(decoded.protocol, config.protocol);
  });

  for (final (type, value) in [
    (DataChannelType.reliable, 0),
    (DataChannelType.reliableUnordered, 128),
    (DataChannelType.partialReliableRexmit, 1),
    (DataChannelType.partialReliableRexmitUnordered, 129),
    (DataChannelType.partialReliableTimed, 2),
    (DataChannelType.partialReliableTimedUnordered, 130),
  ]) {
    test(
      'OPEN uses the Pion code for ${type.name} and unsigned network order',
      () {
        final bytes = DcepOpen(
          DataChannelConfig(
            channelType: type,
            priority: 0xfedc,
            reliabilityParameter: 0xffffffff,
          ),
        ).encode();
        expect(bytes, [3, value, 254, 220, 255, 255, 255, 255, 0, 0, 0, 0]);
        final parsed = DcepOpen.decode(bytes).config;
        expect(parsed.channelType, type);
        expect(parsed.priority, 0xfedc);
        expect(parsed.reliabilityParameter, 0xffffffff);
        expect(type.unordered, value >= 128);
      },
    );
  }

  test('Integer overflow is rejected before serialization', () {
    for (final value in [-1, 65536]) {
      expect(
        () => DcepOpen(DataChannelConfig(priority: value)).encode(),
        throwsRangeError,
      );
    }
    for (final value in [-1, 1 << 32]) {
      expect(
        () => DcepOpen(DataChannelConfig(reliabilityParameter: value)).encode(),
        throwsRangeError,
      );
    }
  });

  test('Unknown type, malformed UTF-8, truncation, trailing bytes and inconsistent lengths', () {
    for (final bytes in [
      for (var i = 0; i < open.length; i++) open.sublist(0, i),
      Uint8List.fromList([...open, 0]),
      Uint8List.fromList(open)..[0] = 255,
      Uint8List.fromList(open)..[1] = 3,
      Uint8List.fromList(open)..[1] = 0x83,
      Uint8List.fromList(open)..[8] = 255,
      Uint8List.fromList(open)..[11] = 1,
      Uint8List.fromList(open)..[12] = 0xff,
      Uint8List.fromList(open)..[17] = 0xff,
    ]) {
      expect(() => DcepMessage.decode(bytes), throwsFormatException);
    }
  });

  test(
    'Seeded parser corpus always rejects cleanly or produces a stable encoding',
    () {
      final random = Random(8832);
      for (var i = 0; i < 4096; i++) {
        final bytes = Uint8List.fromList(
          List.generate(random.nextInt(65), (_) => random.nextInt(256)),
        );
        if (bytes.isNotEmpty) bytes[0] = i % 4;
        if (!DcepMessage.canRoundTrip(bytes)) continue;
        final Uint8List encoded;
        try {
          encoded = DcepMessage.decode(bytes).encode();
        } on FormatException {
          // A structurally valid OPEN can carry an unsupported type or text.
          expect(bytes.first, 3);
          continue;
        }
        expect(DcepMessage.decode(encoded).encode(), encoded);
      }
    },
  );
}
