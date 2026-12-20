import 'dart:math' as math;

import '../../media/frame_grid.dart';
import 'time_map.dart';

/// Evaluate the same half-open, rounded frame intervals as the export
/// filters. This keeps both end frames of a boomerang at fractional rates.
final class PlaybackClock {
  PlaybackClock(this.map, this.fps);

  final TimeMap map;
  final double fps;

  int _grid(Duration t) => (t.inMicroseconds * fps / 1000000).round();

  // Pass edges on the output clock use the same rule as the export filters.
  int _edge(Duration t) => t >= map.duration
      ? _grid(map.duration)
      : math.min(_grid(map.duration), outputFrame(t, fps));

  // timeAt rounds to the closest microsecond. Allow that rounding error at
  // any frame rate without mapping the last microsecond of a pass past it.
  int indexAt(Duration position) =>
      frameShown(position, fps).clamp(0, math.max(0, _grid(map.duration) - 1));

  Duration timeAt(int index) => frameTime(index, fps);

  ({int index, bool reverse}) sample(int output) {
    final offset = _grid(map.start);
    final plan = map.plan;
    if (plan == null) return (index: offset + output, reverse: false);
    final pass = plan.passes.firstWhere(
      (p) => _edge(p.end) > output,
      orElse: () => plan.passes.last,
    );
    // Like the export filter, hold the last available frame if a pass
    // reaches the exclusive end of the clip.
    final last = math.max(0, _grid(map.end - map.start) - 1);
    final shift = pass.from - pass.start;
    if (pass.freeze) {
      // A Pause or Freeze & Skip holds the frame on screen with the
      // playhead at its start. Before a start between output frames, that
      // is the frame the footage shows on the output frame before it.
      final held = footageFrame(frameShown(pass.start, fps), shift, fps);
      return (index: offset + held.clamp(0, last), reverse: false);
    }
    final start = _edge(pass.start);
    if (pass.uninterrupted) {
      // Footage between edits keeps the recording's frames. Like the export
      // filter, start on the frame on screen at the pass's first output
      // frame, then show one recording frame per output frame.
      final first = footageFrame(start, shift, fps);
      return (
        index: offset + (first + output - start).clamp(0, last),
        reverse: false,
      );
    }
    final first = _grid(pass.from);
    final count = math.max(1, _grid(pass.to) - first);
    final length = math.max(1, _edge(pass.end) - start);
    final t = ((output - start) / length).clamp(0.0, 1.0);
    final at = (pass.sourceFraction(t) * count + .000001).floor().clamp(
      0,
      count - 1,
    );
    return (
      index: offset + first + (pass.reverse ? count - 1 - at : at),
      reverse: pass.reverse,
    );
  }

  /// Keep moving as a control changes. Preserve the original moment for
  /// a rate edit, the play number for repeats and elapsed time for holds.
  Duration remapFrom(TimeMap previous, Duration position) {
    if (previous.end != map.end || previous.start != map.start) {
      return map.duration *
          (position.inMicroseconds / previous.duration.inMicroseconds).clamp(
            0.0,
            1.0,
          );
    }
    final before = previous.plan?.passes;
    final after = map.plan?.passes;
    if (before == null || after == null || position >= previous.duration) {
      return Duration.zero;
    }
    final i = before.indexWhere((p) => position < p.end);
    if (i < 0 || i >= after.length) return Duration.zero;
    final old = before[i], next = after[i];
    if (old.freeze || next.freeze) {
      final target = next.start + position - old.start;
      return target < next.end ? target : next.start;
    }
    return next.outputAt(old.sourceAt(position));
  }
}
