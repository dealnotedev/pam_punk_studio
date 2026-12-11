import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/trim_range_wordmark.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('window control glyphs follow native events', (tester) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return call.method == 'isMaximized' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) =>
            DesktopFrame(customFrame: true, child: child!),
        home: const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    final minimize = find.byTooltip('Minimize');
    final maximize = find.byTooltip('Maximize');
    final restore = find.byTooltip('Restore down');
    final close = find.byTooltip('Close');
    final title = find.byType(TrimRangeWordmark);
    expect(tester.getSize(find.byType(DesktopHeader)).height, 42);
    expect(title, findsOneWidget);
    expect(
      find.ancestor(of: title, matching: find.byType(Material)),
      findsOneWidget,
    );
    expect(
      DefaultTextStyle.of(tester.element(title)).style.decoration,
      isNot(TextDecoration.underline),
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^Pam Punk Studio$', caseSensitive: false)),
      findsOneWidget,
    );

    void expectIcon(Finder control, PunkGlyph icon) {
      expect(
        find.descendant(of: control, matching: findPunkGlyph(icon)),
        findsOneWidget,
      );
    }

    Future<void> sendWindowEvent(String event) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onEvent', {'eventName': event}),
        ),
        null,
      );
      await tester.pumpAndSettle();
    }

    expectIcon(minimize, PunkGlyph.minimize);
    expectIcon(maximize, PunkGlyph.maximize);
    expectIcon(close, PunkGlyph.close);
    expect(restore, findsNothing);
    expect(
      tester.semantics.simulatedAccessibilityTraversal(),
      containsAll([
        isSemantics(tooltip: 'Minimize', isButton: true, hasTapAction: true),
        isSemantics(tooltip: 'Maximize', isButton: true, hasTapAction: true),
        isSemantics(tooltip: 'Close', isButton: true, hasTapAction: true),
      ]),
    );

    await tester.tap(minimize);
    await tester.tap(maximize);
    await sendWindowEvent('maximize');
    expectIcon(restore, PunkGlyph.restore);
    expect(maximize, findsNothing);

    await tester.tap(restore);
    await sendWindowEvent('unmaximize');
    expectIcon(maximize, PunkGlyph.maximize);
    expect(restore, findsNothing);

    await tester.tap(close);
    expect(methods, [
      'isMaximized',
      'minimize',
      'maximize',
      'unmaximize',
      'close',
    ]);
  });

  testWidgets('the wordmark frames the name in both themes', (tester) async {
    for (final theme in [Themes.light, Themes.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              DesktopFrame(customFrame: false, child: child!),
          home: const SizedBox.expand(),
        ),
      );
      await tester.pumpAndSettle();

      final wordmark = find.byType(TrimRangeWordmark);
      final trimRange = find.descendant(
        of: wordmark,
        matching: find.byType(CustomPaint),
      );
      expect(trimRange, findsOneWidget);
      final range = tester.getRect(trimRange);
      final name = tester.getRect(find.text('PAM PUNK'));
      final studio = tester.getRect(find.text('STUDIO'));
      expect(range.left, lessThan(name.left));
      expect(range.right, greaterThan(name.right));
      expect(range.bottom, greaterThan(name.bottom));
      expect(studio.left, greaterThan(range.right));

      final scheme = theme.colorScheme;
      expect(
        trimRange,
        paints
          ..path(color: scheme.primary, style: PaintingStyle.stroke)
          ..line(color: scheme.primary.withValues(alpha: 0.65))
          ..path(color: scheme.secondary, style: PaintingStyle.fill),
      );
    }
  });

  testWidgets('the trailing export folder action works above a dialog', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'isMaximized' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var openRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => DesktopFrame(
          customFrame: true,
          onOpenExports: () => openRequests++,
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(title: Text('Exporting')),
              ),
              child: const Text('Open dialog'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final exportFolder = find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          widget.message == 'Open export folder in File Explorer',
    );
    final exportLabel = find.text('Export folder');
    final title = find.byType(TrimRangeWordmark);
    final minimize = find.byTooltip('Minimize');
    final separator = find.byType(VerticalDivider);

    void expectTrailingExportFolder() {
      final toolbar = tester.getRect(find.byType(DesktopHeader));
      final export = tester.getRect(exportFolder);
      final divider = tester.getRect(separator);
      expect(toolbar.height, 42);
      expect(export.height, 30);
      expect(tester.getCenter(title).dx, lessThan(toolbar.center.dx));
      expect(export.left, greaterThan(toolbar.center.dx));
      expect(export.right, lessThanOrEqualTo(divider.left));
      expect(divider.right, lessThanOrEqualTo(tester.getTopLeft(minimize).dx));
      expect(export.center.dy, tester.getCenter(title).dy);
    }

    expectTrailingExportFolder();
    expect(exportLabel, findsOneWidget);
    expect(findPunkGlyph(PunkGlyph.folderOpen), findsOneWidget);
    final exportSurface = find.descendant(
      of: exportFolder,
      matching: find.byType(Material),
    );
    final accent = Theme.of(tester.element(exportLabel)).colorScheme.primary;
    final hoverPaint = paints..rrect(color: accent.withAlpha(33));
    expect(
      tester.widget<Material>(exportSurface).type,
      MaterialType.transparency,
    );
    expect(exportSurface, isNot(hoverPaint));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(exportFolder));
    await tester.pumpAndSettle();
    expect(exportSurface, hoverPaint);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(exportSurface, isNot(hoverPaint));

    expect(
      tester.semantics.simulatedAccessibilityTraversal(),
      contains(
        isSemantics(label: 'Export folder', isButton: true, hasTapAction: true),
      ),
    );
    Focus.of(tester.element(exportLabel)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(openRequests, 1);

    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Exporting'), findsOneWidget);

    tester.view.physicalSize = const Size(480, 420);
    await tester.pumpAndSettle();
    expectTrailingExportFolder();
    expect(exportLabel, findsNothing);
    expect(
      tester.semantics.simulatedAccessibilityTraversal(),
      contains(
        isSemantics(
          tooltip: 'Open export folder in File Explorer',
          isButton: true,
          hasTapAction: true,
        ),
      ),
    );
    await tester.tap(exportFolder);
    expect(openRequests, 2);
    expect(find.text('Exporting'), findsOneWidget);
  });
}
