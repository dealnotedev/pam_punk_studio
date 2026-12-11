import 'package:material_ui/material_ui.dart';

import 'themes.dart';

class TrimRangeWordmark extends StatelessWidget {
  const TrimRangeWordmark({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: title,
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
    );
  }
}

class _TrimRangePainter extends CustomPainter {
  const _TrimRangePainter({required this.accent, required this.playhead});

  final Color accent;
  final Color playhead;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 1.0;
    const top = 1.0;
    const arm = 3.0;
    final right = size.width - left;
    final bottom = size.height - 4;
    final brackets = Path()
      ..moveTo(left + arm, top)
      ..lineTo(left, top)
      ..lineTo(left, bottom)
      ..lineTo(left + arm, bottom)
      ..moveTo(right - arm, top)
      ..lineTo(right, top)
      ..lineTo(right, bottom)
      ..lineTo(right - arm, bottom);
    canvas.drawPath(
      brackets,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );

    final track = size.height - 2;
    canvas.drawLine(
      Offset(left + arm, track),
      Offset(right - arm, track),
      Paint()..color = accent.withValues(alpha: 0.65),
    );

    final center = size.width / 2;
    final marker = Path()
      ..moveTo(center - 2, track - 2)
      ..lineTo(center + 2, track - 2)
      ..lineTo(center + 2, track - 0.5)
      ..lineTo(center, track + 1.5)
      ..lineTo(center - 2, track - 0.5)
      ..close();
    canvas.drawPath(marker, Paint()..color = playhead);
  }

  @override
  bool shouldRepaint(_TrimRangePainter oldDelegate) =>
      accent != oldDelegate.accent || playhead != oldDelegate.playhead;
}
