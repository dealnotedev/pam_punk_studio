import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import '../stickers/sticker_source.dart';
import 'caption.dart';
import 'caption_text.dart';

/// Retained commands independent of playhead, layer pose and opacity.
/// Preview and the exported RGBA layer use the same drawing and transform.
class CaptionArt {
  CaptionArt(Caption caption, this.canvasSize, {this.source})
    : artwork = caption.artwork {
    if (caption.isSticker) {
      final sticker = source;
      if (sticker == null || sticker.id != caption.stickerId) {
        throw StateError('Sticker source unavailable for layer ${caption.id}.');
      }
      final width =
          caption.width *
          math.min(canvasSize.width, canvasSize.height * sticker.aspectRatio);
      size = Size(width, width / sticker.aspectRatio);
      _extent = size;
      return;
    }
    final layout = _Label(caption, canvasSize);
    final recorder = ui.PictureRecorder();
    final scale = layout.scale;
    size = layout.box * scale;
    _extent = size + Offset(2 * layout.bleed * scale, 2 * layout.bleed * scale);
    layout.paint(Canvas(recorder)..scale(scale));
    _picture = recorder.endRecording();
    layout.dispose();
  }

  final Record artwork;
  final Size canvasSize;
  final StickerSource? source;
  late final Size size;
  late final Size _extent;
  ui.Picture? _picture;
  int? _stickerFrame;

  int frameAt(Caption caption, Duration position) =>
      source?.frameAt(caption.stickerTimeAt(position)) ?? 0;

  static Rect bounds(
    Caption caption,
    Size canvasSize, {
    StickerSource? source,
    bool includeMotion = false,
  }) {
    final art = CaptionArt(caption, canvasSize, source: source);
    final bounds = includeMotion
        ? art._motionBounds(caption)
        : art.staticBounds(caption);
    art.dispose();
    return bounds;
  }

  Rect _motionBounds(Caption caption) {
    var box = staticBounds(caption);
    if (caption.uses(CaptionMotion.spin)) {
      final diameter = _extent.bottomRight(Offset.zero).distance;
      box = Rect.fromCenter(
        center: box.center,
        width: diameter,
        height: diameter,
      );
    }
    final dx = caption.uses(CaptionMotion.shake)
        ? canvasSize.width * Caption.shakeOffset
        : 0.0;
    final up = caption.uses(CaptionMotion.bounce)
        ? canvasSize.height * Caption.bounceOffset
        : 0.0;
    final down = caption.uses(CaptionMotion.slide)
        ? canvasSize.height * Caption.slideOffset
        : 0.0;
    return Rect.fromLTRB(
      box.left - dx,
      box.top - up,
      box.right + dx,
      box.bottom + down,
    );
  }

  Rect staticBounds(Caption caption) {
    final c = math.cos(caption.angle).abs();
    final s = math.sin(caption.angle).abs();
    return Rect.fromCenter(
      center: Offset(
        canvasSize.width * caption.x,
        canvasSize.height * caption.y,
      ),
      width: _extent.width * c + _extent.height * s,
      height: _extent.height * c + _extent.width * s,
    );
  }

  static void paint(
    Canvas canvas,
    Caption caption,
    Size canvasSize,
    Duration position, {
    StickerSource? source,
  }) {
    if (!caption.visibleAt(position) || !caption.hasContent) return;
    final art = CaptionArt(caption, canvasSize, source: source);
    try {
      art.draw(canvas, caption, position);
    } finally {
      art.dispose();
    }
  }

  void draw(Canvas canvas, Caption caption, Duration position) {
    if (!caption.visibleAt(position) || !caption.hasContent) return;
    final motion = caption.motionAt(position);
    if (source case final sticker?) {
      final elapsed = caption.stickerTimeAt(position);
      final index = sticker.frameAt(elapsed);
      if (index != _stickerFrame) {
        final recorder = ui.PictureRecorder();
        final layer = Canvas(recorder)
          ..translate(-size.width / 2, -size.height / 2);
        sticker.paint(layer, size, elapsed);
        _picture?.dispose();
        _picture = recorder.endRecording();
        _stickerFrame = index;
      }
    }
    canvas.save();
    canvas.translate(
      canvasSize.width * (caption.x + motion.dx),
      canvasSize.height * (caption.y + motion.dy),
    );
    canvas.scale(motion.scale);
    canvas.rotate(caption.angle + motion.angle);
    if (caption.flipX || caption.flipY) {
      canvas.scale(caption.flipX ? -1 : 1, caption.flipY ? -1 : 1);
    }
    _drawCentered(canvas, caption.opacity * motion.opacity);
    canvas.restore();
  }

  void _drawCentered(Canvas canvas, double opacity) {
    if (opacity <= 0) return;
    if (opacity < 1) {
      // Fade the finished layer as a group, including overlapping shadow,
      // glyph outline and background.
      canvas.saveLayer(
        Offset(-_extent.width / 2, -_extent.height / 2) & _extent,
        Paint()..color = Color.fromRGBO(255, 255, 255, opacity),
      );
    }
    canvas.drawPicture(_picture!);
    if (opacity < 1) canvas.restore();
  }

