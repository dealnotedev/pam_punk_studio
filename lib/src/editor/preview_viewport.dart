import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../export/encoding_plan.dart';

/// Fits the selected crop into the player without resizing its controls.
class PreviewViewport extends StatelessWidget {
  static const backgroundColor = Color(0xFF040406);

  const PreviewViewport({
    super.key,
    required this.available,
    required this.sourceSize,
    required this.crop,
    required this.child,
    this.filter,
  });

  final Size available;
  final ({int width, int height})? sourceSize;
  final VideoCrop? crop;
  final Widget child;
  final Widget Function(Widget)? filter;

  @override
  Widget build(BuildContext context) {
    var viewport = available;
    var frame = available;
    var alignment = Alignment.center;
    final source = sourceSize;
    final mode = crop;
    if (source != null && (mode != null || filter != null)) {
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
    return Center(
      child: SizedBox.fromSize(
        size: viewport,
        child: filter?.call(clipped) ?? clipped,
      ),
    );
  }
}
