import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_panel.dart';
import 'package:pam_punk_studio/src/export/export_plan_summary.dart';
import 'package:pam_punk_studio/src/export/export_speed_toggle.dart';

const _plan = ExportPlan(
  width: 1920,
  height: 1080,
  frameRate: 60,
  videoBitRate: 7448000,
  audioBitRate: 128000,
  encoder: HevcEncoder.nvenc,
);

void main() {
  testWidgets('recovery explicitly offers local export without layers', (
    tester,
  ) async {
    var exports = 0;
    for (final width in [320.0, 420.0, 680.0]) {
      await tester.pumpWidget(
        _app(
          width,
          ExportPanel(
            plan: _plan,
            speed: ExportSpeed.quality,
            onSpeedChanged: null,
            onExport: () => exports++,
            withoutLayers: true,
          ),
        ),
      );
      expect(find.text('Export clip'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Export without layers'));
    }
    expect(exports, 3);
  });

  testWidgets('the summary, speed toggle, and export button share a row', (
    tester,
  ) async {
    for (final (width, labelled) in [
      (1000.0, true),
      (ExportPanel.labelledToggleWidth + 28, true),
      (ExportPanel.labelledToggleWidth + 27, false),
      (452.0, false),
    ]) {
      var exports = 0;
      await tester.pumpWidget(
        _app(
          width,
          ExportPanel(
            plan: _plan,
            speed: ExportSpeed.fast,
            onSpeedChanged: (_) {},
            onExport: () => exports++,
          ),
        ),
      );

      expect(tester.takeException(), isNull, reason: 'width $width');
      final summary = tester.getRect(find.byType(ExportPlanSummary));
      final toggle = tester.getRect(find.byType(ExportSpeedToggle));
      final button = tester.getRect(find.text('Export clip'));
      expect(summary.right, lessThanOrEqualTo(toggle.left));
      expect(toggle.right, lessThan(button.left));
      expect(toggle.center.dy, moreOrLessEquals(button.center.dy, epsilon: 1));
      expect(
        find.text('Fast'),
        labelled ? findsOneWidget : findsNothing,
        reason: 'width $width',
      );
      expect(find.textContaining('NVENC'), findsOneWidget);

      await tester.tap(find.text('Export clip'));
      expect(exports, 1);
    }
  });

  testWidgets('a selection over the size limit cannot be exported', (
    tester,
  ) async {
    var exports = 0;
    await tester.pumpWidget(
      _app(
        800,
        ExportPanel(
          plan: null,
          speed: ExportSpeed.quality,
          onSpeedChanged: (_) {},
          onExport: () => exports++,
        ),
      ),
    );

    expect(
      find.text('Shorten the selection to fit the 20 MB limit.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Export clip'));
    expect(exports, 0);
  });

  testWidgets('a phone clip over budget keeps the phone action disabled', (
    tester,
  ) async {
    var exports = 0;
    await tester.pumpWidget(
      _app(
        320,
        ExportPanel(
          profile: ExportProfile.phone,
          plan: null,
          speed: ExportSpeed.quality,
          onSpeedChanged: (_) {},
          onExport: () => exports++,
        ),
      ),
    );
    expect(
      find.text('Shorten the clip to fit the 48 MiB phone limit.'),
      findsOneWidget,
    );
    expect(find.textContaining('20 MB'), findsNothing);
    expect(find.textContaining('QR code'), findsNothing);
    await tester.tap(find.text('Export and send'));
    expect(exports, 0);
  });

  testWidgets('the reason GPU encoding is unavailable stays visible', (
    tester,
  ) async {
    const reason = 'No supported GPU encoder was found. Exports use the CPU.';
    await tester.pumpWidget(
      _app(
        800,
        ExportPanel(
          plan: _plan.withEncoder(HevcEncoder.x265),
          speed: ExportSpeed.quality,
          fastUnavailableReason: reason,
          onSpeedChanged: (_) {},
          onExport: () {},
        ),
      ),
    );

    expect(find.text(reason), findsOneWidget);
    expect(
      tester.getRect(find.text(reason)).top,
      greaterThan(tester.getRect(find.byType(ExportPlanSummary)).bottom),
    );
  });

  testWidgets('a pending GPU check shows a neutral encoder and waits', (
    tester,
  ) async {
    var exports = 0;
    await tester.pumpWidget(
      _app(
        800,
        ExportPanel(
          plan: _plan,
          speed: ExportSpeed.fast,
          encoderLabel: 'GPU',
          starting: true,
          onSpeedChanged: (_) {},
          onExport: () => exports++,
        ),
      ),
    );

    expect(find.textContaining('GPU · 7.45 Mb/s target'), findsOneWidget);
    expect(find.textContaining('NVENC'), findsNothing);
    await tester.tap(find.byType(CustomButton));
    expect(exports, 0);
  });

  testWidgets('wide panels keep labels with large text', (tester) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: _app(
          ExportPanel.labelledToggleWidth * 1.5 + 28,
          ExportPanel(
            plan: _plan,
            speed: ExportSpeed.fast,
            onSpeedChanged: (_) {},
            onExport: () {},
          ),
        ),
      ),
    );

    expect(find.text('Fast'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the controls stay at the top when the summary wraps', (
    tester,
  ) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: _app(
          452,
          ExportPanel(
            plan: _plan,
            speed: ExportSpeed.fast,
            onSpeedChanged: (_) {},
            onExport: () {},
          ),
        ),
      ),
    );

    final summary = tester.getRect(find.byType(ExportPlanSummary));
    final button = tester.getRect(find.byType(CustomButton));
    final toggle = tester.getRect(find.byType(ExportSpeedToggle));
    expect(summary.height, greaterThan(button.height));
    expect(button.top, lessThan(summary.center.dy));
    expect(toggle.center.dy, moreOrLessEquals(button.center.dy, epsilon: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Space activates the focused control, not the editor', (
    tester,
  ) async {
    var exports = 0;
    var playbackToggles = 0;
    await tester.pumpWidget(
      _app(
        800,
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                playbackToggles++,
          },
          child: Focus(
            autofocus: true,
            child: ExportPanel(
              plan: _plan,
              speed: ExportSpeed.fast,
              onSpeedChanged: (_) {},
              onExport: () => exports++,
            ),
          ),
        ),
      ),
    );

    for (var press = 0; press < 3; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(exports, 1);
    expect(playbackToggles, 0);
  });
}

Widget _app(double width, Widget panel) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  theme: Themes.dark,
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, child: panel),
    ),
  ),
);
