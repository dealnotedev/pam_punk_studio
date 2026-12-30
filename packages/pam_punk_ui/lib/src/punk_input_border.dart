import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import 'punk_surface.dart';

/// InputDecorator paints the well behind the field contents. A stroke is
/// reserved for focus and validation. Labels sit inside the well so the top
/// shadow never runs through their text.
class PunkInputBorder extends ShapedInputBorder {
  const PunkInputBorder({
    super.borderSide = BorderSide.none,
    this.lighting = PunkLighting.light,
    this.depth = -.8,
    super.gapPadding,
    super.shape = outline,
  });

  static const outline = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );

  @override
  bool get isOutline => false;

  final PunkLighting lighting;
  final double depth;

  @override
  PunkInputBorder copyWith({
    BorderSide? borderSide,
    ShapeBorder? shape,
    double? gapPadding,
  }) => PunkInputBorder(
    borderSide: borderSide ?? this.borderSide,
    lighting: lighting,
    depth: depth,
    shape: shape ?? this.shape,
    gapPadding: gapPadding ?? this.gapPadding,
  );

  @override
  PunkInputBorder scale(double t) => copyWith(
    borderSide: borderSide.scale(t),
    shape: shape.scale(t),
    gapPadding: gapPadding * t,
  );

  static PunkInputBorder _lerp(
    PunkInputBorder a,
    PunkInputBorder b,
    double t,
  ) => PunkInputBorder(
    borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
    lighting: t < .5 ? a.lighting : b.lighting,
    depth: lerpDouble(a.depth, b.depth, t)!,
    shape: ShapeBorder.lerp(a.shape, b.shape, t)!,
    gapPadding: lerpDouble(a.gapPadding, b.gapPadding, t)!,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is PunkInputBorder ? _lerp(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is PunkInputBorder ? _lerp(this, b, t) : super.lerpTo(b, t);

  @override
  bool operator ==(Object other) =>
      other is PunkInputBorder &&
      super == other &&
      lighting == other.lighting &&
      depth == other.depth;

  @override
  int get hashCode => Object.hash(super.hashCode, lighting, depth);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    if (rect.isEmpty) return;
    final corners = shape is RoundedRectangleBorder
        ? (shape as RoundedRectangleBorder).borderRadius
        : outline.borderRadius;
    final bounds = corners.resolve(textDirection).toRRect(rect).scaleRadii();
    lighting.paintShadows(canvas, bounds, depth);
    if (borderSide.style == BorderStyle.none) return;
    canvas.drawRRect(
      bounds.deflate(borderSide.width / 2),
      borderSide.toPaint(),
    );
  }
}
