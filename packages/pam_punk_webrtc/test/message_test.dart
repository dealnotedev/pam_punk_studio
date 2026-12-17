import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

void main() {
  final source = File('test/fixtures/pion/messages.json').readAsStringSync();
  final vectors = (jsonDecode(source) as List).cast<Map<String, dynamic>>();

  for (final vector in vectors) {
    final data = base64Decode(vector['data'] as String);
    final payload = (
      ppid: vector['ppid'] as int,
      bytes: base64Decode(vector['payload'] as String),
    );
    test('Pion PPID ${payload.ppid}, length ${data.length}', () {
      final isText = vector['isText'] as bool;
      final message = isText
          ? TextMessage(utf8.decode(data))
          : BinaryMessage(data);
      final encoded = message.toSctp();
      expect(encoded.ppid, payload.ppid);
      expect(encoded.bytes, payload.bytes);

      switch (DataChannelMessage.fromSctp(payload)) {
        case TextMessage(:final text):
          expect(isText, isTrue);
          expect(utf8.encode(text), data);
        case BinaryMessage(:final bytes):
          expect(isText, isFalse);
          expect(bytes, data);
      }
    });
  }

  test('A leading U+FEFF is part of the message', () {
    const original = TextMessage('\uFEFF');
    final decoded = DataChannelMessage.fromSctp(original.toSctp());
    expect((decoded as TextMessage).text, original.text);
    expect(decoded.toSctp().ppid, 51);
  });

  test('Empty PPIDs discard the entire SCTP payload', () {
    final bytes = Uint8List.fromList([0xff, 0xfe]);
    final text = DataChannelMessage.fromSctp((ppid: 56, bytes: bytes));
    final binary = DataChannelMessage.fromSctp((ppid: 57, bytes: bytes));
    expect((text as TextMessage).text, isEmpty);
    expect((binary as BinaryMessage).bytes, isEmpty);
  });

  test('Binary messages survive receive buffer reuse', () {
    final buffer = Uint8List.fromList([1, 2, 3]);
    final view = Uint8List.sublistView(buffer, 1);
    final message = DataChannelMessage.fromSctp((ppid: 53, bytes: view));
    buffer[1] = 0;
    expect(message.toSctp().bytes, [2, 3]);
    expect(() => message.toSctp().bytes[0] = 9, throwsUnsupportedError);
  });

  test('Negotiated channel rejects invalid UTF-8 and unsupported PPIDs', () {
    final bytes = Uint8List.fromList([0xff]);
    for (final ppid in [0, 50, 51, 52, 54, 0xffffffff]) {
      expect(
        () => DataChannelMessage.fromSctp((ppid: ppid, bytes: bytes)),
        throwsFormatException,
      );
    }
  });
}
