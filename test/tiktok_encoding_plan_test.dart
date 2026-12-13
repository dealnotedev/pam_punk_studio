import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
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
  test('TikTok keeps UHD, capped source fps and CRF 16 across trims', () {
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
      expect((plan.width, plan.height), (3840, 2160));
      expect(plan.frameRateArgument, '60000/1001');
      expect(plan.encoder, HevcEncoder.x265);
      expect(plan.audioBitRate, 256000);
      final rates = plan.qualityRateControl(duration)!;
      expect(rates.crf, 16);
      expect(rates.maxBitRate, greaterThan(40_000_000));
    }
    final discord = VideoEngine.planExport(_source, _source.duration)!;
    expect(discord.isTikTok, isFalse);
    expect(discord.sizeLimitBytes, ExportPlan.maxOutputBytes);
    expect((discord.width, discord.height), (1280, 720));
    expect(discord.crf, isNull);
  });

  test('TikTok fits the display frame without cropping or upscaling', () {
    for (final (source, output, fps, expectedRate) in [
      ((1440, 2560), (1440, 2560), 120.0, 60.0),
      ((2560, 1440), (2560, 1440), 144.0, 60.0),
      ((7680, 4320), (3840, 2160), 60.0, 60.0),
      ((4320, 7680), (2160, 3840), 60.0, 60.0),
      ((1280, 720), (1280, 720), 30.0, 30.0),
      ((640, 360), (640, 360), 15.0, 24.0),
      ((360, 641), (360, 640), 25.0, 25.0),
      ((2560, 1080), (2560, 1080), 59.9998, 60.0),
      ((7680, 1080), (3840, 540), 60.0, 60.0),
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

  test('UHD rate control reserves room for audio, the container and VBV', () {
    const short = Duration(seconds: 30);
    const long = Duration(minutes: 10);
    final clip = VideoEngine.planTikTokExport(video: _source, duration: short)!;
    final full = VideoEngine.planTikTokExport(video: _source, duration: long)!;
    expect(clip.qualityRateControl(short)!.maxBitRate, 100000000);
    expect(
      clip.withEncoder(HevcEncoder.nvenc).hardwareRateControl.targetBitRate,
      80000000,
    );
    final cpu = full.qualityRateControl(long)!;
    final gpu = full.withEncoder(HevcEncoder.qsv).hardwareRateControl;
    for (final (rate, buffer) in [
      (cpu.maxBitRate, cpu.bufferBits),
      (gpu.maxBitRate, gpu.bufferBits),
    ]) {
      expect(rate, inInclusiveRange(50000000, 51000000));
      final bits = (rate + 256000 + 24000) * long.inSeconds + buffer;
      expect(bits, lessThanOrEqualTo(3800000000 * 8));
    }
    expect(gpu.targetBitRate, lessThan(gpu.maxBitRate));
  });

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
      expect((retry.width, retry.height), (3840, 2160));
      expect(retry.audioBitRate, 256000);
      expect(retry.videoBitRate, inExclusiveRange(30000000, plan.videoBitRate));
      if (plan.encoder.isHardware) {
        expect(
          retry.hardwareRateControl.targetBitRate,
          lessThan(plan.hardwareRateControl.targetBitRate),
        );
      } else {
        expect(retry.qualityRateControl(duration)!.crf, 16);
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
      (width: 7680, height: 718),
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
      find.text('x265 · CRF 16 · 50.3 Mb/s peak · AAC 256 kb/s'),
      findsOneWidget,
    );
    expect(find.text('H.265 · MP4 · 3840 × 2160 · 59.94 fps'), findsOneWidget);
  });
}
