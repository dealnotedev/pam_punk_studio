import 'dart:math' as math;

/// A half-open span of output frames. A representative time is present only
/// when the interval would otherwise fall entirely between samples.
typedef FrameSpan = ({int first, int end, Duration? representative});

/// Map a trim on the source clock onto the constant-rate output grid.
final class FrameGrid {
  FrameGrid(this.start, this.end, double fps)
    : _period = Duration.microsecondsPerSecond / fps,
      count = math.max(
        end > start ? 1 : 0,
        ((end - start).inMicroseconds * fps / Duration.microsecondsPerSecond)
            .round(),
      );

  final Duration start, end;
  final double _period;
  final int count;

  Duration time(int frame) =>
      start + Duration(microseconds: (frame * _period).round());

  /// First frame at or after the timestamp. Invert time()'s rounding so
  /// a layer authored on a fractional-rate frame lands on that exact frame.
  int boundary(Duration value) =>
      (((value - start).inMicroseconds - .5) / _period).ceil().clamp(0, count);

  /// Sample an otherwise invisible interval at its in-trim midpoint. Place
  /// the result on the nearest available frame, including at the tail.
  FrameSpan? span(Duration from, Duration until) {
    final a = from < start ? start : from;
    final b = until > end ? end : until;
    if (a >= b) return null;
    final first = boundary(a);
    final last = boundary(b);
    if (first < last) return (first: first, end: last, representative: null);
    final middle = a + (b - a) ~/ 2;
    final frame = ((middle - start).inMicroseconds / _period).round().clamp(
      0,
      count - 1,
    );
    return (first: frame, end: frame + 1, representative: middle);
  }
}
