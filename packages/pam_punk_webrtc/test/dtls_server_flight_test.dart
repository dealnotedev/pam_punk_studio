import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/dtls/handshake.dart';
import 'package:test/test.dart';

Uint8List _fragment(int seq, int offset, List<int> data, {int size = 4}) =>
    Uint8List.fromList([
      11,
      ...u24(size),
      ...u16(seq),
      ...u24(offset),
      ...vector24(data),
    ]);

void main() {
  test('Server flight delivers complete messages once in transcript order', () {
    final decoder = ServerFlightDecoder();
    expect(decoder.messages(_fragment(1, 2, [3, 4])), isEmpty);
    expect(decoder.messages(_fragment(1, 0, [1, 2, 3])), isEmpty);
    final delivered = decoder.messages(handshake(2, 0, [9])).toList();
    expect(delivered.map((m) => m.type), [2, 11]);
    expect(delivered.last.body, [1, 2, 3, 4]);
    expect(decoder.messages(_fragment(1, 0, [1, 2, 3, 4])), isEmpty);
    expect(decoder.messages(handshake(14, 2, [])).single.type, 14);
  });

  test(
    'Conflicting, empty and oversized certificate fragments are rejected',
    () {
      for (final fragment in [
        _fragment(1, 1, [0]),
        _fragment(1, 0, []),
        _fragment(1, 4, [1]),
        _fragment(1, 0, [1], size: 3),
        _fragment(6, 0, [1]),
        _fragment(0, 0, [1], size: 65537),
      ]) {
        final decoder = ServerFlightDecoder();
        expect(decoder.messages(_fragment(1, 0, [1, 2])), isEmpty);
        expect(
          () => decoder.messages(fragment).toList(),
          throwsFormatException,
        );
      }
    },
  );
}
