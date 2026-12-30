import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_drawer.dart';
import 'package:pam_punk_studio/src/export/export_plan_summary.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _source = VideoInfo(
  path: 'capture.mp4',
  duration: Duration(minutes: 10),
  hasAudio: true,
  frameSize: (width: 3840, height: 2160),
  averageFrameRate: 120000 / 1001,
);

void main() {
  for (final (crop, size, gpuTarget) in [
    (null, (1920, 1080), 20000000),
    (VideoCrop.square, (1080, 1080), 11000000),
    (VideoCrop.vertical.positioned(.9, 0), (1080, 1920), 20000000),
    (VideoCrop.wide, (1920, 1080), 20000000),
  ]) {
    final name = crop?.aspectRatioLabel ?? 'original';
    test('TikTok $name keeps framing across speed changes and retries', () {
      const duration = Duration(seconds: 12);
      final quality = ExportProfile.tiktok.planFor(
        _source,
        duration,
        HevcEncoder.x265,
        crop: crop,
      )!;
      final fast = ExportProfile.tiktok.planFor(
        _source,
        duration,
        HevcEncoder.nvenc,
        crop: crop,
      )!;
      final gpuRetry = fast.retryForSize(4100000000, duration)!;
      final cpuRetry = quality.retryForSize(4100000000, duration)!;
      final fallback = fast.withEncoder(HevcEncoder.x265);
      final detected = fast.withEncoder(HevcEncoder.qsv);
      for (final plan in [
        quality,
        fast,
        cpuRetry,
        gpuRetry,
        fallback,
        detected,
      ]) {
        expect(plan.crop, crop);
        expect((plan.width, plan.height), size);
        expect(plan.frameRateArgument, '60000/1001');
        expect(plan.sizeLimitBytes, 4000000000);
        expect(plan.audioBitRate, 256000);
      }
      for (final plan in [quality, cpuRetry, fallback]) {
        expect(plan.encoder, HevcEncoder.x265);
        expect(plan.crf, 14);
      }
      expect(quality.videoBitRate, 100000000);
      expect(fallback.videoBitRate, quality.videoBitRate);
      expect(cpuRetry.videoBitRate, lessThan(quality.videoBitRate));
      expect(fast.encoder, HevcEncoder.nvenc);
      expect(fast.crf, isNull);
      expect(fast.hardwareRateControl.targetBitRate, gpuTarget);
      expect(detected.encoder, HevcEncoder.qsv);
      expect(detected.hardwareRateControl, fast.hardwareRateControl);
      expect(gpuRetry.encoder, HevcEncoder.nvenc);
      expect(gpuRetry.hardwareRateControl.targetBitRate, lessThan(gpuTarget));

      final discord = ExportProfile.discord.planFor(
        _source,
        const Duration(seconds: 4),
        HevcEncoder.x265,
        crop: crop,
      )!;
      expect(discord.crop, crop);
      expect((discord.width, discord.height), size);
      expect(discord.sizeLimitBytes, 20000000);
      expect(discord.crf, 18);
    });
  }

  test('vertical TikTok keeps the largest even 9:16 crop before scaling', () {
    for (final (input, crop, output) in [
      ((3840, 2160), (1206, 2144), (1080, 1920)),
      ((2560, 1440), (810, 1440), (810, 1440)),
      ((1920, 1080), (594, 1056), (594, 1056)),
      ((1080, 1920), (1080, 1920), (1080, 1920)),
      ((1080, 2400), (1080, 1920), (1080, 1920)),
      ((640, 360), (198, 352), (360, 640)),
      ((7680, 4320), (2430, 4320), (1080, 1920)),
    ]) {
      final source = (width: input.$1, height: input.$2);
      expect(VideoCrop.vertical.sourceSize(source), (
        width: crop.$1,
        height: crop.$2,
      ));
      expect(VideoCrop.vertical.outputSize(source), (
        width: output.$1,
        height: output.$2,
      ));
    }
  });

  test('square TikTok keeps the even short edge up to 1080', () {
    for (final (width, height, edge) in [
      (3840, 2160, 1080),
      (1920, 1080, 1080),
      (1080, 1920, 1080),
      (1081, 1081, 1080),
      (7680, 4320, 1080),
      (640, 360, 360),
    ]) {
      expect(VideoCrop.square.outputSize((width: width, height: height)), (
        width: edge,
        height: edge,
      ));
    }
  });

  test('TikTok keeps Full HD, capped source fps and CRF 14 across trims', () {
    for (final duration in [
      const Duration(milliseconds: 200),
      const Duration(seconds: 90),
      _source.duration,
    ]) {
      final plan = VideoEngine.planTikTokExport(
        video: _source,
        duration: duration,
      )!;
      expect(plan.isTikTok, isTrue);
      expect(plan.sizeLimitBytes, 4_000_000_000);
      expect((plan.width, plan.height), (1920, 1080));
      expect(plan.frameRateArgument, '60000/1001');
      expect(plan.encoder, HevcEncoder.x265);
      expect(plan.audioBitRate, 256000);
      final rates = plan.qualityRateControl(duration)!;
      expect(rates.crf, 14);
      expect(rates.maxBitRate, greaterThan(40_000_000));
    }
    final discord = VideoEngine.planExport(_source, _source.duration)!;
    expect(discord.isTikTok, isFalse);
    expect(discord.sizeLimitBytes, DiscordUploadLimit.mb20.bytes);
    expect((discord.width, discord.height), (1280, 720));
    expect(discord.frameRateArgument, '30000/1001');
    expect(discord.crf, isNull);
  });

  test('TikTok fits the display frame without cropping or upscaling', () {
    for (final (source, output, fps, expectedRate) in [
      ((1440, 2560), (1080, 1920), 120.0, 60.0),
      ((2560, 1440), (1920, 1080), 144.0, 60.0),
      ((7680, 4320), (1920, 1080), 60.0, 60.0),
      ((4320, 7680), (1080, 1920), 60.0, 60.0),
      ((1600, 1200), (1440, 1080), 30.0, 30.0),
      ((1200, 1600), (1080, 1440), 30.0, 30.0),
      ((1280, 720), (1280, 720), 30.0, 30.0),
      ((640, 360), (640, 360), 15.0, 24.0),
      ((360, 641), (360, 640), 25.0, 25.0),
      ((2560, 1080), (1920, 810), 59.9998, 60.0),
      ((1080, 2560), (810, 1920), 60.0, 60.0),
      ((7680, 1440), (1920, 360), 60.0, 60.0),
    ]) {
      final plan = ExportPlan.forTikTok(
        duration: const Duration(minutes: 1),
        frameSize: (width: source.$1, height: source.$2),
        frameRate: fps,
        hasAudio: false,
      )!;
      expect((plan.width, plan.height), output);
      expect(plan.frameRate, expectedRate);
      expect(plan.audioBitRate, 0);
    }
  });

  test(
    'TikTok rate control reserves room for audio, the container and VBV',
    () {
      const short = Duration(seconds: 30);
      const long = Duration(minutes: 10);
      final clip = VideoEngine.planTikTokExport(
        video: _source,
        duration: short,
      )!;
      final full = VideoEngine.planTikTokExport(
        video: _source,
        duration: long,
      )!;
      expect(clip.qualityRateControl(short)!.maxBitRate, 100000000);
      expect(
        clip.withEncoder(HevcEncoder.nvenc).hardwareRateControl.targetBitRate,
        20000000,
      );
      final cpu = full.qualityRateControl(long)!;
      final gpu = full.withEncoder(HevcEncoder.qsv).hardwareRateControl;
      expect(cpu.maxBitRate, inInclusiveRange(50000000, 51000000));
      expect(gpu.maxBitRate, 40000000);
      for (final (rate, buffer) in [
        (cpu.maxBitRate, cpu.bufferBits),
        (gpu.maxBitRate, gpu.bufferBits),
      ]) {
        final bits = (rate + 256000 + 24000) * long.inSeconds + buffer;
        expect(bits, lessThanOrEqualTo(3800000000 * 8));
      }
      expect(gpu.targetBitRate, lessThan(gpu.maxBitRate));
    },
  );

  test('only TikTok accepts exactly 4 GB and its retries keep the profile', () {
    final duration = _source.duration;
    final quality = VideoEngine.planTikTokExport(
      video: _source,
      duration: duration,
    )!;
    final discord = VideoEngine.planExport(_source, duration)!;
    expect(discord.fitsSize(20000000), isFalse);
    expect(discord.fitsSize(19999999), isTrue);
    for (final plan in [quality, quality.withEncoder(HevcEncoder.amf)]) {
      expect(plan.fitsSize(4000000000), isTrue);
      expect(plan.fitsSize(4000000001), isFalse);
      final retry = plan.retryForSize(4100000000, duration)!;
      expect(retry.isTikTok, isTrue);
      expect(retry.encoder, plan.encoder);
      expect((retry.width, retry.height), (1920, 1080));
      expect(retry.audioBitRate, 256000);
      expect(retry.videoBitRate, inExclusiveRange(20000000, plan.videoBitRate));
      if (plan.encoder.isHardware) {
        expect(
          retry.hardwareRateControl.targetBitRate,
          lessThan(plan.hardwareRateControl.targetBitRate),
        );
      } else {
        expect(retry.qualityRateControl(duration)!.crf, 14);
      }
    }
  });

  test('TikTok rejects empty trims or frames below the upload minimum', () {
    expect(
      VideoEngine.planTikTokExport(video: _source, duration: Duration.zero),
      isNull,
    );
    for (final source in [
      null,
      (width: 1280, height: 359),
      (width: 7680, height: 1438),
      (width: 1080, height: 7680),
    ]) {
      expect(
        ExportPlan.forTikTok(
          duration: const Duration(seconds: 3),
          frameSize: source,
          frameRate: 30,
          hasAudio: false,
        ),
        isNull,
      );
    }
  });

  testWidgets('only the Discord summary includes its size limit', (
    tester,
  ) async {
    Future<void> showPlan(ExportPlan plan) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: Themes.dark,
        home: Scaffold(body: ExportPlanSummary(plan: plan)),
      ),
    );

    await showPlan(VideoEngine.planExport(_source, _source.duration)!);
    expect(find.textContaining('< 20 MB'), findsOneWidget);
    await showPlan(
      VideoEngine.planTikTokExport(video: _source, duration: _source.duration)!,
    );
    expect(find.textContaining('20 MB'), findsNothing);
    expect(
      find.text('x265 · CRF 14 · 50.3 Mb/s peak · AAC 256 kb/s'),
      findsOneWidget,
    );
    expect(find.text('H.265 · MP4 · 1920 × 1080 · 59.94 fps'), findsOneWidget);
  });
}
