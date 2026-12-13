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
import 'package:pam_punk_studio/src/media/video_engine.dart';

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
    bool locked = false,
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var open = false;
    var end = _video.duration;
    var profile = ExportProfile.discord;
    var speed = ExportSpeed.quality;
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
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
              final plan = profile.planFor(_video, end, encoder)!;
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
                            if (!open)
                              ExportButton(
                                onTap: () => setState(() => open = true),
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
                  profile: profile,
                  tikTokAvailable: configured,
                  onProfileChanged: locked
                      ? null
                      : (choice) => setState(() => profile = choice),
                  onClose: () => setState(() => open = false),
                  child: ExportPanel(
                    plan: plan,
                    speed: speed,
                    onSpeedChanged: (choice) => setState(() => speed = choice),
                    onExport: () {},
                    postOptionsBuilder: profile == ExportProfile.tiktok
                        ? (_) => const Text('Review post')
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
      expect(find.textContaining('1280 × 720'), findsOneWidget);
      expect(find.textContaining('< 20 MB'), findsOneWidget);
      expect(find.text('Fast'), findsOneWidget);
      expect(find.text('Quality'), findsOneWidget);
      await tester.tap(find.text('Trim'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1920 × 1080'), findsOneWidget);
      expect(find.textContaining('00:05.000'), findsOneWidget);
      await closeDrawer(tester);
      expect(tester.getRect(editor), original);
      expect(tester.element(editor), same(element));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the open drawer keeps its width across workspace layouts', (
    tester,
  ) async {
    await load(tester, const Size(1440, 800));
    await openDrawer(tester);
    final originalEditor = tester.element(editor);
    final originalDrawer = tester.element(drawer);
    for (final (width, gallery, overlay) in const [
      (1440.0, true, false),
      (1228.0, true, false),
      (1227.0, false, false),
      (928.0, false, false),
      (927.0, true, true),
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
      expect(content.left, gallery ? 300 : 0);
      expect(content.right, overlay ? width : panel.left);
      expect(tester.element(editor), same(originalEditor));
      expect(tester.element(drawer), same(originalDrawer));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('only encoding speed choices keep their tooltips', (
    tester,
  ) async {
    await load(tester, const Size(1280, 760));
    await openDrawer(tester);
    for (final target in [
      find.text(_video.path),
      closeButton(),
      find.text('Discord · 20 MB'),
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

  testWidgets('profile changes share the speed and retain the trim', (
    tester,
  ) async {
    await load(tester, const Size(1030, 680));
    await openDrawer(tester);
    expect(find.text('Gallery'), findsNothing);
    expect(find.byType(WorkspaceToolbar), findsNWidgets(2));
    expect(tester.getSize(find.byType(WorkspaceToolbar).last).height, 86);
    expect(tester.getRect(editor).right, tester.getRect(drawer).left);
    final discord = find.text('Discord · 20 MB');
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
    expect(find.text('Review post'), findsOneWidget);
    expect(find.textContaining('< 20 MB'), findsNothing);
    expect(find.textContaining('1920 × 1080'), findsOneWidget);
    expect(find.textContaining('x265 · CRF 16'), findsOneWidget);
    await tester.tap(find.text('Fast'));
    await tester.pumpAndSettle();
    expect(find.textContaining('NVENC'), findsOneWidget);
    expect(find.textContaining('AAC 256 kb/s'), findsOneWidget);
    expect(find.textContaining('03:00.000'), findsOneWidget);
    await closeDrawer(tester);
    expect(find.text('Gallery'), findsOneWidget);
    await openDrawer(tester);
    expect(find.text('Export clip'), findsNothing);
    await tester.tap(discord);
    await tester.pumpAndSettle();
    expect(find.textContaining('NVENC'), findsOneWidget);
    expect(find.textContaining('< 20 MB'), findsOneWidget);
    expect(find.text('Review post'), findsNothing);
    expect(find.text('Export clip'), findsOneWidget);
    expect(find.textContaining('03:00.000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'both profile buttons remain visible at large text sizes and respect the lock',
    (tester) async {
      await load(tester, const Size(480, 640), locked: true, scale: 2);
      await openDrawer(tester);
      final discord = find.text('Discord · 20 MB');
      final tikTok = find.text('TikTok');
      expect(
        tester.getSemantics(discord),
        isSemantics(isSelected: true, isEnabled: false),
      );
      expect(
        tester.getSemantics(tikTok),
        isSemantics(isSelected: false, isEnabled: false),
      );
      await tester.tap(tikTok);
      await tester.pumpAndSettle();
      expect(find.text('Export clip'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the keyboard switches profiles without moving focus out of the toggle',
    (tester) async {
      await load(tester, const Size(1280, 760));
      await openDrawer(tester);
      final discord = find.text('Discord · 20 MB');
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
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(discord), isSemantics(isSelected: true));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'small windows close via the cross and offline builds keep Discord',
    (tester) async {
      await load(tester, const Size(480, 420), configured: false);
      final original = tester.getRect(editor);
      await openDrawer(tester);
      expect(tester.getRect(editor), original);
      expect(find.text('Discord · 20 MB'), findsOneWidget);
      expect(find.text('Export profile'), findsNothing);
      expect(find.text('TikTok'), findsNothing);
      await tester.tapAt(const Offset(12, 142));
      await tester.pumpAndSettle();
      expect(drawer, findsOneWidget);
      expect(find.byType(ExportButton), findsNothing);
      await closeDrawer(tester);
      expect(tester.takeException(), isNull);
    },
  );
}
