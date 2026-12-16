import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

class ClipCoverBadge extends StatelessWidget {
  const ClipCoverBadge({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    required this.icon,
  });

  static const iconSize = 14.0;

  final String label;
  final Color background;
  final Color foreground;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    const labelSize = 12.0;
    final labelStyle = DefaultTextStyle.of(context).style.copyWith(
      color: foreground,
      fontSize: labelSize,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.4,
      height: 1,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: background,
        shape: const BeveledRectangleBorder(
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(6),
            bottomLeft: Radius.circular(6),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const Gap(5),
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
