import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import 'gallery_toggle.dart';

enum RatedClipSort { highestRated, newest, oldest, name }

class RatedClipSortToggle extends StatelessWidget {
  const RatedClipSortToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final RatedClipSort value;
  final ValueChanged<RatedClipSort>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GalleryToggle<RatedClipSort>(
      label: l10n.highlightsRatedSort,
      value: value,
      onChanged: onChanged,
      options: [
        GalleryToggleOption(
          RatedClipSort.highestRated,
          l10n.highlightsSortRating,
          semanticLabel: l10n.highlightsSortHighestRated,
          leading: (selected, color) =>
              ClipRatingStar(size: 12, filled: selected, color: color),
        ),
        GalleryToggleOption(RatedClipSort.newest, l10n.highlightsSortNewest),
        GalleryToggleOption(RatedClipSort.oldest, l10n.highlightsSortOldest),
        GalleryToggleOption(
          RatedClipSort.name,
          l10n.highlightsSortAlphabetical,
          semanticLabel: l10n.highlightsSortName,
        ),
      ],
    );
  }
}
