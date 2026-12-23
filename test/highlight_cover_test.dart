import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  const bin = 'build/windows/x64/ffmpeg-runtime/runtime/bin';
  test(
    'recordings reuse cached thumbnails and exports also load video details',
    () async {
      final cache = await Directory.systemTemp.createTemp('pam-punk-cover-');
      addTearDown(() => cache.delete(recursive: true));
      final engine = VideoEngine.withTools(
        ffmpeg: '$bin/ffmpeg.exe',
        ffprobe: '$bin/ffprobe.exe',
      );
      const path = 'docs/images/time-demo.mp4';
      Future<HighlightCover?> load(bool metadata) => engine.highlightCover(
        path,
        includeMetadata: metadata,
        cacheDirectory: cache,
      );

      final generated = await load(true);
      final image = generated!.image!;
      expect(await image.length(), greaterThan(4));
      expect(generated.video!.duration, greaterThan(Duration.zero));
      final recording = await load(false);
      expect(recording!.image!.path, image.path);
      expect(recording.video, isNull);
      final saved = await load(true);
      expect(saved!.image!.path, image.path);
      expect(saved.video!.duration, generated.video!.duration);
      expect(saved.video!.frameSize, generated.video!.frameSize);
    },
    skip: !File('$bin/ffmpeg.exe').existsSync(),
  );
}
