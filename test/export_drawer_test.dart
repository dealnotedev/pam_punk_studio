import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/workspace_toolbar.dart';
import 'package:pam_punk_studio/src/editor/clip_workspace.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_card.dart';
import 'package:pam_punk_studio/src/export/export_drawer.dart';
import 'package:pam_punk_studio/src/export/export_panel.dart';
import 'package:pam_punk_studio/src/export/export_plan_summary.dart';
import 'package:pam_punk_studio/src/export/export_speed.dart';
import 'package:pam_punk_studio/src/export/export_toggle.dart';
import 'package:pam_punk_studio/src/export/frame_interpolation.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/tiktok/client.dart';

const _video = VideoInfo(
  path: 'recording.mp4',
  duration: Duration(minutes: 3),
  frameSize: (width: 1920, height: 1080),
  averageFrameRate: 60,
  hasAudio: true,
);

void main() {
  Future<void> load(
    WidgetTester tester,
    Size size, {
    bool configured = true,
    bool phoneAvailable = true,
    bool sourceMuted = false,
    bool locked = false,
    bool light = false,
    double scale = 1,
    Duration? outputDuration,
    FrameInterpolation? interpolation,
    int outsideCount = 0,
    ExportProfile initialProfile = ExportProfile.discord,
    VideoCrop? crop,
    VoidCallback? onExport,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var open = false;
    var end = _video.duration;
    var profile = initialProfile;
    var uploadLimit = DiscordUploadLimit.mb20;
    var audioFormat = AudioFormat.mp3;
    var speed = ExportSpeed.quality;
    await tester.pumpWidget(
      MaterialApp(
        theme: light ? Themes.light : Themes.dark,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              final encoder = speed == ExportSpeed.fast
                  ? HevcEncoder.nvenc
                  : HevcEncoder.x265;
              final plan = profile.planFor(
                _video,
                outputDuration ?? end,
                encoder,
                crop: crop,
                sourceMuted: sourceMuted,
                audioFormat: audioFormat,
                discordUploadLimit: uploadLimit,
              );
              return ClipWorkspace(
                gallery: const Column(
                  children: [WorkspaceToolbar(child: Text('Gallery'))],
                ),
                editorBuilder: (_) => ColoredBox(
                  key: const ValueKey('editor'),
                  color: Colors.transparent,
                  child: Column(
                    children: [
                      WorkspaceToolbar(
                        child: Row(
                          children: [
                            const Expanded(child: SizedBox(height: 70)),
                            Visibility(
                              visible: !open,
                              maintainState: true,
                              child: ExportButton(
                                onTap: () => setState(() => open = true),
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => end = const Duration(seconds: 5)),
                        child: const Text('Trim'),
                      ),
                    ],
                  ),
                ),
                exportOpen: open,
                exportPanel: ExportDrawer(
                  video: _video,
                  frames: const [],
                  start: Duration.zero,
                  end: end,
                  outputDuration: outputDuration,
                  outsideCount: outsideCount,
                  profile: profile,
                  discordUploadLimit: uploadLimit,
                  onDiscordUploadLimitChanged: locked
                      ? null
                      : (choice) => setState(() => uploadLimit = choice),
                  tikTokAvailable: configured,
                  phoneAvailable: phoneAvailable,
                  onProfileChanged: locked
                      ? null
                      : (choice) => setState(() => profile = choice),
                  onClose: () => setState(() => open = false),
                  child: ExportPanel(
                    plan: plan,
                    profile: profile,
                    audioFormat: audioFormat,
                    onAudioFormatChanged: locked
                        ? null
                        : (format) => setState(() => audioFormat = format),
                    speed: speed,
                    interpolation: interpolation,
                    onInterpolationChanged: (choice) =>
                        setState(() => interpolation = choice),
                    onSpeedChanged: (choice) => setState(() => speed = choice),
                    onExport: onExport ?? () {},
                    postOptionsBuilder: profile == ExportProfile.tiktok
                        ? (_) => const Text('Post to TikTok')
                        : null,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final editor = find.byKey(const ValueKey('editor'));
  final drawer = find.byType(ExportDrawer);
  Finder closeButton() =>
      find.descendant(of: drawer, matching: find.bySemanticsLabel('Close'));
  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byType(ExportButton));
    await tester.pumpAndSettle();
  }

  Future<void> closeDrawer(WidgetTester tester) async {
    await tester.tap(closeButton());
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byType(ExportButton), findsOneWidget);
  }

  testWidgets('the drawer shows the source label only on hover', (
    tester,
  ) async {
    await load(
      tester,
      const Size(1280, 720),
      outputDuration: const Duration(seconds: 42),
    );
    await openDrawer(tester);
    const label = 'Source thumbnail';
    expect(find.text(label), findsNothing);
    expect(find.text('Edited length · 00:42.000'), findsOneWidget);
    expect(find.text('00:00.000 – 03:00.000'), findsOneWidget);
    expect(find.textContaining('outside selection'), findsNothing);

    final thumbnail = find.byTooltip(label);
    expect(
      find.semantics.byPredicate((node) => node.tooltip == label),
      findsOne,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(thumbnail));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(label), findsOneWidget);

    await mouse.moveTo(tester.getCenter(find.text(_video.path)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(label), findsNothing);
  });

  testWidgets('export lists the number of layers outside the selection', (
    tester,
  ) async {
    await load(tester, const Size(800, 720), outsideCount: 2, scale: 1.5);
    await openDrawer(tester);
    expect(find.text('2 layers outside selection'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard focus enters export and returns on Escape', (
    tester,
  ) async {
    await load(tester, const Size(800, 720));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      primaryFocus?.context?.findAncestorWidgetOfExactType<ExportButton>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(
      primaryFocus?.context?.findAncestorWidgetOfExactType<ExportDrawer>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(
      primaryFocus?.context?.findAncestorWidgetOfExactType<ExportButton>(),
      isNotNull,
    );
  });

  testWidgets(
    'Windows export settings scroll by wheel with no visible scrollbar',
    (tester) async {
      await load(
        tester,
        const Size(1280, 380),
        initialProfile: ExportProfile.tiktok,
      );
      await openDrawer(tester);
      final scrollable = find.descendant(
        of: drawer,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, 0);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(scrollable),
          scrollDelta: const Offset(0, 500),
        ),
      );
      await tester.pumpAndSettle();
      expect(position.pixels, position.maxScrollExtent);
      expect(find.text('Post to TikTok').hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: drawer, matching: find.byType(Scrollbar)),
        findsNothing,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'the drawer aligns toolbars and groups clip and encoding controls',
    (tester) async {
      await load(tester, const Size(1440, 800));
      await openDrawer(tester);
      expect(find.byType(ExportButton), findsNothing);
      expect(find.text('Export'), findsOneWidget);
      final toolbars = find.byType(WorkspaceToolbar);
      expect(toolbars, findsNWidgets(3));
      final header = find.descendant(of: drawer, matching: toolbars);
      expect(tester.getSize(header).height, 86);
      expect(tester.getSize(toolbars.first).height, 86);
      expect(find.byType(VerticalDivider), findsNothing);
      expect(tester.getRect(header).left, tester.getRect(editor).right);
      final clip = find.widgetWithText(ExportCard, _video.path);
      final encoding = find.ancestor(
        of: find.byType(ExportPlanSummary),
        matching: find.byType(ExportCard),
      );
      expect(find.byType(ExportCard), findsNWidgets(2));
      expect(
        find.descendant(of: clip, matching: find.text('TikTok')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: encoding, matching: find.text('Quality')),
        findsOneWidget,
      );
      expect(
        tester.getRect(clip).bottom,
        lessThan(tester.getRect(encoding).top),
      );
      expect(
        tester.getRect(encoding).bottom,
        lessThan(tester.getRect(find.text('Export clip')).top),
      );
      await closeDrawer(tester);
    },
  );

  testWidgets(
    'the drawer pushes the live editor and displays the actual trim plan',
    (tester) async {
      await load(tester, const Size(1440, 800));
      final original = tester.getRect(editor);
      final element = tester.element(editor);
      expect(drawer, findsNothing);
      await tester.tap(find.byType(ExportButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final midway = tester.getRect(editor);
      await tester.pumpAndSettle();
      expect(tester.getRect(editor).right, tester.getRect(drawer).left);
      expect(tester.getRect(editor).left, original.left);
      expect(midway.width, lessThan(original.width));
      expect(midway.width, greaterThan(tester.getSize(editor).width));
      expect(find.text('H.265 · MP4 · 1280 × 720 · 30 fps'), findsOneWidget);
      expect(find.textContaining('< 20 MB'), findsOneWidget);
      expect(find.text('Fast'), findsOneWidget);
      expect(find.text('Quality'), findsOneWidget);
      await tester.tap(find.text('Trim'));
      await tester.pumpAndSettle();
      expect(find.text('H.265 · MP4 · 1920 × 1080 · 60 fps'), findsOneWidget);
      expect(find.text('00:00.000 – 00:05.000'), findsOneWidget);
      expect(find.text('Edited length · 00:05.000'), findsOneWidget);
      await closeDrawer(tester);
      expect(tester.getRect(editor), original);
      expect(tester.element(editor), same(element));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Discord upload limits replan the trim and survive profile changes',
    (tester) async {
      await load(tester, const Size(1280, 760));
      await openDrawer(tester);
      expect(find.text('Upload limit'), findsOneWidget);
      expect(find.textContaining('1280 × 720 · 30 fps'), findsOneWidget);
      await tester.tap(find.text('20 MB · Free'));
      await tester.pumpAndSettle();
      expect(find.text('50 MB · Nitro Basic or Level 2'), findsOneWidget);
      expect(find.text('100 MB · Level 3 server'), findsOneWidget);
      expect(find.text('250 MB · Select servers only'), findsOneWidget);
      await tester.tap(find.text('1 GB · Nitro'));
      await tester.pumpAndSettle();
      expect(find.text('< 1 GB'), findsOneWidget);
      expect(find.textContaining('1920 × 1080 · 60 fps'), findsOneWidget);
      await tester.tap(find.text('Fast'));
      await tester.pumpAndSettle();
      expect(find.text('< 1 GB'), findsOneWidget);
      for (final profile in ['Send to Phone', 'TikTok', 'Audio only']) {
        await tester.tap(find.text(profile));
        await tester.pumpAndSettle();
        expect(find.text('Upload limit'), findsNothing);
        expect(find.textContaining('1 GB'), findsNothing);
      }
      await tester.tap(find.text('Discord'));
      await tester.pumpAndSettle();
      expect(find.text('1 GB · Nitro'), findsOneWidget);
      expect(find.text('< 1 GB'), findsOneWidget);
      await closeDrawer(tester);
      await openDrawer(tester);
      expect(find.text('< 1 GB'), findsOneWidget);
    },
  );

  testWidgets('a larger Discord limit can make a long edit exportable', (
    tester,
  ) async {
    var exports = 0;
    await load(
      tester,
      const Size(1280, 760),
      outputDuration: const Duration(hours: 1),
      onExport: () => exports++,
    );
    await openDrawer(tester);
    expect(find.textContaining('too long'), findsOneWidget);
    await tester.tap(find.text('Export clip'));
    expect(exports, 0);
    await tester.tap(find.text('20 MB · Free'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('50 MB · Nitro Basic or Level 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('too long'), findsNothing);
    expect(find.text('< 50 MB'), findsOneWidget);
    await tester.tap(find.text('Export clip'));
    expect(exports, 1);
  });

  testWidgets('the open drawer keeps its width across workspace layouts', (
    tester,
  ) async {
    await load(tester, const Size(1440, 800));
    await openDrawer(tester);
    final originalEditor = tester.element(editor);
    final originalDrawer = tester.element(drawer);
    for (final (width, gallery, overlay) in const [
      (1440.0, true, false),
      (1176.0, true, false),
      (1175.0, false, false),
      (928.0, false, false),
      (927.0, false, true),
      (340.0, false, true),
      (1440.0, true, false),
    ]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      final panel = tester.getRect(drawer);
      final content = tester.getRect(editor);
      expect(panel.width, width < 368 ? width : 368, reason: 'width $width');
      expect(panel.right, width);
      expect(find.text('Gallery'), gallery ? findsOneWidget : findsNothing);
      expect(content.left, gallery ? 248 : 0);
      expect(content.right, overlay ? width : panel.left);
      expect(tester.element(editor), same(originalEditor));
      expect(tester.element(drawer), same(originalDrawer));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'Windows enables TikTok by default and honors the build override',
    (tester) async {
      const overridden = bool.hasEnvironment('PAM_TIKTOK_API');
      const endpoint = String.fromEnvironment('PAM_TIKTOK_API');
      final enabled =
          !overridden || DesktopTikTokClient.configured(endpoint) != null;
      final client = TikTokClient.shared;
      expect(client, enabled ? isA<DesktopTikTokClient>() : isNull);
      await load(tester, const Size(1280, 760), configured: client != null);
      await openDrawer(tester);

      final tikTok = find.text('TikTok');
      expect(
        tester.getSemantics(tikTok),
        isSemantics(isEnabled: enabled, isSelected: false),
      );
      await tester.tap(tikTok);
      await tester.pumpAndSettle();
      expect(
        find.text('Post to TikTok'),
        enabled ? findsOneWidget : findsNothing,
      );
      expect(find.text('Video format'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'offline builds explain the disabled TikTok option and keep Discord working',
    (tester) async {
      var exports = 0;
      await load(
        tester,
        const Size(1280, 760),
        configured: false,
        onExport: () => exports++,
      );
      await openDrawer(tester);
      const message = 'TikTok export is unavailable in this build.';
      final tikTok = find.text('TikTok');
      expect(
        tester.getSemantics(tikTok),
        isSemantics(isSelected: false, isEnabled: false, tooltip: message),
      );
      expect(find.text(message), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(tikTok));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);

      await tester.tap(tikTok);
      await tester.pumpAndSettle();
      expect(find.text('Post to TikTok'), findsNothing);
      expect(
        tester.getSemantics(find.text('Discord')),
        isSemantics(isSelected: true, isEnabled: true),
      );
      await tester.tap(find.text('Export clip'));
      await tester.pumpAndSettle();
      expect(exports, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('the thumbnail and speed choices have tooltips with TikTok', (
    tester,
  ) async {
    await load(tester, const Size(1280, 760));
    await openDrawer(tester);
    await tester.tap(find.text('TikTok'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Source thumbnail'), findsOneWidget);
    for (final target in [
      find.text(_video.path),
      closeButton(),
      find.text('Discord'),
      find.text('TikTok'),
    ]) {
      expect(target, findsOneWidget);
      expect(
        find.ancestor(of: target, matching: find.byType(Tooltip)),
        findsNothing,
      );
      expect(tester.getSemantics(target).tooltip, isEmpty);
    }
    for (final speed in ['Fast', 'Quality']) {
      expect(
        find.ancestor(of: find.text(speed), matching: find.byType(Tooltip)),
        findsOneWidget,
      );
    }
  });

  testWidgets('audio exports keep the trim and replace video settings', (
    tester,
  ) async {
    var exports = 0;
    await load(
      tester,
      const Size(1280, 760),
      interpolation: FrameInterpolation.rifeBalanced,
      crop: VideoCrop.vertical,
      onExport: () => exports++,
    );
    await openDrawer(tester);
    await tester.tap(find.text('Fast'));
    await tester.tap(find.text('Audio only'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Audio only')),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('MP3')),
      isSemantics(isSelected: true),
    );
    expect(find.text('MP3 · 320 kb/s · 48 kHz · Stereo'), findsOneWidget);
    expect(find.text('Export speed'), findsNothing);
    expect(find.text('Slow motion'), findsNothing);
    expect(find.textContaining('H.265'), findsNothing);
    expect(find.text('Export and send'), findsNothing);
    await tester.tap(find.text('Export audio'));
    expect(exports, 1);

    await tester.tap(find.text('Trim'));
    await tester.tap(find.text('WAV'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('WAV')),
      isSemantics(isSelected: true),
    );
    expect(find.text('WAV · 16-bit PCM · 48 kHz · Stereo'), findsOneWidget);
    expect(find.text('00:00.000 – 00:05.000'), findsOneWidget);
    await tester.tap(find.text('Export audio'));
    expect(exports, 2);

    await tester.tap(find.text('Discord'));
    await tester.pumpAndSettle();
    expect(find.textContaining('NVENC'), findsOneWidget);
    expect(find.text('Smooth (balanced)'), findsOneWidget);
    expect(find.textContaining('594 × 1056'), findsOneWidget);
    expect(find.text('Audio format'), findsNothing);
    await tester.tap(find.text('Audio only'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('WAV')),
      isSemantics(isSelected: true),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a silent selection explains why audio export is disabled', (
    tester,
  ) async {
    await load(
      tester,
      const Size(330, 540),
      scale: 1.8,
      phoneAvailable: false,
      configured: false,
      sourceMuted: true,
      initialProfile: ExportProfile.audio,
      onExport: () => fail('No audio to export'),
    );
    await openDrawer(tester);
    expect(find.textContaining('This selection has no audio.'), findsOneWidget);
    await tester.ensureVisible(find.text('WAV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WAV'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('WAV')),
      isSemantics(isSelected: true),
    );
    final action = find.text('Export audio');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    await tester.tap(action);
    expect(tester.takeException(), isNull);
  });

  test('phone planning preserves mute and added audio independently', () {
    ExportPlan plan({required bool addedSound}) => ExportProfile.phone.planFor(
      _video,
      const Duration(seconds: 10),
      HevcEncoder.x265,
      sourceMuted: true,
      addedSound: addedSound,
    )!;
    expect(plan(addedSound: false).audioBitRate, 0);
    expect(plan(addedSound: true).audioBitRate, greaterThan(0));
  });

  testWidgets(
    'phone export uses its own budget and action without a TikTok client',
    (tester) async {
      var exports = 0;
      const edited = Duration(seconds: 5);
      await load(
        tester,
        const Size(1280, 800),
        configured: false,
        outputDuration: edited,
        onExport: () => exports++,
      );
      await openDrawer(tester);
      final phone = find.text('Send to Phone');
      expect(
        tester.getSemantics(phone),
        isSemantics(isSelected: false, isEnabled: true),
      );
      await tester.tap(phone);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(phone), isSemantics(isSelected: true));
      expect(find.text('Up to 48 MiB'), findsOneWidget);
      expect(find.textContaining('Wi-Fi or mobile data'), findsOneWidget);
      expect(find.textContaining('QR code'), findsOneWidget);
      expect(find.textContaining('< 20 MB'), findsNothing);
      expect(find.text('Export clip'), findsNothing);
      expect(find.text('Post to TikTok'), findsNothing);
      expect(find.text('Edited length · 00:05.000'), findsOneWidget);
      await tester.tap(find.text('Fast'));
      await tester.pumpAndSettle();
      final summary = tester.widget<ExportPlanSummary>(
        find.byType(ExportPlanSummary),
      );
      expect(summary.plan.isPhone, isTrue);
      expect(summary.plan.sizeLimitBytes, 48 << 20);
      expect(summary.plan.encoder, HevcEncoder.nvenc);
      expect(summary.plan.frameRate, 60);
      expect(summary.plan.height, 1080);
      expect(exports, 0);
      await tester.tap(find.text('Export and send'));
      await tester.pumpAndSettle();
      expect(exports, 1);
      await tester.tap(find.text('Discord'));
      await tester.pumpAndSettle();
      expect(find.text('< 20 MB'), findsOneWidget);
      expect(find.text('Up to 48 MiB'), findsNothing);
      expect(find.text('Export and send'), findsNothing);
      expect(find.textContaining('QR code'), findsNothing);
      expect(find.textContaining('NVENC'), findsOneWidget);
    },
  );

  testWidgets('all destinations share the slow-motion choice', (tester) async {
    await load(
      tester,
      const Size(1280, 800),
      outputDuration: const Duration(seconds: 8),
      interpolation: FrameInterpolation.repeat,
    );
    await openDrawer(tester);
    await tester.tap(find.text('No frame generation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Smooth (balanced)'));
    await tester.pumpAndSettle();
    for (final (profile, action) in [
      ('TikTok', 'Post to TikTok'),
      ('Send to Phone', 'Export and send'),
      ('Discord', 'Export clip'),
    ]) {
      await tester.tap(find.text(profile));
      await tester.pumpAndSettle();
      expect(find.text('Smooth (balanced)'), findsOneWidget);
      final divider = find.descendant(
        of: find.byType(ExportPanel),
        matching: find.byType(Divider),
      );
      expect(divider, findsOneWidget);
      expect(
        tester.getRect(divider).bottom,
        lessThanOrEqualTo(tester.getRect(find.text('Export speed')).top),
      );
      expect(find.text(action), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('builds without phone transfers keep both original profiles', (
    tester,
  ) async {
    await load(tester, const Size(1280, 760), phoneAvailable: false);
    await openDrawer(tester);
    expect(find.text('Send to Phone'), findsNothing);
    expect(find.text('Export clip'), findsOneWidget);
    await tester.tap(find.text('TikTok'));
    await tester.pumpAndSettle();
    expect(find.text('Post to TikTok'), findsOneWidget);
    expect(find.text('Send to Phone'), findsNothing);
  });

  testWidgets(
    'all profiles keep the editor crop and trim without a crop picker',
    (tester) async {
      final crop = VideoCrop.vertical.positioned(.8, .5);
      await load(tester, const Size(1280, 800), crop: crop);
      await openDrawer(tester);
      await tester.tap(find.text('Trim'));
      await tester.pumpAndSettle();

      void expectEditorFraming() {
        final summary = tester.widget<ExportPlanSummary>(
          find.byType(ExportPlanSummary),
        );
        expect(summary.plan.crop, crop);
        expect(find.textContaining('594 × 1056'), findsOneWidget);
        expect(find.text('00:00.000 – 00:05.000'), findsOneWidget);
        for (final label in [
          'Crop',
          'Video format',
          'Original',
          '1:1',
          '16:9',
          '9:16',
        ]) {
          expect(find.text(label), findsNothing);
        }
      }

      expectEditorFraming();
      await tester.tap(find.text('TikTok'));
      await tester.pumpAndSettle();
      expect(find.textContaining('x265 · CRF 14'), findsOneWidget);
      expectEditorFraming();
      await closeDrawer(tester);
      await openDrawer(tester);
      expectEditorFraming();
      await tester.tap(find.text('Send to Phone'));
      await tester.pumpAndSettle();
      expect(find.text('Up to 48 MiB'), findsOneWidget);
      expect(find.text('Post to TikTok'), findsNothing);
      expectEditorFraming();
      await tester.tap(find.text('Discord'));
      await tester.pumpAndSettle();
      expect(find.textContaining('< 20 MB'), findsOneWidget);
      expectEditorFraming();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a narrow locked drawer shows the cropped output size', (
    tester,
  ) async {
    await load(
      tester,
      const Size(330, 720),
      initialProfile: ExportProfile.tiktok,
      crop: VideoCrop.square,
      locked: true,
      scale: 2,
    );
    await openDrawer(tester);
    final size = find.textContaining('1080 × 1080');
    await tester.ensureVisible(size);
    await tester.pumpAndSettle();
    expect(size.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Discord matches the speed toggle fill before and after selecting TikTok',
    (tester) async {
      await load(tester, const Size(1280, 760), light: true);
      await tester.tap(
        find.byType(ExportButton),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      ui.Image fill(String label) {
        final option = find.widgetWithText(InkWell, label);
        final boundary = tester
            .element(option)
            .findAncestorRenderObjectOfType<RenderRepaintBoundary>()!;
        final layer = boundary.debugLayer! as OffsetLayer;
        // Sample the padding, clear of the border, icon and text.
        final point = tester.getTopLeft(option) + const Offset(8, 4);
        final region = boundary.globalToLocal(point) & const Size(3, 3);
        final image = layer.toImageSync(region);
        addTearDown(image.dispose);
        return image;
      }

      const discord = 'Discord';
      await expectLater(fill(discord), matchesReferenceImage(fill('Quality')));
      await tester.tap(find.text('TikTok'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await expectLater(fill(discord), matchesReferenceImage(fill('Fast')));
      await closeDrawer(tester);
      await openDrawer(tester);
      await expectLater(fill(discord), matchesReferenceImage(fill('Fast')));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('profile changes share the speed and retain the trim', (
    tester,
  ) async {
    await load(tester, const Size(1030, 680));
    await openDrawer(tester);
    expect(find.text('Gallery'), findsNothing);
    expect(find.byType(WorkspaceToolbar), findsNWidgets(2));
    expect(tester.getSize(find.byType(WorkspaceToolbar).last).height, 86);
    expect(tester.getRect(editor).right, tester.getRect(drawer).left);
    final discord = find.text('Discord');
    final tikTok = find.text('TikTok');
    expect(find.byType(ExportToggle), findsNWidgets(2));
    final profileRect = tester.getRect(find.byType(ExportToggle).first);
    final speedRect = tester.getRect(find.byType(ExportToggle).last);
    expect(profileRect.left, speedRect.left);
    expect(profileRect.width, speedRect.width);
    expect(tester.getCenter(discord).dy, tester.getCenter(tikTok).dy);
    expect(tester.getSemantics(discord), isSemantics(isSelected: true));
    expect(tester.getSemantics(tikTok), isSemantics(isSelected: false));
    await tester.tap(tikTok);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(discord), isSemantics(isSelected: false));
    expect(tester.getSemantics(tikTok), isSemantics(isSelected: true));
    expect(find.byType(ExportToggle), findsNWidgets(2));
    expect(find.text('Export clip'), findsNothing);
    expect(find.text('Post to TikTok'), findsOneWidget);
    expect(find.textContaining('< 20 MB'), findsNothing);
    expect(find.text('H.265 · MP4 · 1920 × 1080 · 60 fps'), findsOneWidget);
    expect(find.textContaining('x265 · CRF 14'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Quality')),
      isSemantics(
        label: 'Quality',
        tooltip: 'Encode with x265 on the CPU. Best detail, but slower.',
      ),
    );
    await tester.tap(find.text('Fast'));
    await tester.pumpAndSettle();
    expect(find.text('H.265 · MP4 · 1920 × 1080 · 60 fps'), findsOneWidget);
    expect(find.textContaining('NVENC · 20 Mb/s target'), findsOneWidget);
    expect(find.textContaining('AAC 256 kb/s'), findsOneWidget);
    expect(find.text('00:00.000 – 03:00.000'), findsOneWidget);
    await closeDrawer(tester);
    expect(find.text('Gallery'), findsOneWidget);
    await openDrawer(tester);
    expect(find.text('Export clip'), findsNothing);
    await tester.tap(discord);
    await tester.pumpAndSettle();
    expect(find.textContaining('H.265 · MP4'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Quality')),
      isSemantics(
        label: 'Quality',
        tooltip: 'Encode with x265 on the CPU. Best detail, but slower.',
      ),
    );
    expect(find.textContaining('NVENC'), findsOneWidget);
    expect(find.textContaining('< 20 MB'), findsOneWidget);
    expect(find.text('Post to TikTok'), findsNothing);
    expect(find.text('Export clip'), findsOneWidget);
    expect(find.text('00:00.000 – 03:00.000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'all profile buttons remain visible at large text sizes and respect the lock',
    (tester) async {
      await load(tester, const Size(480, 640), locked: true, scale: 2);
      await openDrawer(tester);
      final discord = find.text('Discord');
      final tikTok = find.text('TikTok');
      expect(
        tester.getSemantics(discord),
        isSemantics(isSelected: true, isEnabled: false),
      );
      expect(
        tester.getSemantics(tikTok),
        isSemantics(isSelected: false, isEnabled: false),
      );
      final phone = find.text('Send to Phone');
      await tester.ensureVisible(phone);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(phone),
        isSemantics(isSelected: false, isEnabled: false),
      );
      await tester.tap(phone);
      await tester.pumpAndSettle();
      expect(find.text('Export clip'), findsOneWidget);
      expect(find.text('Export and send'), findsNothing);
      final limit = find.text('20 MB · Free');
      await tester.ensureVisible(limit);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(limit), isSemantics(isEnabled: false));
      await tester.tap(limit);
      await tester.pumpAndSettle();
      expect(find.text('1 GB · Nitro'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the keyboard switches profiles without moving focus out of the toggle',
    (tester) async {
      await load(tester, const Size(1280, 760));
      await openDrawer(tester);
      final discord = find.text('Discord');
      final tikTok = find.text('TikTok');
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (Focus.of(tester.element(tikTok)).hasFocus) break;
      }
      expect(tester.getSemantics(tikTok), isSemantics(isFocused: true));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(tikTok),
        isSemantics(isSelected: true, isFocused: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Send to Phone')),
        isSemantics(isSelected: true, isFocused: true),
      );
      expect(find.text('Export and send'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(discord), isSemantics(isSelected: true));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large text stacks the phone option in a narrow overlay', (
    tester,
  ) async {
    var exports = 0;
    await load(
      tester,
      const Size(330, 520),
      scale: 1.8,
      interpolation: FrameInterpolation.rifeMaxQuality,
      onExport: () => exports++,
    );
    await openDrawer(tester);
    final profiles = tester.widget<ExportToggle>(
      find.byType(ExportToggle).first,
    );
    expect(profiles.axis, Axis.vertical);
    for (final text in ['Discord', 'TikTok', 'Send to Phone']) {
      final label = find.text(text);
      await tester.ensureVisible(label);
      await tester.pumpAndSettle();
      expect(label.hitTestable(), findsOneWidget);
      expect(tester.getRect(drawer).contains(tester.getCenter(label)), isTrue);
    }
    await tester.tap(find.text('Send to Phone'));
    await tester.pumpAndSettle();
    final interpolation = find.text('Smooth (high quality)');
    await tester.ensureVisible(interpolation);
    await tester.pumpAndSettle();
    expect(interpolation.hitTestable(), findsOneWidget);
    final action = find.text('Export and send');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    await tester.tap(action);
    expect(exports, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small windows show all profiles and close via the cross', (
    tester,
  ) async {
    await load(tester, const Size(480, 420), configured: false);
    final original = tester.getRect(editor);
    await openDrawer(tester);
    expect(tester.getRect(editor), original);
    expect(find.text('Discord'), findsOneWidget);
    expect(find.text('Export profile'), findsOneWidget);
    expect(find.text('TikTok'), findsOneWidget);
    expect(find.text('Send to Phone'), findsOneWidget);
    await tester.tapAt(const Offset(12, 142));
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    expect(find.byType(ExportButton), findsNothing);
    await closeDrawer(tester);
    expect(tester.takeException(), isNull);
  });
}
