import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio_updater/core/app_version.dart';
import 'package:pam_punk_studio_updater/core/release_client.dart';
import 'package:pam_punk_studio_updater/core/update_failure.dart';
import 'package:pam_punk_studio_updater/l10n/generated/updater_localizations.dart';
import 'package:pam_punk_studio_updater/update_view_model.dart';
import 'package:pam_punk_studio_updater/updater_view.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

// Client sizes inside the native 560 × 500 and 464 × 420 Windows frames.
const _defaultSize = Size(544, 461);
const _minimumSize = Size(448, 381);
const _installed = AppVersion(1, 5, 3, 15);
const _release = Release(
  version: AppVersion(1, 5, 4),
  size: 66750985,
  notes: '''
### TikTok captions

- Search for emoji by name or browse categories offline.
- Find your eight most recent picks at the top of the picker.

### A new look for Studio

- Hover over Pam in the title bar to see her blink.
- Drag Pam or the Studio name to move the window.
''',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader(Themes.fontFamily);
    for (final style in [
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'BoldItalic',
    ]) {
      fonts.addFont(
        rootBundle.load(
          'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-$style.ttf',
        ),
      );
    }
    await fonts.load();
  });

  testWidgets('the compact release view keeps install visible while scrolling', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    var install = 0;
    await tester.pumpWidget(
      _app(
        UpdateState(
          phase: UpdatePhase.available,
          installedVersion: _installed,
          release: Release(
            version: _release.version,
            size: _release.size,
            notes:
                '- [x] Windows update\n- [ ] Keep covers\n\n${_release.notes * 5}',
          ),
        ),
        onAction: () => install++,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(StudioWordmark), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
    expect(
      tester
          .widgetList<PunkIcon>(find.byType(PunkIcon))
          .map((icon) => icon.glyph),
      containsAll([
        PunkGlyph.pamUpdater,
        PunkGlyph.releaseNotes,
        PunkGlyph.package,
        PunkGlyph.checkbox,
        PunkGlyph.checkboxChecked,
      ]),
    );
    expect(find.text('1.5.3+15'), findsOneWidget);
    expect(find.text('1.5.4'), findsOneWidget);
    expect(find.text('63.7 MB'), findsOneWidget);
    expect(find.text('Windows update', findRichText: true), findsOneWidget);
    expect(
      find.textContaining('Finish any exports before installing'),
      findsOneWidget,
    );
    final action = find.text('Install update');
    final position = tester.getCenter(action);
    expect(find.byType(PunkScrollView), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -220),
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(action), position);
    await tester.tap(action);
    expect(install, 1);
  });

  testWidgets('only cancel is available as download progress changes', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    final progress = ValueNotifier(const DownloadProgress());
    addTearDown(progress.dispose);
    var cancelled = 0;
    await tester.pumpWidget(
      _app(
        const UpdateState(
          phase: UpdatePhase.downloading,
          installedVersion: _installed,
          release: _release,
        ),
        download: progress,
        onAction: () => fail('Install must stay disabled during download'),
        onCancel: () => cancelled++,
      ),
    );
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );
    progress.value = const DownloadProgress(received: 4194304, total: 8388608);
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    expect(
      tester.widget<PunkProgressBar>(find.byType(PunkProgressBar)).value,
      .5,
    );
    expect(find.text('4.0 / 8.0 MB'), findsOneWidget);
    expect(find.byType(CustomButton), findsOneWidget);
    await tester.tap(find.text('Cancel download'));
    expect(cancelled, 1);
    await tester.pumpWidget(
      _app(
        const UpdateState(
          phase: UpdatePhase.error,
          error: UpdateIssue.cancelled,
          release: _release,
          installedVersion: _installed,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Update cancelled'), findsOneWidget);
    expect(find.text('Update failed'), findsNothing);
  });

  testWidgets('all phases fit the minimum window with normal and large text', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    for (final scale in [1.0, 1.15, 1.5, 2.0]) {
      for (final phase in UpdatePhase.values) {
        final noRelease =
            phase == UpdatePhase.checking || phase == UpdatePhase.recovering;
        await tester.pumpWidget(
          _app(
            UpdateState(
              phase: phase,
              installedVersion: noRelease ? null : _installed,
              release: noRelease ? null : _release,
              error: phase == UpdatePhase.error
                  ? UpdateIssue.invalidInstallation
                  : null,
            ),
            textScale: scale,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$phase at $scale');
        if (find.byType(CustomButton).evaluate().isNotEmpty) {
          expect(find.byType(CustomButton).hitTestable(), findsOneWidget);
        }
      }
    }
  });

  testWidgets('long build numbers and empty notes fit the minimum window', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    for (final scale in [1.0, 1.1, 1.25, 2.0]) {
      await tester.pumpWidget(
        _app(
          const UpdateState(
            phase: UpdatePhase.available,
            installedVersion: AppVersion(65535, 65535, 65535, 65535),
            release: Release(
              version: AppVersion(55555, 55555, 55555, 55555),
              size: 123456789,
              notes: '',
            ),
          ),
          textScale: scale,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Text scale $scale');
      expect(find.text('No release notes available.'), findsOneWidget);
      expect(find.byType(CustomButton).hitTestable(), findsOneWidget);
    }
  });

  testWidgets('reinstall and downgrade identify the selected build', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    for (final (version, action) in [
      (const AppVersion(1, 5, 4, 16), 'Reinstall this version'),
      (const AppVersion(1, 5, 5), 'Install 1.5.4'),
    ]) {
      await tester.pumpWidget(
        _app(
          UpdateState(
            phase: UpdatePhase.available,
            installedVersion: version,
            release: _release,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(action).hitTestable(), findsOneWidget);
    }
  });

  testWidgets('a failed check offers retry without an empty release panel', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    var retries = 0;
    await tester.pumpWidget(
      _app(
        const UpdateState(phase: UpdatePhase.error, error: UpdateIssue.network),
        onAction: () => retries++,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("What's new"), findsNothing);
    await tester.tap(find.text('Try again'));
    expect(retries, 1);
  });

  testWidgets('rejected ZIP paths are readable and fit the error footer', (
    tester,
  ) async {
    _resize(tester, _minimumSize);
    for (final path in ['data/../bad.dll', 'data/\n\u202e${'x' * 512}.dll']) {
      await tester.pumpWidget(
        _app(
          UpdateState(
            phase: UpdatePhase.error,
            error: UpdateIssue.unsafePath,
            rejectedPath: path,
            release: _release,
            installedVersion: _installed,
          ),
          textScale: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('data/'), findsOneWidget);
      expect(find.textContaining('\u202e'), findsNothing);
      expect(find.textContaining('Release.zip'), findsOneWidget);
      expect(find.text('Try again').hitTestable(), findsOneWidget);
    }
  });

  testWidgets('preview updater states in both Studio themes', (tester) async {
    _resize(tester, _defaultSize);
    final progress = ValueNotifier(
      const DownloadProgress(received: 41385611, total: 66750985),
    );
    addTearDown(progress.dispose);
    for (final (name, phase, light, size) in [
      ('updater', UpdatePhase.available, false, _defaultSize),
      ('updater-light', UpdatePhase.available, true, _defaultSize),
      ('updater-download', UpdatePhase.downloading, false, _defaultSize),
      ('updater-done', UpdatePhase.done, true, _defaultSize),
      ('updater-error', UpdatePhase.error, false, _defaultSize),
      ('updater-compact', UpdatePhase.available, false, _minimumSize),
    ]) {
      tester.view.physicalSize = size;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        _app(
          UpdateState(
            phase: phase,
            installedVersion: phase == UpdatePhase.done
                ? const AppVersion(1, 5, 4, 16)
                : _installed,
            release: phase == UpdatePhase.error ? null : _release,
            error: phase == UpdatePhase.error ? UpdateIssue.network : null,
          ),
          download: progress,
          light: light,
          boundary: boundary,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final preview = File('build/previews/$name.png');
          await preview.parent.create(recursive: true);
          await preview.writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
  });
}

void _resize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(
  UpdateState state, {
  GlobalKey? boundary,
  ValueListenable<DownloadProgress>? download,
  VoidCallback? onAction,
  VoidCallback? onCancel,
  bool light = false,
  double textScale = 1,
}) => MaterialApp(
  localizationsDelegates: const [
    UpdaterLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: UpdaterLocalizations.supportedLocales,
  theme: light ? Themes.light : Themes.dark,
  home: RepaintBoundary(
    key: boundary,
    child: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: UpdaterView(
          state: UpdatePresentation.fromState(
            state,
            UpdaterLocalizations.of(context),
          ),
          download: download,
          onAction: onAction ?? () {},
          onCancel: onCancel ?? () {},
        ),
      ),
    ),
  ),
);
