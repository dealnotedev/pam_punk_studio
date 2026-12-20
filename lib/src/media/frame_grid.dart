import 'dart:math' as math;

/// Decoder, preview and filmstrip sample the same bounded recording rate.
double previewFrameRate(double? rate) => (rate ?? 30.0).clamp(1.0, 240.0);

/// A full frame rounded up for tolerances. Never accumulate this period
/// to address frames, since fractional rates would drift.
Duration framePeriod(double rate) =>
    Duration(microseconds: (Duration.microsecondsPerSecond / rate).ceil());

/// A half-open span of output frames. A representative time is present only
/// when the interval would otherwise fall entirely between samples.
typedef FrameSpan = ({int first, int end, Duration? representative});

/// The nearest recording frame, also used for the total number of frames
/// in a clip. Pass boundaries inside a clip use [outputFrame] instead.
int roundedFrame(Duration time, double fps) =>
    (time.inMicroseconds * fps / Duration.microsecondsPerSecond).round();

/// The first output frame at or after [time]. Invert the microsecond
/// rounding of frame times so a moment authored on a fractional-rate frame
/// lands on that exact frame. Time edit passes, layers and effects all use
/// this rule, so they switch on the same output frame.
int outputFrame(Duration time, double fps) =>
    _boundary(time.inMicroseconds, Duration.microsecondsPerSecond / fps);

int _boundary(int micros, double period) => ((micros - .5) / period).ceil();

/// The frame on screen at [time]: the last frame that starts at or before
/// it. Frame times are rounded to whole microseconds, so allow half a
/// microsecond. The playhead and uninterrupted footage use this rule.
int frameShown(Duration time, double fps) =>
    ((time.inMicroseconds + .5) * fps / Duration.microsecondsPerSecond).floor();

/// When [frame] starts, rounded to whole microseconds.
Duration frameTime(int frame, double fps) => Duration(
  microseconds: (frame * Duration.microsecondsPerSecond / fps).round(),
);

/// Constant-rate frame grid over an interval, anchored at its start.
final class FrameGrid {
  FrameGrid(this.start, this.end, this.fps)
    : _period = Duration.microsecondsPerSecond / fps,
      count = math.max(end > start ? 1 : 0, roundedFrame(end - start, fps));

  final Duration start, end;
  final double fps;
  final double _period;
  final int count;

  Duration time(int frame) => start + frameTime(frame, fps);

  int get _last => math.max(0, count - 1);

  /// Playback rests on the last picture at the exclusive end of the clip.
  Duration get lastTime => time(_last);

  int indexAt(Duration position) =>
      frameShown(position - start, fps).clamp(0, _last);

  /// First frame at or after the timestamp.
  int boundary(Duration value) => _boundary(
    value.inMicroseconds - start.inMicroseconds,
    _period,
  ).clamp(0, count);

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
