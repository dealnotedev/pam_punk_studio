import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'listener_ui/themes.dart';

const _violet = Color(0xFFA58AFF);
const _cyan = Color(0xFF56E6FF);
const _ink = Color(0xFF0D0D23);

class EncodingEffect extends StatefulWidget {
  const EncodingEffect({
    super.key,
    required this.progress,
    required this.percentage,
    required this.status,
    required this.semanticsLabel,
    required this.stopping,
  });

  final double? progress;
  final String? percentage;
  final String status;
  final String semanticsLabel;
  final bool stopping;

  @override
  State<EncodingEffect> createState() => _EncodingEffectState();
}

class _EncodingEffectState extends State<EncodingEffect>
    with SingleTickerProviderStateMixin {
  late final _orbit = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(covariant EncodingEffect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stopping != oldWidget.stopping) _updateMotion();
  }

  void _updateMotion() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _orbit.stop();
      _orbit.value = 0;
    } else if (widget.stopping) {
      _orbit.stop();
    } else if (!_orbit.isAnimating) {
      _orbit.repeat();
    }
  }

  @override
  void dispose() {
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = widget.progress ?? 0;
    final still = MediaQuery.disableAnimationsOf(context) || widget.stopping;
    return TweenAnimationBuilder<double>(
      key: ValueKey(still),
      tween: Tween(begin: still ? progress : 0.0, end: progress),
      duration: still ? Duration.zero : const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, charge, readout) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.36,
            ),
            child: AspectRatio(
              aspectRatio: 2,
              child: ClipPath(
                clipper: const ShapeBorderClipper(
                  shape: BeveledRectangleBorder(
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(8),
                      bottomRight: Radius.circular(12),
                    ),
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const RepaintBoundary(
                      child: CustomPaint(painter: _StagePainter()),
                    ),
                    Center(
                      child: FractionallySizedBox(
                        heightFactor: 0.94,
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _CrystalPainter(charge, _orbit),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const PositionedDirectional(
                      start: 12,
                      top: 10,
                      child: Text(
                        'FFmpeg',
                        style: TextStyle(
                          color: Color(0xFFC8C1E5),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          readout!,
          const SizedBox(height: 6),
          SizedBox(
            height: 9,
            child: CustomPaint(painter: _ChargePainter(charge, theme.border)),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              widget.status,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            container: true,
            label: widget.semanticsLabel,
            value: widget.percentage,
            excludeSemantics: true,
            child: Text(
              widget.percentage ?? '—',
              style: TextStyle(
                color: theme.accentColor,
                fontSize: 25,
                fontWeight: FontWeight.w800,
                fontStyle: FontStyle.italic,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StagePainter extends CustomPainter {
  const _StagePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.30),
          radius: 0.65,
          colors: [Color(0xFF292052), Color(0xFF171531), _ink],
          stops: [0, 0.55, 1],
        ).createShader(bounds),
    );

    final grid = Paint()..color = _violet.withValues(alpha: 0.13);
    final offset = size.height * 0.42;
    for (var x = -offset; x < size.width; x += 27) {
      canvas.drawLine(Offset(x + offset, 0), Offset(x, size.height), grid);
    }
    for (var y = 14.0; y < size.height; y += 27) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final corner = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.30, 0)
      ..lineTo(0, size.height * 0.52)
      ..close();
    canvas.drawPath(corner, Paint()..color = _violet.withValues(alpha: 0.10));
    canvas.save();
    canvas.translate(size.width, size.height);
    canvas.rotate(math.pi);
    canvas.drawPath(corner, Paint()..color = _cyan.withValues(alpha: 0.06));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StagePainter oldDelegate) => false;
}

class _CrystalPainter extends CustomPainter {
  _CrystalPainter(this.charge, this.orbit) : super(repaint: orbit);

  final double charge;
  final Animation<double> orbit;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.shortestSide / 160 * (0.87 + charge * 0.14));
    final phase = orbit.value * 2 * math.pi;

    final glow = Rect.fromCircle(center: Offset.zero, radius: 67);
    canvas.drawOval(
      glow,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _cyan.withValues(alpha: 0.20 + charge * 0.19),
            _violet.withValues(alpha: 0.16),
            _violet.withValues(alpha: 0),
          ],
        ).createShader(glow),
    );

    final orbitBounds = Rect.fromCenter(
      center: Offset.zero,
      width: 134,
      height: 71,
    );
    final orbitStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.save();
    canvas.rotate(-0.46);
    canvas.drawOval(
      orbitBounds,
      orbitStroke..color = _violet.withValues(alpha: 0.44),
    );
    canvas.drawArc(
      orbitBounds,
      phase,
      0.9 + charge * 1.5,
      false,
      orbitStroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..color = _cyan.withValues(alpha: 0.55 + charge * 0.35),
    );
    canvas.restore();

    canvas.save();
    canvas.rotate(0.5);
    canvas.drawArc(
      orbitBounds.deflate(6),
      -phase - 0.32,
      3.5,
      false,
      orbitStroke
        ..strokeWidth = 1
        ..color = _violet.withValues(alpha: 0.30 + charge * 0.24),
    );
    canvas.restore();

    const points = [
      Offset(0, -39),
      Offset(27, 0),
      Offset(0, 39),
      Offset(-27, 0),
    ];
    const facets = [Color(0xFFC9FCFF), _cyan, _violet, Color(0xFFE6D8FF)];
    final separation = 0.24 - charge * 0.17;
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      final shift = (a + b) * separation;
      final facet = Path()
        ..moveTo(shift.dx, shift.dy)
        ..lineTo(a.dx + shift.dx, a.dy + shift.dy)
        ..lineTo(b.dx + shift.dx, b.dy + shift.dy)
        ..close();
      final color = facets[i];
      canvas.drawPath(
        facet,
        Paint()
          ..shader = LinearGradient(
            colors: [
              color,
              color.withValues(alpha: 0.24 + charge * 0.42),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(facet.getBounds()),
      );
      canvas.drawPath(
        facet,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = color.withValues(alpha: 0.85),
      );
    }

    final spark = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.2;
    for (var i = 0; i < 9; i++) {
      final angle = i * 2.4 + phase * (i.isEven ? 1 : -1);
      final radius = 51.0 + i % 4 * 8;
      final point = Offset(
        math.cos(angle) * radius,
        math.sin(angle) * radius * 0.83,
      );
      spark.color = (i.isEven ? _cyan : _violet).withValues(
        alpha: 0.40 + 0.42 * charge,
      );
      final length = 1.2 + i % 3 + charge * 2;
      canvas.drawLine(
        point - Offset(length, 0),
        point + Offset(length, 0),
        spark,
      );
      canvas.drawLine(
        point - Offset(0, length),
        point + Offset(0, length),
        spark,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CrystalPainter oldDelegate) =>
      charge != oldDelegate.charge;
}

class _ChargePainter extends CustomPainter {
  const _ChargePainter(this.charge, this.trackColor);

  final double charge;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final count = (size.width / 17).round().clamp(12, 34);
    final step = size.width / count;
    final slant = math.min(3.0, step * 0.22);
    final gap = math.min(3.0, step * 0.25);
    final segments = Path();
    for (var i = 0; i < count; i++) {
      final left = step * i;
      final right = left + step - gap;
      segments
        ..moveTo(left + slant, 0)
        ..lineTo(right, 0)
        ..lineTo(right - slant, size.height)
        ..lineTo(left, size.height)
        ..close();
    }

    canvas.drawPath(segments, Paint()..color = trackColor);
    if (charge == 0) return;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * charge, size.height));
    canvas.drawPath(
      segments,
      Paint()
        ..shader = const LinearGradient(colors: [_violet, _cyan])
            .createShader(bounds),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ChargePainter oldDelegate) =>
      charge != oldDelegate.charge || trackColor != oldDelegate.trackColor;
}
