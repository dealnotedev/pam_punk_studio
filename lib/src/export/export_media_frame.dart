import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

/// Reserves the same backdrop while loading, encoding and playing the export.
class ExportMediaFrame extends StatelessWidget {
  const ExportMediaFrame({super.key, required this.child});

  final Widget child;

  static double heightFor(BuildContext context, double width) =>
      math.min(width * 9 / 16, MediaQuery.sizeOf(context).height * .44);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SizedBox(
      width: box.maxWidth,
      height: heightFor(context, box.maxWidth),
      child: ClipPath(
        clipper: const ShapeBorderClipper(
          shape: BeveledRectangleBorder(
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(8),
              bottomRight: Radius.circular(12),
            ),
          ),
        ),
        child: ColoredBox(
          color: Theme.of(context).surfacePrimary,
          child: child,
        ),
      ),
    ),
  );
}

/// Fit the still and the player to the output ratio, even when the decoded
/// thumbnail dimensions have been rounded to whole pixels.
class ExportMediaContent extends StatelessWidget {
  const ExportMediaContent({
    super.key,
    required this.aspectRatio,
    required this.child,
  });

  final double aspectRatio;
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: AspectRatio(aspectRatio: aspectRatio, child: child),
  );
}
