import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';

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

/// The selection marker sits in the gutter and never changes the card bounds.
class RecordingCardFrame extends StatelessWidget {
  const RecordingCardFrame({
    super.key,
    this.selected = false,
    required this.child,
  });

  static const radius = BorderRadius.all(Radius.circular(8));
  static const _markerWidth = 5.0;
  static const _markerInset = 4.0;

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Material(
          color: theme.galleryCardSurface,
          textStyle: theme.textTheme.bodyMedium!.copyWith(
            color: theme.textColorPrimary,
          ),
          shape: const RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        if (selected)
          Positioned(
            left: -(_markerWidth + _markerInset),
            top: _markerInset,
            bottom: _markerInset,
            width: _markerWidth,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.accentColor,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
