import 'dart:math' as math;

import 'frame_grid.dart';
import 'speed_curve.dart';

/// An edit uses its own recording interval, even when it plays at 1×.
/// Uninterrupted footage instead keeps the recording's frame cadence across
/// edit boundaries, so a hold between two frames does not shift either one.
enum PassMode { forward, reverse, freeze, uninterrupted }

/// One continuous pass through a range of the trimmed recording. Input and
/// output offsets are relative to the start of their respective clips.
/// A pause has equal [from] and [to] because it consumes no source time.
final class TimePass {
  const TimePass({
    required this.from,
    required this.to,
    required this.start,
    required this.end,
    this.mode = PassMode.forward,
    bool mute = false,
    this.preservePitch = false,
    this.initial = 1,
    this.finalRate = 1,
    this.curve = SpeedCurve.linear,
    this.slowCurve = SlowMotionCurve.constant,
  }) : mute = mute || mode == PassMode.freeze;

  final Duration from, to, start, end;
  final PassMode mode;
  final bool mute;
  final bool preservePitch;

  /// Speed Ramp stores both endpoints. Slow Motion stores its target speed
  /// in both fields, with optional transitions to normal speed at the edges.
  final double initial, finalRate;
  final SpeedCurve curve;
  final SlowMotionCurve slowCurve;

  bool get reverse => mode == PassMode.reverse;
  bool get freeze => mode == PassMode.freeze;
  bool get uninterrupted => mode == PassMode.uninterrupted;
  bool get curvedSlowMotion =>
      slowCurve != SlowMotionCurve.constant && initial != 1;
  bool get ramp => initial != finalRate || curvedSlowMotion;
  Duration get input => to - from;
  Duration get output => end - start;

  double sourceFraction(double t) => curvedSlowMotion
      ? slowCurve.sourceFraction(t, initial)
      : curve.sourceFraction(t, initial, finalRate);

  double outputFraction(double s) => curvedSlowMotion
      ? slowCurve.outputFraction(s, initial)
      : curve.outputFraction(s, initial, finalRate);

  Duration sourceAt(Duration position) {
    if (freeze) return from;
    final edge = edgeAt(position);
    if (!reverse) return edge;
    return edge > from ? edge - const Duration(microseconds: 1) : from;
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

/// Half-open frame ranges `[first, first + input)` on the recording and
/// `[start, start + output)` on the video. `phase` is the fractional offset
/// into the first recording frame when converting uninterrupted footage.
typedef FramePass = ({
  int first,
  int input,
  int start,
  int output,
  double phase,
  bool canInterpolate,
});

final class TimePlan {
  TimePlan(List<TimePass> passes) : passes = List.unmodifiable(passes);
  final List<TimePass> passes;
  Duration get duration => passes.last.end;

  /// Use the same pass boundaries as export when offering interpolation.
  bool canInterpolate({required double sourceFps, required double outputFps}) {
    final grid = FrameGrid(Duration.zero, duration, outputFps);
    for (final (slot, pass) in passes.indexed) {
      if (pass.mode != PassMode.forward) continue;
      if (frames(slot, grid, sourceFps: sourceFps).canInterpolate) return true;
    }
    return false;
  }

  /// Preview and export allocate each pass on the same absolute output
  /// grid. A short pass may have no output frames. Never round its duration
  /// independently, even when several plays share the same input.
  FramePass frames(int slot, FrameGrid grid, {double? sourceFps}) {
    assert(grid.start == Duration.zero && grid.end == duration);
    final pass = passes[slot];
    final start = grid.boundary(pass.start);
    final output = grid.boundary(pass.end) - start;
    final rate = sourceFps ?? grid.fps;
    final int first, input;
    var phase = 0.0;
    switch (pass.mode) {
      case PassMode.freeze:
        first = _heldFrame(
          slot,
          rate == grid.fps ? grid : FrameGrid(Duration.zero, duration, rate),
        );
        input = 1;
      case PassMode.uninterrupted:
        // Express the shift once in recording frames. A whole-frame shift
        // is exact even if its timestamp rounded up and the start rounded
        // down. Use the same unrounded position for the frame and phase.
        final shift = pass.from - pass.start;
        final nearest = roundedFrame(shift, rate);
        final offset = frameTime(nearest, rate) == shift
            ? nearest.toDouble()
            : (shift.inMicroseconds + .5) *
                  rate /
                  Duration.microsecondsPerSecond;
        final ratio = rate / grid.fps;
        final at = start * ratio + offset;
        first = at.floor().clamp(0, _lastFrame(rate));
        if (rate == grid.fps) {
          input = math.max(1, output);
        } else {
          // Find the last frame the rate conversion reaches at the exact
          // ratio of the two frame rates.
          phase = (at - first).clamp(0.0, .999999);
          final shown = (phase + (output - 1 + .000001) * ratio).floor();
          input = math.max(1, shown + 1);
        }
      case PassMode.forward || PassMode.reverse:
        first = math.min(_lastFrame(rate), roundedFrame(pass.from, rate));
        input = math.max(1, roundedFrame(pass.to, rate) - first);
    }
    return (
      first: first,
      input: input,
      start: start,
      output: output,
      phase: phase,
      // A rounded boundary can give a 120 → 60 half-speed pass an extra
      // output slot even though the recording already supplies every frame.
      // Curved slow motion can need interpolation in the middle even when
      // the transitions together skip more pictures than the middle adds.
      canInterpolate:
          pass.mode == PassMode.forward &&
          pass.initial == pass.finalRate &&
          pass.initial < 1 &&
          input >= 2 &&
          (output > input || pass.curvedSlowMotion && output >= 2) &&
          standardFrameRate(rate) * pass.initial < grid.fps,
    );
  }

  /// The recording frame shown at [output] on the preview grid, relative
  /// to the cut. Find the first pass whose exclusive end is past the frame.
  ({int index, bool reverse}) sample(int output, FrameGrid grid) {
    final at = grid.time(output);
    var low = 0, high = passes.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (passes[mid].end <= at) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return (index: _sample(low, output, grid), reverse: passes[low].reverse);
  }

  /// Preview and export freeze the picture on screen at the start of the
  /// hold, evaluated at the recording rate even for a lower-rate export.
  int _heldFrame(int slot, FrameGrid grid) {
    final fps = grid.fps;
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
      if (!passes[slot].freeze) return _sample(slot, at, grid);
    }
  }

  int _lastFrame(double fps) =>
      math.max(0, roundedFrame(passes.last.to, fps) - 1);

  int _sample(int slot, int output, FrameGrid grid) {
    final pass = passes[slot];
    final span = frames(slot, grid);
    if (pass.freeze) return span.first;
    if (pass.uninterrupted) {
      // Footage between edits advances one recording frame per output frame.
      return (span.first + output - span.start).clamp(0, _lastFrame(grid.fps));
    }
    final count = span.input;
    final t = ((output - span.start) / math.max(1, span.output)).clamp(
      0.0,
      1.0,
    );
    final at = (pass.sourceFraction(t) * count + .000001).floor().clamp(
      0,
      count - 1,
    );
    return span.first + (pass.reverse ? count - 1 - at : at);
  }
}
