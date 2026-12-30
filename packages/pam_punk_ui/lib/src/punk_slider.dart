import 'package:material_ui/material_ui.dart';

import 'punk_surface.dart';

/// Let the stock track position both segments (including RTL and secondary
/// values). A single continuous groove sits across the two segments.
class PunkSliderTrack extends RoundedRectSliderTrackShape {
  const PunkSliderTrack(this.lighting);
  final PunkLighting lighting;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 0,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: 0,
    );
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    lighting.paintShadows(
      context.canvas,
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      -1.5,
    );
  }
}

class PunkSliderThumb extends RoundSliderThumbShape {
  const PunkSliderThumb(this.lighting)
    : super(enabledThumbRadius: 7, disabledThumbRadius: 6);
  final PunkLighting lighting;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final activation = activationAnimation.value;
    final radius = disabledThumbRadius! + enableAnimation.value + activation;
    final bounds = RRect.fromRectAndRadius(
      Rect.fromCircle(center: center, radius: radius),
      Radius.circular(radius),
    );
    final color = Color.lerp(
      sliderTheme.disabledThumbColor,
      sliderTheme.thumbColor,
      enableAnimation.value,
    )!;
    lighting.paintFace(context.canvas, bounds, color, 1.1 - activation * .5);
    context.canvas.drawCircle(
      center,
      2.4 + activation,
      Paint()
        ..color = Color.lerp(
          sliderTheme.disabledActiveTrackColor,
          sliderTheme.activeTrackColor,
          enableAnimation.value,
        )!,
    );
  }
}
