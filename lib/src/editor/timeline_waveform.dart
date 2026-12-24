import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../media/source_waveform.dart';
import 'time/time_map.dart';
import 'timeline_window.dart';

/// Project the recording onto the same ruler as the frames. A column can
/// straddle a jump (e.g. a replay), so sample each pass separately. Taking
/// the range between the two outside edges would include unrelated audio.
List<({double peak, bool muted})> waveformColumns(
  SourceWaveform source,
  TimelineWindow window,
  TimeMap? map,
  int count,
) {
  final columns = List.filled(count, (peak: 0.0, muted: false));
  if (window.span <= Duration.zero || count == 0) return columns;

  void project(
    Duration start,
    Duration end,
    Duration Function(Duration) recording, {
    bool muted = false,
  }) {
    if (end <= start || !window.intersects(start, end)) return;
    final first = (window.fraction(start) * count).floor();
    final until = (window.fraction(end) * count).ceil();
    final left = window.timeAt(first / count);
    var a = recording(left < start ? start : left);
    for (var i = first; i < until; i++) {
      final right = window.timeAt((i + 1) / count);
      final b = recording(right > end ? end : right);
      final peak = a < b ? source.peakBetween(a, b) : source.peakBetween(b, a);
      if (peak > columns[i].peak) columns[i] = (peak: peak, muted: muted);
      a = b;
    }
  }

  final plan = map?.plan;
  if (map == null || plan == null) {
    project(window.start, window.end, (time) => time);
  } else {
    // The untrimmed margins still play at recording speed. Holds have no
    // original audio, including Freeze & Skip which also consumes footage.
    project(window.start, map.start, (time) => time);
    for (final pass in plan.passes) {
      if (pass.freeze) continue;
      project(
        map.start + pass.start,
        map.start + pass.end,
        (time) => map.start + pass.edgeAt(time - map.start),
        muted: pass.mute,
      );
    }
    project(
      map.timelineEnd,
      window.end,
      (time) => map.end + (time - map.timelineEnd),
    );
  }
  return columns;
}

class TimelineWaveform extends CustomPainter {
  const TimelineWaveform({
    required this.source,
    required this.window,
    required this.map,
    required this.color,
    required this.mutedColor,
  });

  final SourceWaveform source;
  final TimelineWindow window;
  final TimeMap? map;
  final Color color, mutedColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final count = math.max(1, (size.width / 2.5).floor());
    final step = size.width / count;
    final columns = waveformColumns(source, window, map, count);
    final paint = Paint();
    final center = size.height / 2;
    canvas.drawRect(
      Rect.fromLTWH(0, center - .5, size.width, 1),
      paint..color = color.withValues(alpha: .35),
    );
    for (final (i, column) in columns.indexed) {
      if (column.peak == 0) continue;
      // A square-root scale keeps quiet speech visible beside loud shots.
      final height = 1 + math.sqrt(column.peak) * (size.height - 4);
      canvas.drawRect(
        Rect.fromLTWH(i * step + .4, center - height / 2, step - .8, height),
        paint..color = column.muted ? mutedColor : color,
      );
    }
  }

  @override
  bool shouldRepaint(TimelineWaveform old) =>
      old.source != source ||
      old.window != window ||
      old.map != map ||
      old.color != color ||
      old.mutedColor != mutedColor;
}
