import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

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
  Widget build(BuildContext context) => PunkIcon(
    filled ? PunkGlyph.favoriteFilled : PunkGlyph.favorite,
    color: color,
    size: size,
  );
}
