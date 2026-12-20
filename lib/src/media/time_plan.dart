import 'dart:math' as math;

import 'frame_grid.dart';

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

  /// The recording frame shown at [output] on the preview grid, relative
  /// to the cut. A hold always plays still, even if it holds a Reverse.
  ({int index, bool reverse}) sample(int output, double fps) {
    final slot = passes.indexWhere((p) => outputFrame(p.end, fps) > output);
    final i = slot < 0 ? passes.length - 1 : slot;
    final pass = passes[i];
    if (pass.freeze) return (index: heldFrame(i, fps), reverse: false);
    return (index: _sample(pass, output, fps), reverse: pass.reverse);
  }

  /// Preview and export freeze the picture on screen at the start of the
  /// hold, evaluated at the recording rate even for a lower-rate export.
  int heldFrame(int slot, double fps) {
    while (true) {
      final hold = passes[slot];
      final at = frameShown(hold.start, fps);
      if (slot == 0 || at >= outputFrame(hold.start, fps)) {
        // An exact frame boundary belongs to the hold itself.
        return frameShown(hold.from, fps).clamp(0, _lastFrame(fps));
      }
      // Between frames the picture belongs to an earlier pass. Skip any
      // passes shorter than a sample and follow adjacent holds back to it.
      do {
        slot--;
      } while (slot > 0 && outputFrame(passes[slot].start, fps) > at);
      final previous = passes[slot];
      if (!previous.freeze) return _sample(previous, at, fps);
    }
  }

  int _lastFrame(double fps) =>
      math.max(0, (passes.last.to.inMicroseconds * fps / 1000000).round() - 1);

  int _sample(TimePass pass, int output, double fps) {
    final start = outputFrame(pass.start, fps);
    final last = _lastFrame(fps);
    if (pass.uninterrupted) {
      // Footage between edits advances one recording frame per output frame.
      final first = footageFrame(start, pass.from - pass.start, fps);
      return (first + output - start).clamp(0, last);
    }
    int grid(Duration t) => (t.inMicroseconds * fps / 1000000).round();
    final first = grid(pass.from);
    final count = math.max(1, grid(pass.to) - first);
    final end = math.min(grid(duration), outputFrame(pass.end, fps));
    final length = math.max(1, end - start);
    final t = ((output - start) / length).clamp(0.0, 1.0);
    final at = (pass.sourceFraction(t) * count + .000001).floor().clamp(
      0,
      count - 1,
    );
    return (first + (pass.reverse ? count - 1 - at : at)).clamp(0, last);
  }
}
