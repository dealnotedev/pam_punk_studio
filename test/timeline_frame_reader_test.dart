import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/editor/time/preview_image.dart';
import 'package:pam_punk_studio/src/editor/timeline_frame_reader.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('missing dimensions explain the fallback to individual reads', () async {
    const video = VideoInfo(
      path: 'missing-size.mp4',
      duration: Duration(seconds: 4),
      hasAudio: false,
    );
    final cancellation = ThumbnailCancellation();
    final failures = <Object>[];
    late List<Uint8List?> frames;
    await TimelineThumbnails(video.duration).load(
      count: 2,
      cancellation: cancellation,
      readBatch: (positions) =>
          readTimelineFrames(video, positions, cancellation, ffmpeg: 'unused'),
      onBatchError: (issue, _) => failures.add(issue),
      readFrame: (at) async => Uint8List.fromList([at.inSeconds]),
      onFrames: (snapshot) => frames = snapshot,
    );
    expect(frames.map((frame) => frame!.single), [1, 3]);
    expect(failures.single.toString(), contains('dimensions'));
  });

  if (const bool.fromEnvironment('PAM_BENCH_THUMBNAILS')) {
    test('measure image conversion for a 64-tile strip', _measureConversion);
  }
}

// Measure only the image conversions between the scaled BGRA buffer from
// the decoder and a decoded tile. Seek, FFmpeg scaling and paint are separate.
Future<void> _measureConversion() async {
  const generator = String.fromEnvironment(
    'SOUND_TEST_GENERATOR',
    defaultValue: 'ffmpeg',
  );
  final fixture = await Process.run(generator, [
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=s=1920x1080:r=60',
    '-frames:v',
    '64',
    '-vf',
    'scale=160:90:flags=bilinear',
    '-pix_fmt',
    'bgra',
    '-f',
    'rawvideo',
    'pipe:1',
  ], stdoutEncoding: null);
  expect(fixture.exitCode, 0, reason: fixture.stderr.toString());
  final pixels = fixture.stdout as Uint8List;
  final format = PreviewFormat(
    const VideoInfo(
      path: 'testsrc2',
      duration: Duration(seconds: 2),
      frameSize: (width: 1920, height: 1080),
      hasAudio: false,
    ),
    longEdge: 160,
  );
  expect(pixels, hasLength(64 * format.bytes));

  stdout.writeln('run,upload_us,encode_us,decode_us,png_p95_us,png_bytes');
  for (var run = 0; run <= 3; run++) {
    var upload = 0, encode = 0, decode = 0, totalBytes = 0;
    final times = <int>[];
    for (var offset = 0; offset < pixels.length; offset += format.bytes) {
      final tile = Uint8List.sublistView(pixels, offset, offset + format.bytes);
      final data = TransferableTypedData.fromList([tile]);
      final timer = Stopwatch()..start();
      final image = await previewImage(format, data);
      upload += timer.elapsedMicroseconds;
      final original = run == 0 ? await image.toByteData() : null;
      timer.reset();
      final png = (await encodePreviewPng(image))!;
      final encoded = timer.elapsedMicroseconds;
      final codec = await ui.instantiateImageCodec(png);
      try {
        final decoded = (await codec.getNextFrame()).image;
        try {
          final roundTrip = timer.elapsedMicroseconds;
          times.add(roundTrip);
          encode += encoded;
          decode += roundTrip - encoded;
          totalBytes += png.length;
          if (run == 0) {
            final restored = await decoded.toByteData();
            expect(
              listEquals(
                Uint8List.sublistView(original!),
                Uint8List.sublistView(restored!),
              ),
              isTrue,
            );
          }
        } finally {
          decoded.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
    if (run == 0) continue;
    times.sort();
    final p95 = times[(times.length * .95).ceil() - 1];
    stdout.writeln('$run,$upload,$encode,$decode,$p95,$totalBytes');
  }
}
