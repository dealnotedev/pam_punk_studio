import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';

class TrimControls extends StatelessWidget {
  const TrimControls({
    super.key,
    required this.onSetStart,
    required this.onSetEnd,
    required this.onReset,
  });

  final VoidCallback? onSetStart;
  final VoidCallback? onSetEnd;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final accent = theme.colorScheme.secondary;
    final border = Color.lerp(theme.border, accent, 0.28)!;
    final trimBackground = Color.alphaBlend(
      accent.withValues(alpha: 0.08),
      theme.surfaceSecondary,
    );
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: theme.textColorPrimary,
      disabledForegroundColor: theme.textColorDisabled,
      overlayColor: accent,
      minimumSize: const Size(44, 40),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      shape: const RoundedRectangleBorder(),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );

    Widget button({
      required String label,
      required String tooltip,
      required Widget icon,
      required VoidCallback? onPressed,
      ButtonStyle? style,
    }) => Flexible(
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: TextButton(
          onPressed: onPressed,
          style: style ?? buttonStyle,
          child: Semantics(
            label: tooltip,
            excludeSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Material(
      color: trimBackground,
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(10),
          bottomRight: Radius.circular(10),
        ),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            label: l10n.setStart,
            tooltip: l10n.setStartHere,
            icon: CustomPaint(
              size: const Size.square(17),
              painter: _TrimMarker(
                isStart: true,
                color: onSetStart == null ? theme.textColorDisabled : accent,
              ),
            ),
            onPressed: onSetStart,
          ),
          SizedBox(width: 1, height: 20, child: ColoredBox(color: border)),
          button(
            label: l10n.setEnd,
            tooltip: l10n.setEndHere,
            icon: CustomPaint(
              size: const Size.square(17),
              painter: _TrimMarker(
                isStart: false,
                color: onSetEnd == null ? theme.textColorDisabled : accent,
              ),
            ),
            onPressed: onSetEnd,
          ),
          button(
            label: l10n.resetTrim,
            tooltip: l10n.wholeClip,
            icon: const Icon(Icons.restart_alt_rounded, size: 17),
            onPressed: onReset,
            style: buttonStyle.copyWith(
              backgroundColor: WidgetStatePropertyAll(theme.surfaceTertiary),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrimMarker extends CustomPainter {
  const _TrimMarker({required this.isStart, required this.color});

  final bool isStart;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double offset) => isStart ? offset : size.width - offset;
    final center = size.height / 2;
    canvas.drawLine(
      Offset(x(3.5), center),
      Offset(x(13), center),
      Paint()
        ..color = color.withValues(alpha: 0.48)
        ..strokeWidth = 1.5,
    );
    canvas.drawPath(
      Path()
        ..moveTo(x(7), center - 5)
        ..lineTo(x(3.5), center - 5)
        ..lineTo(x(3.5), center + 5)
        ..lineTo(x(7), center + 5),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(Offset(x(13), center), 1.75, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TrimMarker oldDelegate) =>
      oldDelegate.isStart != isStart || oldDelegate.color != color;
}