  void dispose() => _picture?.dispose();
}

class _Label {
  _Label(this.caption, Size canvasSize) {
    // Typeset in reference units so changing encoder resolution alone cannot
    // cause a word to jump between lines.
    final width = 1080 * caption.width;
    final maxHeight = 1080 * canvasSize.height / canvasSize.width * .94;
    var em = caption.fontSize;
    for (var i = 0; ; i++) {
      inset = math.min(width * .2, em * .29 + caption.strokeWidth / 2);
      final available = width - 2 * inset;
      final style = TextStyle(
        fontFamily: caption.font.family,
        fontFamilyFallback: const [Themes.fontFamily, 'Arial'],
        fontSize: em,
        fontWeight: caption.bold ? FontWeight.w700 : FontWeight.w400,
        fontStyle: caption.italic ? FontStyle.italic : FontStyle.normal,
        height: 1.12,
        shadows: _shadows(em),
      );
      fill = _shape(style.copyWith(color: caption.color), available);
      final height = fill.height + em * .34 + caption.strokeWidth;
      final longest = fill.computeLineMetrics().fold(
        0.0,
        (w, line) => math.max(w, line.width),
      );
      // Preserve every explicit line, including narrow columns and emoji.
      final fit = math.min(
        1.0,
        math.min(maxHeight / height, available / math.max(1, longest)),
      );
      if (fit >= .999 || i == 5) {
        box = Size(width, height);
        scale = canvasSize.width / 1080 * fit;
        bleed = 3 + em * (caption.shadow ? .4 : .18) + caption.strokeWidth / 2;
        if (caption.strokeWidth > 0) {
          final stroke = Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = caption.strokeWidth
            ..color = caption.strokeColor;
          outline = _shape(style.copyWith(foreground: stroke), available);
        }
        break;
      }
      em *= math.sqrt(fit);
      fill.dispose();
    }
  }

  final Caption caption;
  late final Size box;
  late final double scale;
  late final double bleed;
  late double inset;
  late TextPainter fill;
  TextPainter? outline;

  TextPainter _shape(TextStyle style, double width) {
    return TextPainter(
      text: captionText(caption.text, style),
      textDirection: TextDirection.ltr,
      textAlign: caption.alignment,
    )..layout(minWidth: width, maxWidth: width);
  }

  List<Shadow>? _shadows(double em) {
    if (!caption.shadow) return null;
    if (caption.preset == CaptionPreset.neon) {
      return [
        Shadow(color: caption.color, blurRadius: em * .12),
        Shadow(color: caption.color, blurRadius: em * .22),
      ];
    }
    return [
      Shadow(
        color: const Color(0xb3000000),
        offset: Offset(0, em * .055),
        blurRadius: em * .07,
      ),
    ];
  }

  void paint(Canvas canvas) {
    if (caption.text.trim().isEmpty) return;
    final rect = Offset(-box.width / 2, -box.height / 2) & box;
    final bg = caption.background;
    if (bg.a > 0) {
      final edge = math.min(rect.shortestSide / 4, inset);
      if (caption.preset == CaptionPreset.studio ||
          caption.preset == CaptionPreset.comic) {
        final shape = Path()
          ..moveTo(rect.left, rect.top)
          ..lineTo(rect.right - edge, rect.top)
          ..lineTo(rect.right, rect.top + edge)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left + edge, rect.bottom)
          ..lineTo(rect.left, rect.bottom - edge)
          ..close();
        final tint = caption.preset == CaptionPreset.studio
            ? Themes.dark.colorScheme.secondary
            : Themes.dark.surfacePrimary;
        canvas.drawPath(shape, Paint()..color = bg);
        canvas.drawPath(
          shape,
          Paint()
            ..color = tint.withValues(alpha: bg.a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = edge * .15,
        );
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(edge * .56)),
          Paint()..color = bg,
        );
      }
    }
    final origin = Offset(rect.left + inset, -fill.height / 2);
    outline?.paint(canvas, origin);
    fill.paint(canvas, origin);
  }

  void dispose() {
    outline?.dispose();
    fill.dispose();
  }
}

/// A static, centered swatch using the same typography as the video.
class CaptionPreview extends StatelessWidget {
  const CaptionPreview({
    super.key,
    required this.caption,
    this.canvasWidth = 1080,
  });
  final Caption caption;
  final double canvasWidth;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Swatch(caption, canvasWidth),
    size: const Size(64, 40),
  );
}

class _Swatch extends CustomPainter {
  const _Swatch(this.caption, this.width);
  final Caption caption;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final art = CaptionArt(caption, Size.square(width));
    final scale = math.min(
      size.width / art._extent.width,
      size.height / art._extent.height,
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    art._drawCentered(canvas, caption.opacity);
    canvas.restore();
    art.dispose();
  }

  @override
  bool shouldRepaint(_Swatch oldDelegate) =>
      caption != oldDelegate.caption || width != oldDelegate.width;
}
