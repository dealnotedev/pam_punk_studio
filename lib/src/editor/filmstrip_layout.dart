import 'time/playback_clock.dart';
import 'time/time_edit.dart';
import 'time/time_map.dart';
import 'timeline_window.dart';

/// One pass of a time edit that changes how the footage plays. [pass] counts
/// from one, and [count] is the number of passes of the same edit.
typedef TimeBand = ({
  Duration start,
  Duration end,
  TimeEdit edit,
  int pass,
  int count,
});

/// A visible output window sampled on the same source frame grid as preview.
/// Tile widths are measured in output microseconds and sum to the window span.
final class FilmstripLayout {
  FilmstripLayout(TimeMap map, TimelineWindow window, int count, double? rate) {
    final clock = PlaybackClock(map, (rate ?? 30).clamp(1.0, 240.0));
    final edges = {window.start};
    for (final pass in map.plan!.passes) {
      if (!pass.freeze) continue;
      final start = map.start + pass.start;
      final end = map.start + pass.end;
      if (!window.intersects(start, end)) continue;
      holds.add((start: start, end: end));
      // A Freeze & Skip replaces footage. Playback continues after it.
      if (pass.to > pass.from) skips.add(end);
      if (start > window.start) edges.add(start);
      if (end < window.end) edges.add(end);
    }
    for (final (:edit, :passes) in map.timeEdits) {
      for (final (i, pass) in passes.indexed) {
        if (!window.intersects(pass.start, pass.end)) continue;
        bands.add((
          start: pass.start,
          end: pass.end,
          edit: edit,
          pass: i + 1,
          count: passes.length,
        ));
      }
    }
    edges.add(window.end);
    // Snap tile boundaries to held frames. For dense edits keep the normal
    // decode budget and mark every hold with its exact overlay instead.
    final stops = edges.length <= count + 1
        ? edges.skip(1).toList()
        : [window.end];
    var from = window.start;
    for (final (i, to) in stops.indexed) {
      final remaining = stops.length - i - 1;
      final until = (window.fraction(to) * count).round().clamp(
        positions.length + 1,
        count - remaining,
      );
      final tiles = until - positions.length;
      final span = to - from;
      var left = from;
      for (var j = 1; j <= tiles; j++) {
        final right = from + span * j ~/ tiles;
        final center = left + (right - left) ~/ 2;
        widths.add((right - left).inMicroseconds);
        if (center < map.start || center >= map.timelineEnd) {
          positions.add(map.timelineSource(center));
        } else {
          final index = clock.indexAt(center - map.start);
          final source = clock.timeAt(clock.sample(index).index);
          positions.add(
            source < map.end
                ? source
                : map.end - const Duration(microseconds: 1),
          );
        }
        left = right;
      }
      from = to;
    }
  }

  final positions = <Duration>[];
  final widths = <int>[];
  final holds = <TimelineWindow>[];

  /// Where a Freeze & Skip resumes later footage.
  final skips = <Duration>[];

  /// Labelled passes of every time edit in the window, in playback order.
  final bands = <TimeBand>[];
}
