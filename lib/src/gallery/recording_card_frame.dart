import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../app/ui/themes.dart';
import '../app/ui/workspace_toolbar.dart';

/// The card handles activation separately from any controls above it.
class RecordingCardTapSurface extends StatelessWidget {
  const RecordingCardTapSurface({
    super.key,
    required this.onTap,
    required this.canRecycle,
  });

  final VoidCallback? onTap;
  final bool canRecycle;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: RecordingCardFrame.radius,
        onTap: onTap,
        mouseCursor: canRecycle ? SystemMouseCursors.grab : null,
        canRequestFocus: onTap != null,
        excludeFromSemantics: true,
        focusColor: Theme.of(context).colorScheme.secondary
            .withValues(alpha: 0.23),
        hoverColor: Colors.transparent,
      ),
    );
  }
}

/// The current recording is marked in the gutter without moving the card.
class RecordingCardFrame extends StatelessWidget {
  const RecordingCardFrame({
    super.key,
    this.selectedCaptionHeight,
    required this.child,
  });

  static const radius = BorderRadius.all(Radius.circular(8));
  static const _pointerSize = 18.0;

  /// Set only for the open recording to center its pointer beside the caption.
  final double? selectedCaptionHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = selectedCaptionHeight != null;
    return Stack(
      fit: StackFit.passthrough,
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
        if (selectedCaptionHeight case final captionHeight?)
          Positioned(
            left: -(WorkspaceToolbar.startPadding + _pointerSize) / 2,
            bottom: (captionHeight - _pointerSize) / 2,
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
