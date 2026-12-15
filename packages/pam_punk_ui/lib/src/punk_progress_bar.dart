import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'themes.dart';

/// A segmented progress bar. A null value indicates ongoing work of unknown duration.
class PunkProgressBar extends StatelessWidget {
  const PunkProgressBar({super.key, this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gradient = LinearGradient(
      colors: [theme.accentColor, theme.colorScheme.secondary],
    );
    return ClipPath(
      clipper: const _Segments(),
      child: ColoredBox(
        color: theme.border,
        child: ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: gradient.createShader,
          child: LinearProgressIndicator(
            value: value,
            minHeight: 9,
            backgroundColor: Colors.transparent,
          ),
        ),
      ),
    );
  }
}

class _Segments extends CustomClipper<Path> {
  const _Segments();

  @override
  Path getClip(Size size) {
    final count = (size.width / 17).round().clamp(12, 34);
    final step = size.width / count;
    final slant = math.min(3.0, step * 0.22);
    final gap = math.min(3.0, step * 0.25);
    final segments = Path();
    for (var i = 0; i < count; i++) {
      final left = step * i;
      final right = left + step - gap;
      segments
        ..moveTo(left + slant, 0)
        ..lineTo(right, 0)
        ..lineTo(right - slant, size.height)
        ..lineTo(left, size.height)
        ..close();
    }
    return segments;
  }

  @override
  bool shouldReclip(_Segments oldClipper) => false;
}
