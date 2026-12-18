import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

void main() {
  test('Pion file exchange preserves message boundaries and the receipt', () {
    final source = File('test/fixtures/pion/transfer.json').readAsStringSync();
    final frames = (jsonDecode(source) as List).cast<Map<String, dynamic>>();
    expect(frames, hasLength(7));

    // The Go harness records each received message after SCTP reassembly.
    // Only the fixture representation uses base64 for binary data.
    DataChannelMessage read(int index, String from) {
      final frame = frames[index];
      expect(frame['from'], from);
      final payload = switch (frame) {
        {'text': String text} => (ppid: 51, bytes: utf8.encode(text)),
        {'binary': String data} => (ppid: 53, bytes: base64Decode(data)),
        _ => fail('Invalid frame at index $index'),
      };
      return DataChannelMessage.fromSctp(payload);
    }

    void control(int index, String from, Map<String, Object> expected) {
      final message = read(index, from) as TextMessage;
      expect(jsonDecode(message.text), expected);
    }

    control(0, 'sender', {
      'type': 'begin',
      'version': 1,
      'bytes': 19,
      'mime': 'video/mp4',
      'chunkSize': 16,
      'fileName': 'Café #3 100% - 1250-6800 (2).mp4',
    });
    control(1, 'receiver', {'type': 'ready'});
    final head = read(2, 'sender') as BinaryMessage;
    final tail = read(3, 'sender') as BinaryMessage;
    expect(head.bytes, hasLength(16));
    expect(tail.bytes, hasLength(3));
    final bytes = BytesBuilder()
      ..add(head.bytes)
      ..add(tail.bytes);
    final data = bytes.takeBytes();
    expect(data, List.generate(19, (i) => i));
    control(4, 'receiver', {'type': 'progress', 'bytes': data.length});
    final fields = {
      'bytes': data.length,
      'sha256': sha256.convert(data).toString(),
    };
    control(5, 'sender', {'type': 'end', ...fields});
    control(6, 'receiver', {'type': 'received', ...fields});
  });
}
