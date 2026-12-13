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
  });

  final Size available;
  final ({int width, int height})? sourceSize;
  final TikTokCrop? crop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    var viewport = available;
    var frame = available;
    final source = sourceSize;
    final mode = crop;
    if (source != null && mode != null) {
      final region = mode.sourceSize(source);
      if (region.width > 0 && region.height > 0) {
        final scale = math.min(
          available.width / region.width,
          available.height / region.height,
        );
        viewport = Size(region.width * scale, region.height * scale);
        frame = Size(source.width * scale, source.height * scale);
      }
    }

    // Keep the same video texture mounted when switching profiles.
    return Center(
      child: SizedBox.fromSize(
        size: viewport,
        child: ClipRect(
          child: OverflowBox(
            minWidth: frame.width,
            maxWidth: frame.width,
            minHeight: frame.height,
            maxHeight: frame.height,
            child: child,
          ),
        ),
      ),
    );
  }
}
