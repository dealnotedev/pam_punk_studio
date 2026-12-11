import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import '../app/ui/themes.dart';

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
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: clipRatingColor(Themes.dark, rating),
            shape: const BeveledRectangleBorder(
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(4),
                bottomRight: Radius.circular(6),
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 4, 6, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ClipRatingStar(color: ink, size: 12),
                const SizedBox(width: 2),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 15),
                  child: Text(
                    '$rating',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                      height: 1,
                    ),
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
