import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import '../app/ui/themes.dart';

class ClipRatingBadge extends StatelessWidget {
  const ClipRatingBadge({super.key, required this.rating});

  final int rating;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Semantics(
        label: context.l10n.clipRatingValueLabel(rating),
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: const ShapeDecoration(
            color: Color(0xE515132D),
            shape: BeveledRectangleBorder(
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(6),
                bottomLeft: Radius.circular(6),
              ),
              side: BorderSide(color: Color(0x66F5F4FF)),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRatingStar(
                  color: clipRatingColor(Themes.dark, rating),
                  size: 12,
                ),
                const SizedBox(width: 3),
                Text(
                  '$rating',
                  style: const TextStyle(
                    color: Color(0xFFF5F4FF),
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
