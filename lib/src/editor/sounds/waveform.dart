import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/ui/themes.dart';

/// Draw the largest peak in each column so narrow transients survive resizing.
class Waveform extends StatelessWidget {
  const Waveform({
    super.key,
    required this.peaks,
    this.position,
    this.start = 0,
    this.end = 1,
    this.trim = false,
    this.muted = false,
  });

  final List<double> peaks;
  final double? position;
  final double start, end;
  final bool trim, muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CustomPaint(
      painter: _WavePainter(
        peaks: peaks,
        start: start,
        end: end,
        position: position,
        trim: trim,
        accent: muted ? theme.textColorDisabled : theme.accentColor,
        head: theme.colorScheme.secondary,
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter({
    required this.peaks,
    required this.start,
    required this.end,
    required this.position,
    required this.trim,
    required this.accent,
    required this.head,
  });
  final List<double> peaks;
  final double? position;
  final double start, end;
  final bool trim;
  final Color accent, head;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty || size.isEmpty) return;
    final step = trim ? 3 : 3.5;
    final columns = math.max(1, (size.width / step).floor());
    final w = size.width / columns;
    final paint = Paint();
    final outside = accent.withValues(alpha: .25);
    final left = size.width * start;
    final right = size.width * end;
    final cursor = position == null ? null : size.width * position!;
    if (trim) {
      canvas.drawRect(
        Rect.fromLTRB(left, 0, right, size.height),
        paint..color = accent.withValues(alpha: .11),
      );
    }
    for (int i = 0; i < columns; i++) {
      final x = (i + .5) * w;
      var peak = peaks[i * peaks.length ~/ columns];
      for (
        int j = i * peaks.length ~/ columns + 1;
        j < (i + 1) * peaks.length ~/ columns;
        j++
      ) {
        peak = math.max(peak, peaks[j]);
      }
      final h = 2 + peak * (size.height - 6);
      paint.color = x < left || x > right
          ? outside
          : cursor != null && x < cursor
          ? head
          : accent;
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(x, size.height / 2),
          width: math.max(1, w - 1.2),
          height: h,
        ),
        paint,
      );
    }
    if (cursor != null) {
      canvas.drawRect(
        Rect.fromLTWH(cursor - .75, 0, 1.5, size.height),
        paint..color = head,
      );
    }
    if (!trim) return;
    for (final edge in [left, right]) {
      canvas.drawRect(
        Rect.fromLTWH(edge - 1, 0, 2, size.height),
        paint..color = accent,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(edge, size.height / 2),
            width: 7,
            height: 19,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
      canvas.drawRect(
        Rect.fromLTWH(edge - .6, size.height / 2 - 5, 1.2, 10),
        paint..color = head,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      peaks != old.peaks ||
      position != old.position ||
      start != old.start ||
      end != old.end ||
      trim != old.trim ||
      accent != old.accent ||
      head != old.head;
}
