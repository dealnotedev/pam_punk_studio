import 'dart:typed_data';
import 'dart:ui';

import '../../export/encoding_plan.dart';
import '../../media/frame_grid.dart';
import '../../media/video_overlay.dart';
import '../effects/effect_frame.dart';
import '../effects/effect_preview.dart';
import '../stickers/sticker_source.dart';
import 'caption.dart';
import 'caption_art.dart';

/// Resolve source time against the trimmed output grid. Sampling the original
/// timestamps preserves the phase of an animation already running at the cut.
List<VideoOverlay> captionOverlays({
  required List<Caption> layers,
  required Duration start,
  required Duration end,
  required ExportPlan plan,
  Map<String, StickerSource> stickers = const {},
}) {
  final size = Size(plan.width.toDouble(), plan.height.toDouble());
  final grid = FrameGrid(start, end, plan.frameRate);
  final time = grid.time;
  final boundary = grid.boundary;

  final result = <VideoOverlay>[];
  for (final layer in layers) {
    final first = boundary(layer.start);
    final last = boundary(layer.end);
    if (first >= last || layer.opacity == 0 || !layer.hasContent) {
      continue;
    }
    final sticker = stickers[layer.stickerId];
    final motion = Duration(microseconds: layer.motionMicroseconds);
    final region = CaptionArt.bounds(
      layer,
      size,
      source: sticker,
      includeMotion: true,
    ).inflate(2).intersect(Offset.zero & size);
    if (region.isEmpty) continue;

    // Keep the origin and extents on the 4:2:0 chroma grid.
    final left = region.left.floor() & ~1;
    final top = region.top.floor() & ~1;
    final width = ((region.right.ceil() + 1) & ~1) - left;
    final height = ((region.bottom.ceil() + 1) & ~1) - top;
    result.add(
      VideoOverlay(
        left: left,
        top: top,
        first: first,
        end: last,
        loopFrame: sticker != null && sticker.period > Duration.zero
            ? (frame) => sticker.frameAt(time(frame) - layer.start)
            : null,
        stillStart: layer.entrance == CaptionMotion.none
            ? first
            : boundary(layer.start + motion),
        stillEnd: layer.exit == CaptionMotion.none
            ? last
            : boundary(layer.end - motion),
        render: (frames) async* {
          final art = CaptionArt(layer, size, source: sticker);
          try {
            for (final index in frames) {
              final recorder = PictureRecorder();
              final canvas = Canvas(recorder)
                ..translate(-left.toDouble(), -top.toDouble());
              art.draw(canvas, layer, time(index));
              yield await _png(recorder.endRecording(), width, height);
            }
          } finally {
            art.dispose();
          }
        },
      ),
    );
  }
  return result;
}

/// Copy a paused frame at source resolution, with the same crop and artwork
/// visible in the player, without any selection handles.
Future<Uint8List> captionedFrame({
  required Uint8List frame,
  required List<Caption> layers,
  required Duration position,
  required Size canvasSize,
  required TikTokCrop? crop,
  Map<String, StickerSource> stickers = const {},
}) async {
  if (layers.isEmpty && crop == null) return frame;
  final codec = await instantiateImageCodec(frame);
  try {
    final image = (await codec.getNextFrame()).image;
    FragmentShader? shader;
    Image? cropped;
    try {
      final source = (width: image.width, height: image.height);
      final target = crop?.sourceSize(source) ?? source;
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      final effects = EffectFrame.sample(
        layers,
        position,
        canvasSize.aspectRatio,
      );
      final offset = Offset(
        -((source.width - target.width) ~/ 2).toDouble(),
        -((source.height - target.height) ~/ 2).toDouble(),
      );
      if (effects == null) {
        canvas.drawImage(image, offset, Paint());
      } else {
        // Picture rasterization can elide a saveLayer image filter. Bind
        // the exact visible rectangle directly as the shader's input.
        if (source != target) {
          final cut = PictureRecorder();
          Canvas(cut).drawImage(image, offset, Paint());
          final picture = cut.endRecording();
          try {
            cropped = await picture.toImage(target.width, target.height);
          } finally {
            picture.dispose();
          }
        }
        final bounds = Rect.fromLTWH(
          0,
          0,
          target.width.toDouble(),
          target.height.toDouble(),
        );
        shader = (await EffectShader.program).fragmentShader()
          ..setFloat(0, bounds.width)
          ..setFloat(1, bounds.height)
          ..setImageSampler(0, cropped ?? image);
        EffectShader.setParameters(shader, effects);
        canvas.drawRect(bounds, Paint()..shader = shader);
      }
      canvas.scale(
        target.width / canvasSize.width,
        target.height / canvasSize.height,
      );
      for (final layer in layers) {
        if (!layer.isForeground) continue;
        CaptionArt.paint(
          canvas,
          layer,
          canvasSize,
          position,
          source: stickers[layer.stickerId],
        );
      }
      return await _png(recorder.endRecording(), target.width, target.height);
    } finally {
      shader?.dispose();
      cropped?.dispose();
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Future<Uint8List> _png(Picture picture, int width, int height) async {
  try {
    final image = await picture.toImage(width, height);
    try {
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      if (bytes == null) throw StateError('Could not render the layer.');
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
