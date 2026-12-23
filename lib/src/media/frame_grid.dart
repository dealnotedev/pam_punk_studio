import 'dart:math' as math;

/// Decoder, preview and filmstrip sample the same bounded recording rate.
double previewFrameRate(double? rate) => (rate ?? 30.0).clamp(1.0, 240.0);

/// Recorders report averages such as 59.99977 for 60 fps captures. Use the
/// same nominal rate when choosing the output rate and checking whether
/// slow motion needs extra frames. Keep the actual rate for indexing.
double standardFrameRate(double fps) {
  // The 0.05% window cannot reach from 60 to 59.94, which are 0.1% apart.
  const tolerance = 0.0005;
  final integer = fps.roundToDouble();
  if ((fps - integer).abs() <= fps * tolerance) return integer;
  final ntscBase = (fps * 1.001).round();
  final ntsc = ntscBase * 1000 / 1001;
  const ntscBases = {24, 30, 48, 60, 120, 240};
  if (ntscBases.contains(ntscBase) && (fps - ntsc).abs() <= fps * tolerance) {
    return ntsc;
  }
  return fps;
}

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

/// The first output frame at or after [time]. Compare actual rounded
/// timestamps in both directions. At half a microsecond, dividing by a
/// floating-point period can put the same frame on the wrong side.
int outputFrame(Duration time, double fps) {
  final nearest = roundedFrame(time, fps);
  return frameMicroseconds(nearest, fps).round() < time.inMicroseconds
      ? nearest + 1
      : nearest;
}

/// The frame on screen at [time]: the last frame that starts at or before
/// it. The playhead and uninterrupted footage use this rule.
int frameShown(Duration time, double fps) {
  final nearest = roundedFrame(time, fps);
  return frameMicroseconds(nearest, fps).round() > time.inMicroseconds
      ? nearest - 1
      : nearest;
}

/// Unrounded frame start for comparing truncated decoder timestamps.
double frameMicroseconds(int frame, double fps) =>
    frame * Duration.microsecondsPerSecond / fps;

/// When [frame] starts, rounded to whole microseconds.
Duration frameTime(int frame, double fps) =>
    Duration(microseconds: frameMicroseconds(frame, fps).round());

/// Constant-rate frame grid over an interval, anchored at its start.
final class FrameGrid {
  FrameGrid(this.start, this.end, this.fps)
    : count = math.max(end > start ? 1 : 0, roundedFrame(end - start, fps));

  final Duration start, end;
  final double fps;
  final int count;

  Duration time(int frame) => start + frameTime(frame, fps);

  int get _last => math.max(0, count - 1);

  /// Playback rests on the last picture at the exclusive end of the clip.
  Duration get lastTime => time(_last);

  int indexAt(Duration position) =>
      frameShown(position - start, fps).clamp(0, _last);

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
    final frame = roundedFrame(middle - start, fps).clamp(0, count - 1);
    return (first: frame, end: frame + 1, representative: middle);
  }
}
