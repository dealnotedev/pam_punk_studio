import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../text/caption.dart';
import 'effect_frame.dart';
import 'effect_kind.dart';
import 'effect_preview.dart';

/// An original miniature night drive gives every effect the same reference
/// for contrast, motion, highlights and straight edges.
class EffectThumbnail extends StatefulWidget {
  const EffectThumbnail({
    super.key,
    required this.effect,
    required this.active,
  });

  final EffectKind effect;
  final bool active;
  @override
  State<EffectThumbnail> createState() => _EffectThumbnailState();
}

class _EffectThumbnailState extends State<EffectThumbnail>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  void _sync() {
    if (widget.active && !MediaQuery.disableAnimationsOf(context)) {
      if (!_animation.isAnimating) _animation.repeat();
    } else {
      _animation.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(EffectThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.effect;
    final layer = Caption(
      id: 0,
      text: kind.label,
      effect: kind,
      start: Duration.zero,
      end: kind.duration,
      intensity: kind.defaultIntensity,
    );
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: _animation,
          builder: (context, _) {
            final t = _animation.isAnimating
                ? _animation.value
                : switch (kind) {
                    EffectKind.whiteFlash || EffectKind.blackFlash => .07,
                    EffectKind.spin => .16,
                    EffectKind.smoothZoom => .85,
                    _ => .26,
                  };
            return EffectPreview(
              frame: EffectFrame.sample(
                [layer],
                kind.duration * t,
                box.biggest.aspectRatio,
              ),
              child: CustomPaint(
                size: box.biggest,
                painter: _Drive(_animation.value),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Drive extends CustomPainter {
  const _Drive(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / 160, size.height / 90);
    const sky = Rect.fromLTWH(0, 0, 160, 90);
    canvas.drawRect(
      sky,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(0, 58),
          const [Color(0xff170e47), Color(0xff7145c8), Color(0xffff6aa6)],
          const [0, .55, 1],
        ),
    );
    final paint = Paint();
    void rect(num x, num y, num w, num h, int color) => canvas.drawRect(
      Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
      paint..color = Color(color),
    );
    void poly(List<Offset> points, int color) => canvas.drawPath(
      Path()..addPolygon(points, true),
      paint..color = Color(color),
    );
    const ink = 0xff18153b,
        lime = 0xffd6fa58,
        cyan = 0xff56e6ff,
        pink = 0xffff526e;
    for (var i = 0; i < 23; i++) {
      rect(
        (i * 71) % 158,
        (i * i * 3 + 5) % 27,
        i % 4 == 0 ? 1.4 : .7,
        .8,
        0xfff2f2ff,
      );
    }
    canvas.drawCircle(
      const Offset(104, 30),
      18,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 12),
          const Offset(0, 48),
          const [Color(0xffffef83), Color(0xffff5960)],
        ),
    );
    for (var i = 0; i < 5; i++) {
      rect(85, 30 + i * 3, 38, .65 + i * .28, 0xffc656ac);
    }
    for (var i = 0; i < 24; i++) {
      final h = 6 + (i * 13) % 19 + (i - 12).abs() * 1.5;
      final x = i * 7 - 2;
      rect(x, 57 - h, 7, h, i.isEven ? ink : 0xff332364);
      for (var j = 2; j < h - 1; j += 4) {
        if ((j * i) % 5 < 2) {
          rect(x + 2, 56 - h + j, 2, 1, i % 3 == 0 ? cyan : 0xffae7aff);
        }
      }
    }
    rect(0, 55, 160, 36, 0xff261643);
    rect(0, 55, 160, 1, cyan);
    for (final x in [-80.0, 8.0, 152.0, 240.0]) {
      final connect = 80 + (x - 80) * .13;
      poly([
        Offset(connect, 56),
        Offset(x, 90),
        Offset(x + 3, 90),
        Offset(connect + .5, 56),
      ], 0xff9f77ff);
    }
    for (var i = 0; i < 6; i++) {
      final f = (i + t) % 6 / 6;
      rect(0, 56 + 34 * f * f, 160, .5 + f * .5, 0xff8450ab);
    }
    canvas.translate(8 * math.sin(2 * math.pi * t), 0);
    rect(40, 67, 11, 10, ink);
    rect(87, 67, 11, 10, ink);
    poly(const [
      Offset(37, 70),
      Offset(39, 57),
      Offset(49, 54),
      Offset(56, 43),
      Offset(82, 43),
      Offset(91, 54),
      Offset(99, 57),
      Offset(101, 70),
      Offset(95, 74),
      Offset(43, 74),
    ], ink);
    poly(const [
      Offset(43, 57),
      Offset(57, 44),
      Offset(81, 44),
      Offset(94, 57),
    ], lime);
    poly(const [
      Offset(50, 55),
      Offset(59, 46),
      Offset(79, 46),
      Offset(87, 55),
    ], 0xff293369);
    poly(const [
      Offset(66, 46),
      Offset(78, 46),
      Offset(69, 55),
      Offset(57, 55),
    ], cyan);
    rect(40, 56, 58, 13, lime);
    rect(42, 60, 54, 7, ink);
    rect(44, 61, 14, 4, pink);
    rect(80, 61, 14, 4, pink);
    rect(50, 62, 8, 1, 0xffffe6aa);
    rect(80, 62, 8, 1, 0xffffe6aa);
    rect(64, 62, 10, 4, 0xfff5f5ff);
    rect(46, 72, 10, 2, cyan);
    rect(82, 72, 10, 2, cyan);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Drive oldDelegate) => oldDelegate.t != t;
}
