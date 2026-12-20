import 'dart:math' as math;

/// A half-open span of output frames. A representative time is present only
/// when the interval would otherwise fall entirely between samples.
typedef FrameSpan = ({int first, int end, Duration? representative});

/// The first output frame at or after [time]. Invert the microsecond
/// rounding of frame times so a moment authored on a fractional-rate frame
/// lands on that exact frame. Time edit passes, layers and effects all use
/// this rule, so they switch on the same output frame.
int outputFrame(Duration time, double fps) =>
    ((time.inMicroseconds - .5) / (Duration.microsecondsPerSecond / fps))
        .ceil();

/// The frame on screen at [time]: the last frame that starts at or before
/// it. Frame times are rounded to whole microseconds, so allow half a
/// microsecond. The playhead and [footageFrame] use this rule.
int frameShown(Duration time, double fps) =>
    ((time.inMicroseconds + .5) * fps / Duration.microsecondsPerSecond).floor();

/// When [frame] starts, rounded to whole microseconds.
Duration frameTime(int frame, double fps) => Duration(
  microseconds: (frame * Duration.microsecondsPerSecond / fps).round(),
);

/// The recording frame on screen at output [frame] of footage that plays at
/// normal speed [shift] ahead of the video clock. Recording frames count
/// from the start of the cut at [sourceFps]. The footage between time edits
/// and holds use this rule in preview and export, so the frames around an
/// edit keep their place and a hold freezes the frame on screen.
int footageFrame(int frame, Duration shift, double fps, [double? sourceFps]) =>
    frameShown(shift + frameTime(frame, fps), sourceFps ?? fps);

/// Map a trim on the source clock onto the constant-rate output grid.
final class FrameGrid {
  FrameGrid(this.start, this.end, this.fps)
    : _period = Duration.microsecondsPerSecond / fps,
      count = math.max(
        end > start ? 1 : 0,
        ((end - start).inMicroseconds * fps / Duration.microsecondsPerSecond)
            .round(),
      );

  final Duration start, end;
  final double fps;
  final double _period;
  final int count;

  Duration time(int frame) =>
      start + Duration(microseconds: (frame * _period).round());

  /// First frame at or after the timestamp.
  int boundary(Duration value) =>
      outputFrame(value - start, fps).clamp(0, count);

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
