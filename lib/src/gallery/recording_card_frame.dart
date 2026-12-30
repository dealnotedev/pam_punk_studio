import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';

/// The grid and its overlays use the same dimensions to keep the seek bar
/// centered on the lower edge of the video, including at larger text scales.
class RecordingCardLayout {
  RecordingCardLayout({
    required this.width,
    required this.textScaler,
    required bool inEditor,
  }) : compact = inEditor || width < 280;

  final double width;
  final TextScaler textScaler;
  final bool compact;
  static const metadataSize = 12.0;

  double get coverInset => compact ? 9 : 13;
  double get titleSize => compact ? 15 : 17;
  double get captionGap => compact ? 2 : 8;
  EdgeInsets get captionPadding => compact
      ? const EdgeInsets.fromLTRB(10, 9, 10, 8)
      : const EdgeInsets.fromLTRB(17, 12, 17, 16);
  double _line(double size) => (textScaler.scale(size) * 1.35).ceilToDouble();
  double get titleHeight => _line(titleSize);
  double get metadataHeight =>
      math.max(compact ? 0 : 24.0, _line(metadataSize));
  double get captionHeight =>
      titleHeight + metadataHeight + captionGap + captionPadding.vertical;
  double get height =>
      (width - 2 * coverInset) * 9 / 16 + coverInset + captionHeight;
  bool get inlineTags => width >= 320 && textScaler.scale(metadataSize) <= 13;
}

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
    return PunkAction(
      depth: PunkDepth.flat,
      borderRadius: RecordingCardFrame.radius,
      color: Colors.transparent,
      onTap: onTap,
      mouseCursor: canRecycle ? SystemMouseCursors.grab : null,
      canRequestFocus: onTap != null,
      excludeFromSemantics: true,
      child: const SizedBox.expand(),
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

  static const _cornerRadius = 20.0;
  static const radius = BorderRadius.all(Radius.circular(_cornerRadius));
  static const coverRadius = BorderRadius.all(Radius.circular(12));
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
        PunkSurface(
          depth: selected ? PunkDepth.pressed : PunkDepth.panel,
          radius: _cornerRadius,
          child: Material(
            type: MaterialType.transparency,
            textStyle: theme.textTheme.bodyMedium!.copyWith(
              color: theme.textColorPrimary,
            ),
            shape: const RoundedRectangleBorder(borderRadius: radius),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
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
