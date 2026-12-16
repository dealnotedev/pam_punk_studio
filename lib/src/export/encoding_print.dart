import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../media/video_engine.dart' show EncodeProgress;

/// Lays down violet halftone ink, then sweeps the original colors over it.
final class EncodingPrint {
  EncodingPrint({required int seed, required double aspectRatio})
    : _columns = (128 * aspectRatio).round().clamp(1, 128),
      _rows = (128 / aspectRatio).round().clamp(1, 128) {
    _points = Float32List(_columns * _rows * 2);
    var index = 0;
    for (var y = 0; y < _rows; y++) {
      final stagger = (y + seed).isEven ? .25 : .75;
      for (var x = 0; x < _columns; x++) {
        _points[index++] = x + stagger;
        _points[index++] = y + .5;
      }
    }
  }

  final int _columns;
  final int _rows;
  late final Float32List _points;
  final _halftone = Paint()
    ..color = const Color(0x99110938)
    ..strokeCap = StrokeCap.round
    ..strokeWidth = .55;

  // Map luminance to deep violet shadows and lavender highlights.
  // dart format off
  final _violet = Paint()
    ..colorFilter = const ColorFilter.matrix([
      .25, .39, .09, 0,  29,
      .25, .39, .09, 0, -12,
      .30, .47, .11, 0,  72,
        0,   0,   0, 1,   0,
    ]);
  // dart format on

  void paint(
    Canvas canvas,
    Size size,
    Image frame,
    double progress, {
    required bool motion,
  }) {
    final source = Rect.fromLTWH(
      0,
      0,
      frame.width.toDouble(),
      frame.height.toDouble(),
    );
    final bounds = Offset.zero & size;
    if (progress >= 1) {
      canvas.drawImageRect(frame, source, bounds, Paint());
      return;
    }

    canvas.drawImageRect(frame, source, bounds, _violet);
    canvas.save();
    canvas.scale(size.width / _columns, size.height / _rows);
    canvas.drawRawPoints(PointMode.points, _points, _halftone);
    canvas.restore();

    const cut = EncodeProgress.firstPassShare;
    final first = progress < cut;
    final fraction = first ? progress / cut : (progress - cut) / (1 - cut);
    final skew = math.min(size.height * .37, size.width * .48);
    final top = fraction * (size.width + skew);
    final bottom = top - skew;
    final edge = first ? size.width : 0.0;
    final sweep = Path()
      ..moveTo(edge, 0)
      ..lineTo(top, 0)
      ..lineTo(bottom, size.height)
      ..lineTo(edge, size.height)
      ..close();
    if (first) {
      canvas.drawPath(sweep, Paint()..color = const Color(0xD1181333));
    } else {
      canvas.save();
      canvas.clipPath(sweep);
      canvas.drawImageRect(frame, source, bounds, Paint());
      canvas.restore();
    }

    if (!motion || fraction <= 0) return;
    final ink = first ? const Color(0xFFCAA8FF) : const Color(0xFFD7FF66);
    final width = size.longestSide * .03;
    final trail = Path()
      ..moveTo(top, 0)
      ..lineTo(top - width, 0)
      ..lineTo(bottom - width, size.height)
      ..lineTo(bottom, size.height)
      ..close();
    canvas.drawPath(trail, Paint()..color = ink.withValues(alpha: .24));
    canvas.drawLine(
      Offset(top, 0),
      Offset(bottom, size.height),
      Paint()
        ..color = ink
        ..strokeWidth = width / 7,
    );
  }
}
