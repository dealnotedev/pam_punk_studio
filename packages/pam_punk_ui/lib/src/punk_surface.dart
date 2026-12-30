import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Positive depths cast shadows, negative ones cut into the material.
enum PunkDepth {
  flat(0),
  raised(1),
  panel(1.7),
  floating(2),
  inset(-.8),
  pressed(-1.15);

  const PunkDepth(this.height);
  final double height;
}

abstract final class PunkMotion {
  static Duration duration(BuildContext context, {bool pressing = false}) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : Duration(milliseconds: pressing ? 75 : 165);
}

/// The same light source is used for controls, input decorators and sliders.
class PunkLighting {
  const PunkLighting._(this.highlight, this.shadow);

  static const light = PunkLighting._(Color(0xF0FFFFFF), Color(0xB0A3ABCB));
  static const dark = PunkLighting._(Color(0xD0393E59), Color(0xBD0A0D1D));
  // A bright reflection belongs on a matching surface. Keep shadows over
  // video neutral so they do not wash out the material beneath a palette.
  static const _floating = PunkLighting._(Color(0x29121529), Color(0x8F090C1C));

  factory PunkLighting.of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  final Color highlight;
  final Color shadow;

  List<BoxShadow> shadows(double depth) => [
    for (final (sign, color) in [(-1, highlight), (1, shadow)])
      BoxShadow(
        color: color,
        offset: Offset(sign * 4 * depth, sign * 4.5 * depth),
        blurRadius: 9 * depth,
      ),
  ];

  /// Translucent controls need a clipped ring. Opaque raised faces can cover
  /// the interior of the shadow directly, without a second clip.
  void paintShadows(
    Canvas canvas,
    RRect bounds,
    double depth, {
    bool opaqueFace = false,
  }) {
    if (depth == 0 || bounds.isEmpty) return;
    final inset = depth < 0;
    final amount = depth.abs();
    final scale = math.min(1.0, bounds.shortestSide / 34);
    final step = 4 * amount * scale;
    final sigma = math.max(.1, 4.5 * amount * scale);
    final paint = Paint()
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
    final outside = bounds.inflate(4 * sigma + step);
    final clip = inset || !opaqueFace;
    if (clip) canvas.save();
    if (inset) {
      canvas.clipRRect(bounds);
    } else if (clip) {
      canvas.clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(outside.outerRect)
          ..addRRect(bounds),
      );
    }
    void cast(Color shade, double offset) {
      paint.color = shade.withValues(
        alpha: shade.a * math.min(1, amount * 1.5),
      );
      final shifted = bounds.shift(Offset(offset, offset));
      if (inset) {
        canvas.drawDRRect(outside, shifted, paint);
      } else {
        canvas.drawRRect(shifted, paint);
      }
    }

    cast(highlight, -step);
    cast(shadow, step);
    if (clip) canvas.restore();
  }

  void paintFace(Canvas canvas, RRect bounds, Color color, double depth) {
    if (bounds.isEmpty || depth == 0 && color.a == 0) return;
    if (depth > 0) {
      paintShadows(canvas, bounds, depth, opaqueFace: color.a == 1);
    }
    final paint = Paint();
    if (depth > 0 && color.a != 0) {
      final amount = depth.clamp(0.0, 1.0);
      final strength = this == light ? .28 : .05;
      paint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.lerp(
            color,
            Colors.white.withValues(alpha: color.a),
            strength * amount,
          )!,
          Color.lerp(
            color,
            const Color(0xFF1E1F39).withValues(alpha: color.a),
            .025 * amount,
          )!,
        ],
      ).createShader(bounds.outerRect);
    } else {
      paint.color = color;
    }
    canvas.drawRRect(bounds, paint);
    if (depth < 0) paintShadows(canvas, bounds, depth);
  }
}

/// Elevation is animated through zero, so a press never moves the hit target.
class PunkSurface extends StatelessWidget {
  const PunkSurface({
    super.key,
    this.depth = PunkDepth.raised,
    this.radius = 12,
    this.borderRadius,
    this.color,
    this.focused = false,
    this.padding,
    this.clipBehavior = Clip.none,
    this.hovered = false,
    this.pressing = false,
    required this.child,
  });

  final PunkDepth depth;
  final double radius;
  final BorderRadius? borderRadius;
  final Color? color;
  final bool focused;
  final EdgeInsetsGeometry? padding;
  final Clip clipBehavior;
  final bool hovered;
  final bool pressing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final corners = borderRadius ?? BorderRadius.circular(radius);
    final base =
        color ??
        (depth == PunkDepth.flat && !hovered
            ? scheme.surface.withValues(alpha: 0)
            : scheme.surface);
    final face = hovered && !pressing
        ? Color.alphaBlend(scheme.primary.withValues(alpha: .05), base)
        : base;
    final height =
        depth.height +
        (hovered && !pressing && depth != PunkDepth.pressed ? .22 : 0);
    Widget content = child;
    if (padding != null) content = Padding(padding: padding!, child: content);
    if (clipBehavior != Clip.none) {
      content = ClipRRect(
        borderRadius: corners,
        clipBehavior: clipBehavior,
        child: content,
      );
    }
    final lighting = depth == PunkDepth.floating
        ? PunkLighting._floating
        : PunkLighting.of(theme.brightness);
    return TweenAnimationBuilder<_Relief>(
      tween: _ReliefTween(
        end: (color: face, depth: height, brightness: theme.brightness),
      ),
      curve: Curves.easeOutCubic,
      duration: PunkMotion.duration(context, pressing: pressing),
      builder: (context, value, child) => CustomPaint(
        // Match text and background on the first frame of a theme switch.
        painter: _Face(
          lighting,
          corners,
          value.brightness == theme.brightness ? value.color : face,
          value.depth,
        ),
        foregroundPainter: focused ? _Focus(corners, scheme.secondary) : null,
        child: child,
      ),
      child: content,
    );
  }
}

typedef _Relief = ({Color color, double depth, Brightness brightness});

class _ReliefTween extends Tween<_Relief> {
  _ReliefTween({required super.end});

  @override
  _Relief lerp(double t) => (
    depth: begin!.depth + (end!.depth - begin!.depth) * t,
    color: begin!.brightness == end!.brightness
        ? Color.lerp(begin!.color, end!.color, t)!
        : end!.color,
    brightness: end!.brightness,
  );
}

class _Face extends CustomPainter {
  const _Face(this.lighting, this.corners, this.color, this.depth);

  final PunkLighting lighting;
  final BorderRadius corners;
  final Color color;
  final double depth;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = corners.toRRect(Offset.zero & size).scaleRadii();
    lighting.paintFace(canvas, bounds, color, depth);
  }

  @override
  bool shouldRepaint(_Face old) =>
      old.depth != depth ||
      old.color != color ||
      old.corners != corners ||
      old.lighting != lighting;
}

class _Focus extends CustomPainter {
  const _Focus(this.corners, this.color);
  final BorderRadius corners;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      corners.toRRect(Offset.zero & size).scaleRadii().deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Focus old) =>
      old.corners != corners || old.color != color;
}

/// A shallow groove separating groups on a single continuous surface.
class PunkDivider extends StatelessWidget {
  const PunkDivider({super.key, this.height = 16});
  final double height;

  @override
  Widget build(BuildContext context) {
    final light = PunkLighting.of(Theme.of(context).brightness);
    return SizedBox(
      height: height,
      child: Center(
        child: Container(
          height: 6,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                light.shadow.withValues(alpha: 0),
                light.shadow.withValues(alpha: .18),
                light.highlight.withValues(alpha: .28),
                light.highlight.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
