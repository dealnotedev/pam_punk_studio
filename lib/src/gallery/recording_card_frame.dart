import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../app/ui/themes.dart';
import '../app/ui/workspace_toolbar.dart';

/// The current recording is marked in the gutter without moving the card.
class RecordingCardFrame extends StatelessWidget {
  const RecordingCardFrame({
    super.key,
    required this.selected,
    this.captionHeight,
    required this.child,
  });

  static const radius = BorderRadius.all(Radius.circular(8));
  static const _pointerSize = 18.0;

  final bool selected;

  /// Horizontal export cards use the center of the whole row.
  final double? captionHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final captionHeight = this.captionHeight;
    return Stack(
      fit: StackFit.passthrough,
      alignment: Alignment.centerLeft,
      clipBehavior: Clip.none,
      children: [
        Material(
          color: selected
              ? Color.alphaBlend(
                  theme.accentColor.withValues(alpha: theme.dark ? .21 : .16),
                  theme.galleryCardSurface,
                )
              : theme.galleryCardSurface,
          textStyle: theme.textTheme.bodyMedium!.copyWith(
            color: selected ? theme.accentColor : theme.textColorPrimary,
          ),
          shape: const RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        if (selected)
          Positioned(
            left: -(WorkspaceToolbar.startPadding + _pointerSize) / 2,
            bottom: captionHeight == null
                ? null
                : (captionHeight - _pointerSize) / 2,
            child: IgnorePointer(
              child: PunkIcon(
                PunkGlyph.play,
                size: _pointerSize,
                color: theme.accentColor,
              ),
            ),
          ),
      ],
    );
  }
}
