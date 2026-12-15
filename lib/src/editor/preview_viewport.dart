import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../export/encoding_plan.dart';

/// Fits the selected crop into the player without resizing its controls.
class PreviewViewport extends StatelessWidget {
  const PreviewViewport({
    super.key,
    required this.available,
    required this.sourceSize,
    required this.crop,
    required this.child,
    this.filter,
    this.frameColor,
  });

  final Size available;
  final ({int width, int height})? sourceSize;
  final VideoCrop? crop;
  final Widget child;
  final Widget Function(Widget)? filter;

  /// The surrounding player leaves space for this outline outside the video.
  final Color? frameColor;

  @override
  Widget build(BuildContext context) {
    var viewport = available;
    var frame = available;
    var alignment = Alignment.center;
    final source = sourceSize;
    final mode = crop;
    if (source != null &&
        (mode != null || filter != null || frameColor != null)) {
      final region = mode?.sourceSize(source) ?? source;
      if (region.width > 0 && region.height > 0) {
        final scale = math.min(
          available.width / region.width,
          available.height / region.height,
        );
        viewport = Size(region.width * scale, region.height * scale);
        frame = Size(source.width * scale, source.height * scale);
        if (mode != null) {
          final origin = mode.origin(source);
          double align(int start, int margin) =>
              margin == 0 ? 0 : 2 * start / margin - 1;
          alignment = Alignment(
            align(origin.x, source.width - region.width),
            align(origin.y, source.height - region.height),
          );
        }
      }
    }

    // Filter the crop, excluding letterboxing and the hidden source margins.
    final clipped = ClipRect(
      child: OverflowBox(
        alignment: alignment,
        minWidth: frame.width,
        maxWidth: frame.width,
        minHeight: frame.height,
        maxHeight: frame.height,
        child: child,
      ),
    );
    final color = frameColor;
    return Center(
      child: SizedBox.fromSize(
        size: viewport,
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            filter?.call(clipped) ?? clipped,
            if (color != null && source != null && !viewport.isEmpty)
              Positioned.fromRect(
                rect: (Offset.zero & viewport).inflate(3),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(border: Border.all(color: color)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
