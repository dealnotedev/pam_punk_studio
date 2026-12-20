import 'dart:math' as math;

/// One continuous pass through a range of the trimmed recording. Input and
/// output offsets are relative to the start of their respective clips.
/// A pause has equal [from] and [to] because it consumes no source time.
final class TimePass {
  const TimePass({
    required this.from,
    required this.to,
    required this.start,
    required this.end,
    this.reverse = false,
    this.freeze = false,
    this.mute = false,
    this.initial = 1,
    this.finalRate = 1,
    this.uninterrupted = false,
  });

  final Duration from, to, start, end;
  final bool reverse, freeze, mute;
  final double initial, finalRate;

  /// Footage between time edits, played once at normal speed. It keeps the
  /// recording's own frames: each output frame shows the frame on screen at
  /// that moment of the recording, so the frames around an edit never shift.
  final bool uninterrupted;

  bool get ramp => initial != finalRate;
  Duration get input => to - from;
  Duration get output => end - start;

  /// Integrate the linear velocity curve then normalize to the exact endpoints.
  double sourceFraction(double t) =>
      t * (2 * initial + (finalRate - initial) * t) / (initial + finalRate);

  /// Rationalized inverse avoids cancellation for almost constant speeds.
  double outputFraction(double s) =>
      s *
      (initial + finalRate) /
      (initial +
          math.sqrt(initial * initial * (1 - s) + finalRate * finalRate * s));

  Duration sourceAt(Duration position) {
    if (freeze) return from;
    final t = ((position - start).inMicroseconds / output.inMicroseconds).clamp(
      0.0,
      1.0,
    );
    final offset = input * sourceFraction(t);
    if (reverse) {
      final result = to - offset - const Duration(microseconds: 1);
      return result < from ? from : result;
    }
    return from + offset;
  }

  /// The source time at [position] as a point between frames. A backward
  /// pass shows the frame just below it, which [sourceAt] returns.
  Duration edgeAt(Duration position) {
    final t = ((position - start).inMicroseconds / output.inMicroseconds).clamp(
      0.0,
      1.0,
    );
    final offset = input * sourceFraction(t);
    return reverse ? to - offset : from + offset;
  }

  Duration outputAt(Duration source) {
    if (from == to) return start;
    final s = ((source - from).inMicroseconds / input.inMicroseconds).clamp(
      0.0,
      1.0,
    );
    return start + output * outputFraction(reverse ? 1 - s : s);
  }
}

final class TimePlan {
  TimePlan(List<TimePass> passes) : passes = List.unmodifiable(passes);
  final List<TimePass> passes;
  Duration get duration => passes.last.end;
}
