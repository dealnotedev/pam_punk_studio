import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../app/ui/timecode.dart';

class ClipDurationBadge extends StatelessWidget {
  const ClipDurationBadge({
    super.key,
    required this.duration,
    this.compact = false,
  });

  final Duration duration;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 6 : 9,
      vertical: compact ? 2 : 4,
    ),
    decoration: BoxDecoration(
      color: const Color(0xD0111225),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(
      timecode(duration, showMilliseconds: false),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white,
        fontSize: compact ? 11 : 13,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class ClipCoverBadge extends StatelessWidget {
  const ClipCoverBadge({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
  });

  static const iconSize = 14.0;

  final String label;
  final Color background;
  final Color foreground;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final textOnly = icon == null;
    final labelSize = textOnly ? 11.0 : 12.0;
    final labelStyle = DefaultTextStyle.of(context).style.copyWith(
      color: foreground,
      fontSize: labelSize,
      fontWeight: FontWeight.w700,
      letterSpacing: textOnly ? 0.45 : 0.4,
      height: 1,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(textOnly ? 6 : 8),
        boxShadow: textOnly
            ? null
            : const [
                BoxShadow(
                  color: Color(0x33101126),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ],
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: textOnly ? 7 : 9,
          vertical: 3,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon case final glyph?) ...[glyph, const Gap(5)],
            Flexible(
              child: Transform.translate(
                // Compensate for the font's baseline to center the visible glyphs.
                offset: Offset(
                  0,
                  MediaQuery.textScalerOf(context).scale(labelSize) / 8,
                ),
                child: Text(
                  label,
                  style: labelStyle,
                  strutStyle: StrutStyle.fromTextStyle(
                    labelStyle,
                    forceStrutHeight: true,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
