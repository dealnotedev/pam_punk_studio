import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'encoding_mosaic.dart';
import 'encoding_print.dart';
import 'encoding_puzzle.dart';

enum EncodingStyle { puzzle, screenPrint, mosaic }

/// Keep the puzzle cut or pixel pattern stable for the lifetime of the still.
class EncodingArtwork extends StatefulWidget {
  const EncodingArtwork({
    required super.key,
    required this.frame,
    required this.style,
    required this.progress,
    required this.motion,
  });

  final ui.Image frame;
  final EncodingStyle style;
  final double progress;
  final bool motion;

  @override
  State<EncodingArtwork> createState() => _EncodingArtworkState();
}

typedef _DrawFrame = void Function(
  Canvas canvas,
  Size size,
  ui.Image frame,
  double progress, {
  required bool motion,
});

class _EncodingArtworkState extends State<EncodingArtwork> {
  late final _seed = math.Random().nextInt(1 << 31);
  double get _ratio => widget.frame.width / widget.frame.height;
  late final _print = EncodingPrint(seed: _seed, aspectRatio: _ratio);
  late final _mosaic = EncodingMosaic(seed: _seed, aspectRatio: _ratio);

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: switch (widget.style) {
      EncodingStyle.puzzle => EncodingPuzzle(
        frame: widget.frame,
        seed: _seed,
        progress: widget.progress,
        motion: widget.motion,
      ),
      EncodingStyle.screenPrint => _reveal(_print.paint),
      EncodingStyle.mosaic => _reveal(_mosaic.paint),
    },
  );

  Widget _reveal(_DrawFrame draw) {
    final animate = widget.motion && widget.progress < 1;
    return TweenAnimationBuilder<double>(
      key: ValueKey(widget.motion),
      tween: Tween(
        begin: animate ? 0.0 : widget.progress,
        end: widget.progress,
      ),
      duration: animate ? const Duration(milliseconds: 320) : Duration.zero,
      curve: Curves.easeOut,
      builder: (context, value, _) => CustomPaint(
        painter: _ArtworkPainter(
          draw,
          widget.frame,
          animate ? value : widget.progress,
          widget.motion,
        ),
      ),
    );
  }
}

class _ArtworkPainter extends CustomPainter {
  const _ArtworkPainter(this.draw, this.frame, this.progress, this.motion);

  final _DrawFrame draw;
  final ui.Image frame;
  final double progress;
  final bool motion;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    draw(canvas, size, frame, progress, motion: motion);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArtworkPainter oldDelegate) =>
      draw != oldDelegate.draw ||
      frame != oldDelegate.frame ||
      progress != oldDelegate.progress ||
      motion != oldDelegate.motion;
}
