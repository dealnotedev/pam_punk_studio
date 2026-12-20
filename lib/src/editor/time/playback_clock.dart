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

  // timeAt rounds to the closest microsecond. Allow that rounding error at
  // any frame rate without mapping the last microsecond of a pass past it.
  int indexAt(Duration position) =>
      frameShown(position, fps).clamp(0, math.max(0, _grid(map.duration) - 1));

  Duration timeAt(int index) => frameTime(index, fps);

  ({int index, bool reverse}) sample(int output) {
    final offset = _grid(map.start);
    final plan = map.plan;
    if (plan == null) return (index: offset + output, reverse: false);
    final frame = plan.sample(output, fps);
    return (index: offset + frame.index, reverse: frame.reverse);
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
