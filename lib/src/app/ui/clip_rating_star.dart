import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'themes.dart';

Color clipRatingColor(ThemeData theme, int stars) {
  final coral = theme.dark ? const Color(0xFFFF8088) : const Color(0xFFAD3545);
  final amber = theme.dark ? const Color(0xFFFFCC66) : const Color(0xFF875A00);
  if (stars <= 5) {
    return Color.lerp(coral, amber, (stars - 1) / 4)!;
  }
  return Color.lerp(amber, theme.positiveColor, (stars - 5) / 5)!;
}

class ClipRatingStar extends StatelessWidget {
  const ClipRatingStar({
    super.key,
    required this.color,
    this.filled = true,
    this.size = 16,
  });

  final Color color;
  final bool filled;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _StarPainter(color: color, filled: filled),
  );
}

class _StarPainter extends CustomPainter {
  const _StarPainter({required this.color, required this.filled});

  static final _star = _makePath();

  final Color color;
  final bool filled;

  static Path _makePath() {
    final path = Path();
    for (var index = 0; index < 10; index++) {
      final angle = index * math.pi / 5 - math.pi / 2;
      final radius = index.isEven ? 7.2 : 3.45;
      final x = 8 + math.cos(angle) * radius;
      final y = 8 + math.sin(angle) * radius;
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 16, size.height / 16);
    canvas.drawPath(
      _star,
      Paint()
        ..color = color
        ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.15,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StarPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.filled != filled;
}
