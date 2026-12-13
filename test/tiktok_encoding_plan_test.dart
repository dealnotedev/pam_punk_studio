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
  test('TikTok keeps resolution and quality independent of trim length', () {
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
      expect(plan.sizeLimitBytes, isNull);
      expect((plan.width, plan.height), (1920, 1080));
      expect(plan.frameRateArgument, '60000/1001');
      expect(plan.encoder, HevcEncoder.x265);
      expect(plan.withEncoder(HevcEncoder.nvenc), same(plan));
      expect(plan.withVideoBitRate(1000000), same(plan));
      expect(plan.audioBitRate, 128000);
      expect(plan.qualityRateControl(duration), (
        crf: 18,
        maxBitRate: 40000000,
        bufferBits: 20000000,
      ));
    }
    final discord = VideoEngine.planExport(_source, _source.duration)!;
    expect(discord.isTikTok, isFalse);
    expect(discord.sizeLimitBytes, ExportPlan.maxOutputBytes);
    expect((discord.width, discord.height), (1280, 720));
    expect(discord.crf, isNull);
  });

  test('TikTok fits the display frame without cropping or upscaling', () {
    for (final (source, output, fps, expectedRate) in [
      ((1440, 2560), (1080, 1920), 120.0, 60.0),
      ((640, 360), (640, 360), 15.0, 24.0),
      ((360, 641), (360, 640), 25.0, 25.0),
      ((2560, 1080), (1920, 810), 59.9998, 60.0),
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

  test('TikTok rejects empty trims or frames below the upload minimum', () {
    expect(
      VideoEngine.planTikTokExport(video: _source, duration: Duration.zero),
      isNull,
    );
    for (final source in [
      null,
      (width: 1280, height: 359),
      (width: 7680, height: 1080),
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
    expect(find.text('x265 · CRF 18 · AAC 128 kb/s'), findsOneWidget);
    expect(find.text('H.265 · MP4 · 1920 × 1080 · 59.94 fps'), findsOneWidget);
  });
}
