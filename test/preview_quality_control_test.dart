import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/preview_quality.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/preview_quality_control.dart';
import 'package:pam_punk_studio/src/editor/preview_resolution.dart';
import 'package:pam_punk_studio/src/editor/preview_speed_control.dart';

void main() {
  testWidgets('Auto reflects playback changes without saving a fixed preset', (
    tester,
  ) async {
    final changes = <PreviewQuality>[];
    await tester.pumpWidget(_app(onChanged: changes.add));
    expect(find.byTooltip('Preview quality'), findsOneWidget);
    expect(find.text('Auto 720p'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Auto 720p')),
      isSemantics(label: 'Preview quality', value: 'Auto 720p', isButton: true),
    );
    expect(
      tester.getSize(find.byType(PreviewQualityControl)).height,
      PreviewSpeedControl.heightFor(TextScaler.noScaling),
    );
    await tester.pumpWidget(_app(onChanged: changes.add, activeHeight: 1080));
    expect(find.text('Auto 1080p'), findsOneWidget);
    expect(changes, isEmpty);
    await tester.tap(find.text('Auto 1080p'));
    await tester.pumpAndSettle();
    expect(find.text('Preview quality'), findsOneWidget);
    expect(find.byType(MenuItemButton), findsNWidgets(6));
    for (final option in [
      'Performance · 960 px max long edge',
      'Balanced · 1280 px max long edge',
      'High · 1920 px max long edge',
      'Ultra · 2560 px max long edge',
      'Original',
    ]) {
      expect(find.text(option).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('High · 1920 px max long edge'));
    await tester.pumpAndSettle();
    expect(changes, [PreviewQuality.high]);
    await tester.pumpWidget(
      _app(onChanged: changes.add, quality: changes.single),
    );
    expect(find.text('1920 px max'), findsOneWidget);
    expect(find.text('Auto 1080p'), findsNothing);
  });

  testWidgets(
    'fixed playback sizes respect the recording shape and original pixels',
    (tester) async {
      for (final (source, expected) in [
        ((width: 3440, height: 1440), '1920 × 804'),
        ((width: 2160, height: 3840), '1080 × 1920'),
        ((width: 640, height: 480), '640 × 480'),
      ]) {
        await tester.pumpWidget(
          _app(quality: PreviewQuality.high, source: source, onChanged: (_) {}),
        );
        expect(find.text(expected), findsOneWidget);
        expect(
          tester.getSemantics(find.text(expected)),
          isSemantics(
            label: 'Preview quality',
            value: 'High · 1920 px max long edge · $expected',
            isButton: true,
          ),
        );
      }
    },
  );

  testWidgets(
    'the compact trigger keeps the effective value available in the menu',
    (tester) async {
      final changes = <PreviewQuality>[];
      await tester.pumpWidget(_app(onChanged: changes.add, compact: true));
      expect(find.text('Auto'), findsOneWidget);
      await tester.tap(find.text('Auto'));
      await tester.pumpAndSettle();
      expect(find.text('Auto 720p'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Auto 720p'), findsNothing);
      expect(changes, isEmpty);
    },
  );

  testWidgets('a disabled quality button cannot open the menu', (tester) async {
    await tester.pumpWidget(_app(quality: PreviewQuality.original));
    await tester.tap(find.text('Original'));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
  });
}

Widget _app({
  PreviewQuality quality = PreviewQuality.auto,
  ValueChanged<PreviewQuality>? onChanged,
  int activeHeight = 720,
  PreviewSize? source,
  bool compact = false,
}) => MaterialApp(
  theme: Themes.dark,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: Center(
      child: PreviewQualityControl(
        source: source,
        quality: quality,
        onChanged: onChanged,
        compact: compact,
        activeHeight: activeHeight,
        background: const Color(0xDC15132D),
        foreground: const Color(0xFFF5F4FF),
      ),
    ),
  ),
);
