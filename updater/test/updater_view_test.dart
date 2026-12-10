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
import 'package:pam_punk_studio_updater/l10n/generated/updater_localizations.dart';
import 'package:pam_punk_studio_updater/update_view_model.dart';
import 'package:pam_punk_studio_updater/updater_theme.dart';
import 'package:pam_punk_studio_updater/updater_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (Platform.isWindows) {
      final font = File('${Platform.environment['WINDIR']}/Fonts/segoeui.ttf');
      for (final name in ['Roboto', 'Segoe UI']) {
        await (FontLoader(
          name,
        )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });

  testWidgets(
    'the Studio update screen shows release notes and install action',
    (tester) async {
      tester.view.physicalSize = const Size(720, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      var install = 0;
      final release = Release(
        version: const AppVersion(0, 2, 0),
        notes:
            '## Windows updater\n\nInstall new versions from Pam Punk Studio.\n\n'
            '- [x] Downloads include the Windows app and its bundled tools.\n'
            '- [ ] Existing highlight covers are kept across updates.',
        download: Uri.https('github.com', '/update.zip'),
        size: 48 * 1024 * 1024,
      );
      await tester.pumpWidget(
        _app(
          UpdateState(
            phase: UpdatePhase.available,
            installedVersion: const AppVersion(0, 1, 0, 1),
            release: release,
          ),
          boundary: boundary,
          onAction: () => install++,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('PAM PUNK STUDIO'), findsOneWidget);
      expect(find.text('Windows updater', findRichText: true), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
      expect(
        tester
            .widgetList<PunkIcon>(find.byType(PunkIcon))
            .map((icon) => icon.glyph),
        containsAll([PunkGlyph.checkbox, PunkGlyph.checkboxChecked]),
      );
      expect(
        find.textContaining('Finish any exports before installing'),
        findsOneWidget,
      );
      await tester.tap(find.text('Install update'));
      expect(install, 1);
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final preview = File('build/previews/updater.png');
        await preview.parent.create(recursive: true);
        await preview.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    },
  );

  testWidgets('download progress offers cancel and disables install', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(660, 610);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final progress = ValueNotifier(
      const DownloadProgress(received: 4194304, total: 8388608),
    );
    addTearDown(progress.dispose);
    var cancelled = 0;
    await tester.pumpWidget(
      _app(
        const UpdateState(
          phase: UpdatePhase.downloading,
          installedVersion: AppVersion(0, 1, 0),
        ),
        download: progress,
        onAction: () => fail('Install must stay disabled during download'),
        onCancel: () => cancelled++,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('50%'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel download'));
    expect(cancelled, 1);
  });
}

Widget _app(
  UpdateState state, {
  GlobalKey? boundary,
  ValueListenable<DownloadProgress>? download,
  required VoidCallback onAction,
  VoidCallback? onCancel,
}) => MaterialApp(
  localizationsDelegates: const [
    UpdaterLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: UpdaterLocalizations.supportedLocales,
  theme: updaterTheme(),
  home: RepaintBoundary(
    key: boundary,
    child: Builder(
      builder: (context) => UpdaterView(
        state: UpdatePresentation.fromState(
          state,
          UpdaterLocalizations.of(context),
        ),
        download: download,
        onAction: onAction,
        onCancel: onCancel ?? () {},
      ),
    ),
  ),
);
