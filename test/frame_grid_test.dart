import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';

void main() {
  const tick = Duration(microseconds: 1);
  test('a one-frame effect stays on frame 9 at 48000/1001 fps', () {
    final grid = FrameGrid(
      Duration.zero,
      const Duration(seconds: 1),
      48000 / 1001,
    );
    // Frame 9 starts at exactly 187687.5 microseconds before rounding.
    const start = Duration(microseconds: 187688);
    const end = Duration(microseconds: 208542);
    expect(grid.time(9), start);
    expect(grid.time(10), end);
    expect(grid.span(start, end), (first: 9, end: 10, representative: null));
  });

  for (final rate in [
    24000 / 1001,
    48000 / 1001,
    60000 / 1001,
    120000 / 1001,
    128.0,
  ]) {
    test(
      'preview and export switch at the rounded frame time at $rate fps',
      () {
        const origin = Duration(microseconds: 1234567);
        final grid = FrameGrid(origin, origin + const Duration(hours: 2), rate);
        for (final i in [1, 3, 9, 29, 121, 1001, 50011, grid.count - 2]) {
          final at = grid.time(i);
          expect(grid.indexAt(at - tick), i - 1);
          expect(grid.indexAt(at), i);
          expect(grid.indexAt(at + tick), i);
          expect(grid.boundary(at - tick), i);
          expect(grid.boundary(at), i);
          expect(grid.boundary(at + tick), i + 1);
        }
      },
    );
  }
}
