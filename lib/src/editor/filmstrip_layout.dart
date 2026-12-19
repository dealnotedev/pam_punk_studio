import 'time/playback_clock.dart';
import 'time/time_map.dart';
import 'timeline_window.dart';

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
      if (start > window.start) edges.add(start);
      if (end < window.end) edges.add(end);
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
}
