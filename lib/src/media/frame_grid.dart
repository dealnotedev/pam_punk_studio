/// Map a trim on the source clock onto the constant-rate output grid.
final class FrameGrid {
  FrameGrid(this.start, Duration end, double fps)
    : _period = Duration.microsecondsPerSecond / fps,
      count =
          ((end - start).inMicroseconds * fps / Duration.microsecondsPerSecond)
              .round();

  final Duration start;
  final double _period;
  final int count;

  Duration time(int frame) =>
      start + Duration(microseconds: (frame * _period).round());

  /// First frame at or after the timestamp. Invert time()'s rounding so
  /// a layer authored on a fractional-rate frame lands on that exact frame.
  int boundary(Duration value) =>
      (((value - start).inMicroseconds - .5) / _period).ceil().clamp(0, count);
}
