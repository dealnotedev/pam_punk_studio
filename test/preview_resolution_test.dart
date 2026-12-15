import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/app/preview_quality.dart';
import 'package:pam_punk_studio/src/editor/preview_resolution.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const wide = (width: 3840, height: 2160);
const recording = VideoInfo(
  path: 'fixture.mp4',
  duration: Duration(seconds: 9),
  hasAudio: true,
  frameSize: wide,
  averageFrameRate: 60,
);

void main() {
  test(
    'fixed presets respect rotation, source size and preview frame rate',
    () {
      for (final quality in PreviewQuality.values.skip(1)) {
        final edge = quality.longEdge;
        final side = edge ?? 3840;
        final short = side * 9 ~/ 16;
        final format = PreviewFormat(recording, longEdge: edge);
        expect((format.width, format.height, format.fps), (side, short, 60.0));
        expect(previewSize((width: 2160, height: 3840), edge), (
          width: short,
          height: side,
        ));
        const odd = (width: 513, height: 307);
        expect(previewSize(odd, edge), odd);
      }
      expect(previewSize((width: 7680, height: 4320), null), (
        width: 7680,
        height: 4320,
      ));
      expect(previewSize((width: 1920, height: 1080), 2560), (
        width: 1920,
        height: 1080,
      ));
      expect(previewSize((width: 3440, height: 1440), 1920), (
        width: 1920,
        height: 804,
      ));
      final large = previewSize((width: 12288, height: 9216), null);
      expect(large.width * large.height, lessThanOrEqualTo(64 << 20));
    },
  );

  test(
    'Auto fits physical pixels, scales down under pressure and recovers',
    () {
      final policy = PreviewResolution();
      void size(double pixels, {int? free = 12 << 30, bool cpu = false}) =>
          policy.configure(
            quality: PreviewQuality.auto,
            physicalEdge: pixels,
            sourceEdge: 3840,
            available: free,
            software: cpu,
          );
      size(760);
      expect(policy.longEdge, 960);
      size(1440);
      expect(policy.longEdge, 1920);
      expect(policy.sample(true), isFalse);
      policy.sample(false);
      expect(policy.sample(true), isFalse);
      expect(policy.sample(true), isTrue);
      expect(policy.longEdge, 1280);
      size(1440);
      expect(policy.longEdge, 1280);
      for (var i = 0; i < 5; i++) {
        expect(policy.sample(false), isFalse);
      }
      expect(policy.sample(false), isTrue);
      expect(policy.longEdge, 1920);
      size(4100);
      expect(policy.longEdge, 3840);
      size(4100, free: 700 << 20);
      expect(policy.longEdge, 1280);
      size(4100, free: null);
      expect(policy.longEdge, 1920);
      size(4100, cpu: true);
      expect(policy.longEdge, 1280);
    },
  );

  test('manual quality ignores load and viewport changes', () {
    final policy = PreviewResolution();
    for (final quality in PreviewQuality.values.skip(1)) {
      policy.configure(
        quality: quality,
        physicalEdge: 200,
        sourceEdge: 3840,
        available: 128 << 20,
        software: true,
      );
      for (var i = 0; i < 15; i++) {
        expect(policy.sample(i < 7), isFalse);
      }
      expect(policy.longEdge, quality.longEdge);
    }
  });

  test('cache capacity responds to local memory while CPU stays bounded', () {
    PreviewFormat format(int? free) => PreviewFormat(
      recording,
      longEdge: null,
      cacheBytes: previewCacheBytes(free),
    );
    expect(format(null).capacity, 6);
    expect(format(12 << 30).capacity, 32);
    expect(format(12 << 30).softwareCapacity, 6);
    expect(format(0).capacity, 2);
    expect(
      PreviewFormat(
        recording,
        cacheBytes: previewCacheBytes(12 << 30),
      ).capacity,
      180,
    );
    expect(format(3 << 30).capacity, 8);
    expect(format(6 << 30).capacity, 16);
  });
}
