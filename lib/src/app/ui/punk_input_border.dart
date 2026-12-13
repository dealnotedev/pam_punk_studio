import 'dart:ui' show ClipOp;

import 'package:material_ui/material_ui.dart';

/// The same two cut corners used by the primary action and tag chips.
class PunkInputBorder extends ShapedInputBorder {
  const PunkInputBorder({required super.borderSide})
    : super(
        shape: const BeveledRectangleBorder(
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(8),
            bottomLeft: Radius.circular(8),
          ),
        ),
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is PunkInputBorder
      ? PunkInputBorder(
          borderSide: BorderSide.lerp(a.borderSide, borderSide, t),
        )
      : super.lerpFrom(a, t);

  // Clip the outline under a floating label. Closing a path around the gap
  // would draw a second horizontal line through the timecode label.
  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    if (rect.isEmpty || borderSide.style == BorderStyle.none) return;
    canvas.save();
    if (gapStart != null && gapExtent > 0 && gapPercentage > 0) {
      final width = (gapExtent + 2 * gapPadding) * gapPercentage;
      final left = textDirection == TextDirection.rtl
          ? gapStart + gapPadding - width
          : gapStart - gapPadding;
      canvas.clipRect(
        Rect.fromLTWH(
          rect.left + left,
          rect.top - 1,
          width,
          borderSide.width + 2,
        ),
        clipOp: ClipOp.difference,
      );
    }
    canvas.drawPath(
      getOuterPath(
        rect.deflate(borderSide.width / 2),
        textDirection: textDirection,
      ),
      borderSide.toPaint(),
    );
    canvas.restore();
  }
}
