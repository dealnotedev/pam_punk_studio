import 'dart:math' as math;
import 'dart:ui' as ui;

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
    this.matteColor,
  });

  final Size available;
  final ({int width, int height})? sourceSize;
  final VideoCrop? crop;
  final Widget child;
  final Widget Function(Widget)? filter;

  /// Fade the visible edges into this color. The child must be a reusable
  /// view of the same decoded frame, such as a Texture or RawImage.
  final Color? matteColor;

  @override
  Widget build(BuildContext context) {
    var viewport = available;
    var frame = available;
    var alignment = Alignment.center;
    final source = sourceSize;
    final mode = crop;
    if (source != null &&
        (mode != null || filter != null || matteColor != null)) {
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
    final picture = Center(
      child: SizedBox.fromSize(
        size: viewport,
        child: filter?.call(clipped) ?? clipped,
      ),
    );
    final matte = matteColor;
    if (matte == null) return picture;
    return ColoredBox(
      color: matte,
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [picture, ..._edges(viewport, clipped, matte)],
      ),
    );
  }

  static final _blur = ui.ImageFilter.blur(
    sigmaX: 24,
    sigmaY: 24,
    tileMode: TileMode.clamp,
  );

  // Clip before blurring so even a portrait clip in a wide window only
  // filters two narrow strips. Keep effects, captions and controls separate.
  Iterable<Widget> _edges(Size viewport, Widget source, Color matte) sync* {
    final rect = Alignment.center.inscribe(viewport, Offset.zero & available);
    final sides = rect.left > rect.top;
    final gap = sides ? rect.left : rect.top;
    final extent = math.min(gap, math.min(128.0, viewport.shortestSide / 2));
    if (extent < 2) return;

    final strip = sides
        ? Size(extent, viewport.height)
        : Size(viewport.width, extent);
    final edges = sides
        ? const [Alignment.centerLeft, Alignment.centerRight]
        : const [Alignment.topCenter, Alignment.bottomCenter];
    for (final edge in edges) {
      final sample = OverflowBox(
        alignment: edge,
        minWidth: viewport.width,
        maxWidth: viewport.width,
        minHeight: viewport.height,
        maxHeight: viewport.height,
        child: source,
      );
      final fade = LinearGradient(
        begin: -edge,
        end: edge,
        stops: const [0, .48, .8, .98],
        colors: [
          matte.withValues(alpha: .2),
          matte.withValues(alpha: .5),
          matte.withValues(alpha: .9),
          matte,
        ],
      );
      yield Positioned.fromRect(
        rect: edge.inscribe(strip, rect.inflate(extent)),
        child: IgnorePointer(
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                imageFilter: _blur,
                child: ClipRect(
                  child: Transform.flip(
                    flipX: sides,
                    flipY: !sides,
                    child: sample,
                  ),
                ),
              ),
              // Cover fractional pixels at the clip boundary as well.
              Positioned.fromRect(
                rect: (Offset.zero & strip).inflate(1),
                child: DecoratedBox(decoration: BoxDecoration(gradient: fade)),
              ),
            ],
          ),
        ),
      );
    }
  }
}
