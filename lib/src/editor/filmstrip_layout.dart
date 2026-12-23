import '../media/frame_grid.dart';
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
/// Tile widths sum to the visible footage in output microseconds. Supply
/// [timelineDuration] to include any recording after the cut in the strip.
final class FilmstripLayout {
  FilmstripLayout(
    TimeMap map,
    TimelineWindow viewport,
    int count,
    double? rate, {
    Duration? timelineDuration,
  }) {
    final window = viewport.media(timelineDuration ?? map.timelineEnd);
    if (window.span <= Duration.zero || count <= 0) return;
    final clock = PlaybackClock(map, previewFrameRate(rate));
    final edges = {window.start};
    for (final section in map.sections) {
      for (final (i, pass) in section.passes.indexed) {
        final start = map.start + pass.start;
        final end = map.start + pass.end;
        if (!window.intersects(start, end)) continue;
        if (pass.freeze) {
          holds.add((start: start, end: end));
          // A Freeze & Skip replaces footage. Playback continues after it.
          if (pass.to > pass.from) skips.add(end);
          if (start > window.start) edges.add(start);
          if (end < window.end) edges.add(end);
        }
        bands.add((
          start: start,
          end: end,
          edit: section.timing,
          pass: i + 1,
          count: section.passes.length,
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
