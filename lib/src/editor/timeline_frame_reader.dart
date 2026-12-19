import 'dart:typed_data';

import '../media/timeline_thumbnails.dart';
import '../media/video_engine.dart';
import 'time/frame_decoder.dart';
import 'time/playback_clock.dart';
import 'time/preview_image.dart';
import 'time/preview_texture.dart';
import 'time/time_map.dart';

/// Use one independent FFmpeg decoder for the strip so seeking never moves
/// the player. Its worker scales the requested frames before copying pixels.
Stream<Uint8List> readTimelineFrames(
  VideoInfo video,
  List<Duration> positions,
  ThumbnailCancellation cancellation, {
  required String ffmpeg,
}) async* {
  if (positions.isEmpty || cancellation.isCancelled) return;
  if (video.frameSize == null) {
    throw StateError(
      'Cannot decode timeline thumbnails without video dimensions',
    );
  }
  final format = PreviewFormat(video, longEdge: 160, cacheBytes: 1 << 20);
  final clock = PlaybackClock(
    TimeMap(
      layers: const [],
      start: Duration.zero,
      end: video.duration,
      sourceFrame: video.sourceFrame,
    ),
    format.fps,
  );
  final decoder = FrameDecoder(
    video: video,
    ffmpeg: ffmpeg,
    initialFormat: format,
    adapter: video.videoCodec == 'av1' ? PreviewTexture.adapter() : null,
  );
  try {
    for (final position in positions) {
      if (cancellation.isCancelled) return;
      final data = await decoder.frame(clock.indexAt(position), reverse: false);
      if (cancellation.isCancelled) return;
      final bytes = await encodePreviewPng(await previewImage(format, data));
      if (cancellation.isCancelled) return;
      if (bytes == null) {
        throw StateError('Failed to encode the timeline PNG at $position');
      }
      yield bytes;
    }
  } finally {
    await decoder.close();
  }
}
