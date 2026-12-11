import 'package:material_ui/material_ui.dart';

import 'themes.dart';

class TrimRangeWordmark extends StatefulWidget {
  const TrimRangeWordmark({super.key, required this.title});

  final String title;

  @override
  State<TrimRangeWordmark> createState() => _TrimRangeWordmarkState();
}

class _TrimRangeWordmarkState extends State<TrimRangeWordmark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 640),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion && _controller.isAnimating) _controller.reset();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Let the window drag area behind the wordmark receive pointer events.
    return MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (_) {
        if (!_reduceMotion && !_controller.isAnimating) {
          _controller.forward(from: 0);
        }
      },
      child: Semantics(
        label: widget.title,
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            textDirection: TextDirection.ltr,
            children: [
              CustomPaint(
                foregroundPainter: _TrimRangePainter(
                  accent: theme.accentColor,
                  playhead: theme.colorScheme.secondary,
                  collision: _controller,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(5, 2, 5, 4),
                  child: Text(
                    'PAM PUNK',
                    maxLines: 1,
                    style: TextStyle(
                      color: theme.textColorPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      fontStyle: FontStyle.italic,
                      height: 1,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'STUDIO',
                maxLines: 1,
                style: TextStyle(
                  color: theme.textColorSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.3,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrimRangePainter extends CustomPainter {
  _TrimRangePainter({
    required this.accent,
    required this.playhead,
    required this.collision,
  }) : super(repaint: collision);

  static const _contact = 0.35;
  static const _approach = Interval(0, _contact, curve: Curves.easeInCubic);
  static const _rebound = Interval(_contact, 1, curve: Curves.bounceOut);
  static const _impact = Interval(_contact, 0.65);

  final Color accent;
  final Color playhead;
  final Animation<double> collision;

  @override
  void paint(Canvas canvas, Size size) {
    const edge = 1.0;
    const arm = 3.0;
    final center = size.width / 2;
    final progress = collision.value;
    final travel =
        _approach.transform(progress) * (1 - _rebound.transform(progress));
    final left = edge + (center - arm - edge) * travel;
    final right = size.width - left;

    final impact = _impact.transform(progress);
    final hasImpact = progress >= _contact && impact < 1;
    final squeeze = hasImpact
        ? 3 * (1 - Curves.easeOutCubic.transform(impact))
        : 0.0;
    final top = edge + squeeze;
    final bottom = size.height - 4 - squeeze;
    final bracketPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    canvas.drawPath(_bracket(left, arm, top, bottom), bracketPaint);
    canvas.drawPath(_bracket(right, -arm, top, bottom), bracketPaint);

    final track = size.height - 2;
    canvas.drawLine(
      Offset(edge + arm, track),
      Offset(size.width - edge - arm, track),
      Paint()..color = accent.withValues(alpha: 0.65),
    );

    final marker = Path()
      ..moveTo(center - 2, track - 2)
      ..lineTo(center + 2, track - 2)
      ..lineTo(center + 2, track - 0.5)
      ..lineTo(center, track + 1.5)
      ..lineTo(center - 2, track - 0.5)
      ..close();
    canvas.drawPath(marker, Paint()..color = playhead);

    if (hasImpact) {
      _paintImpact(canvas, Offset(center, (top + bottom) / 2), impact);
    }
  }

  Path _bracket(double x, double arm, double top, double bottom) => Path()
    ..moveTo(x + arm, top)
    ..lineTo(x, top)
    ..lineTo(x, bottom)
    ..lineTo(x + arm, bottom);

  void _paintImpact(Canvas canvas, Offset center, double progress) {
    final radius = 4 + 5 * Curves.easeOutCubic.transform(progress);
    final color = playhead.withValues(alpha: 1 - progress);
    final star = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..lineTo(center.dx + 2, center.dy - 2)
      ..lineTo(center.dx + radius, center.dy)
      ..lineTo(center.dx + 2, center.dy + 2)
      ..lineTo(center.dx, center.dy + radius)
      ..lineTo(center.dx - 2, center.dy + 2)
      ..lineTo(center.dx - radius, center.dy)
      ..lineTo(center.dx - 2, center.dy - 2)
      ..close();
    canvas.drawPath(star, Paint()..color = color);

    final spark = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      center.translate(-radius - 1, -2),
      center.translate(-radius - 4, -4),
      spark,
    );
    canvas.drawLine(
      center.translate(radius + 1, 2),
      center.translate(radius + 4, 4),
      spark,
    );
  }

  @override
  bool shouldRepaint(_TrimRangePainter oldDelegate) =>
      accent != oldDelegate.accent ||
      playhead != oldDelegate.playhead ||
      collision != oldDelegate.collision;
}
