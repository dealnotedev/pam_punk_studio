import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import '../app/ui/themes.dart';
import 'clip_cover_badge.dart';

class ClipRatingBadge extends StatelessWidget {
  const ClipRatingBadge({super.key, required this.rating});

  final int rating;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF20172A);
    return IgnorePointer(
      child: Semantics(
        label: context.l10n.clipRatingValueLabel(rating),
        excludeSemantics: true,
        child: ClipCoverBadge(
          label: '$rating',
          background: clipRatingColor(Themes.dark, rating),
          foreground: ink,
          icon: const ClipRatingStar(color: ink, size: ClipCoverBadge.iconSize),
        ),
      ),
    );
  }
}
