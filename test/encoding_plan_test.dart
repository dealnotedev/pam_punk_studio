import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  test('a short high-resolution selection uses quality mode first', () {
    const duration = Duration(seconds: 4);
    final plan = ExportPlan.forClip(
      duration: duration,
      frameSize: (width: 3840, height: 2160),
      frameRate: 120,
      sourceBitRate: 70000000,
      hasAudio: true,
    )!;

    expect((plan.width, plan.height), (1920, 1080));
    expect(plan.frameRate, 60);
    expect(plan.crf, 20);
    expect(_estimatedBytes(plan, duration), 19600000);
  });

  test('a longer high-motion selection trades resolution for detail', () {
    const duration = Duration(minutes: 1);
    final plan = ExportPlan.forClip(
      duration: duration,
      frameSize: (width: 1920, height: 1080),
      frameRate: 60,
      sourceBitRate: 16000000,
      hasAudio: true,
    )!;

    expect((plan.width, plan.height), (1280, 720));
    expect(plan.frameRate, 60);
    expect(plan.crf, isNull);
    expect(plan.audioBitRate, 128000);
    expect(_estimatedBytes(plan, duration), 19599997.5);
  });

  test('small sources keep their native rate and are not enlarged', () {
    final plan = ExportPlan.forClip(
      duration: const Duration(seconds: 10),
      frameSize: (width: 641, height: 359),
      frameRate: 24000 / 1001,
      sourceBitRate: 1400000,
      hasAudio: false,
    )!;

    expect((plan.width, plan.height), (640, 358));
    expect(plan.frameRate, 24000 / 1001);
    expect(plan.audioBitRate, 0);
    expect(plan.crf, 20);
  });

  test('tiny sources meet the minimum HEVC frame dimensions', () {
    final plan = ExportPlan.forClip(
      duration: const Duration(seconds: 1),
      frameSize: (width: 8, height: 8),
      hasAudio: false,
    )!;

    expect((plan.width, plan.height), (16, 16));
  });

  test('portrait and ultrawide sources keep their orientation and aspect', () {
    final portrait = ExportPlan.forClip(
      duration: const Duration(seconds: 5),
      frameSize: (width: 1440, height: 2560),
      frameRate: 30,
      hasAudio: false,
    )!;
    final wide = ExportPlan.forClip(
      duration: const Duration(seconds: 5),
      frameSize: (width: 2560, height: 1080),
      frameRate: 30,
      hasAudio: false,
    )!;

    expect((portrait.width, portrait.height), (1080, 1920));
    expect((wide.width, wide.height), (1920, 810));
  });

  test('source bitrate guides the choice of quality or two-pass mode', () {
    ExportPlan planAt(int sourceBitRate) => ExportPlan.forClip(
      duration: const Duration(seconds: 20),
      frameSize: (width: 1920, height: 1080),
      frameRate: 60,
      sourceBitRate: sourceBitRate,
      hasAudio: false,
    )!;

    expect(planAt(4000000).crf, 20);
    expect(planAt(18000000).crf, isNull);
  });

  test('zero and unaffordable selections cannot be planned', () {
    for (final duration in [Duration.zero, const Duration(hours: 2)]) {
      expect(ExportPlan.forClip(duration: duration, hasAudio: true), isNull);
    }
  });

  test('a bitrate retry preserves dimensions, frame rate, and audio', () {
    const original = ExportPlan(
      width: 1920,
      height: 1080,
      frameRate: 30,
      videoBitRate: 6500000,
      audioBitRate: 128000,
      crf: 20,
    );

    final retry = original.withVideoBitRate(3000000);

    expect((retry.width, retry.height), (original.width, original.height));
    expect(retry.frameRate, original.frameRate);
    expect(retry.audioBitRate, original.audioBitRate);
    expect(retry.videoBitRate, 3000000);
    expect(retry.crf, isNull);
  });
}

double _estimatedBytes(ExportPlan plan, Duration duration) =>
    (plan.videoBitRate + plan.audioBitRate + ExportPlan.containerBitRate) *
    duration.inMicroseconds /
    8000000;
