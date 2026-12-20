import '../../media/frame_grid.dart';
import 'time_map.dart';

/// Evaluate the same half-open, rounded frame intervals as the export
/// filters. This keeps both end frames of a boomerang at fractional rates.
final class PlaybackClock {
  PlaybackClock(this.map, double fps)
    : _grid = FrameGrid(Duration.zero, map.duration, fps),
      _offset = roundedFrame(map.start, fps);

  final TimeMap map;
  final FrameGrid _grid;
  final int _offset;
  double get fps => _grid.fps;

  int indexAt(Duration position) => _grid.indexAt(position);

  Duration timeAt(int index) => _grid.time(index);

  ({int index, bool reverse}) sample(int output) {
    final frame = map.plan?.sample(output, _grid);
    if (frame == null) return (index: _offset + output, reverse: false);
    return (index: _offset + frame.index, reverse: frame.reverse);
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
