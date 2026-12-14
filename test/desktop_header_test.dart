import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/pam_punk_studio_app.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/trim_range_wordmark.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('the title bar cycles system, light and dark themes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 420);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final settings = AppSettings.inMemory();
    const content = SizedBox.expand(key: ValueKey('content'));
    await tester.pumpWidget(
      PamPunkStudioApp(settings: settings, customFrame: true, home: content),
    );
    await tester.pumpAndSettle();

    Brightness brightness() =>
        Theme.of(tester.element(find.byWidget(content))).brightness;
    final system = find.byTooltip('System theme · Switch to light');
    final light = find.byTooltip('Light theme · Switch to dark');
    final dark = find.byTooltip('Dark theme · Use system setting');
    expect(brightness(), Brightness.dark);
    expect(findPunkGlyph(PunkGlyph.themeSystem), findsOneWidget);
    expect(
      tester.getRect(system).right,
      lessThanOrEqualTo(tester.getRect(find.byTooltip('Minimize')).left),
    );

    await tester.tap(system);
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);
    expect(findPunkGlyph(PunkGlyph.themeLight), findsOneWidget);

    await tester.tap(light);
    await tester.pumpAndSettle();
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
    expect(findPunkGlyph(PunkGlyph.themeDark), findsOneWidget);

    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(system, findsOneWidget);
    expect(settings.themeMode.value, ThemeMode.system);
    expect(brightness(), Brightness.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
  });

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
      final pam = tester.getRect(findPunkGlyph(PunkGlyph.pam));
      expect(pam.size, const Size.square(30));
      expect(pam.right, lessThan(tester.getTopLeft(wordmark).dx));
      expect(pam.center.dy, tester.getCenter(wordmark).dy);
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

  testWidgets('Pam blinks once per hover and lets window drags through', (
    tester,
  ) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    var dragged = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'startDragging') dragged = true;
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      PamPunkStudioApp(
        settings: AppSettings.inMemory(),
        customFrame: true,
        home: const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    final pam = findPunkGlyph(PunkGlyph.pam);
    final target = tester.getCenter(pam);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    const outside = Offset(0, 100);
    await mouse.addPointer(location: outside);

    void expectEyes({required bool closed}) {
      bool eye(Symbol method, List<dynamic> args) {
        if (method != #drawPath) return false;
        final paint = args[1] as Paint;
        if (paint.color.toARGB32() != 0xFF121027 ||
            paint.style != PaintingStyle.fill) {
          return false;
        }
        final bounds = (args[0] as Path).getBounds();
        if (bounds.top > 150) return false;
        return closed ? bounds.height < 30 : bounds.height > 60;
      }

      expect(
        pam,
        paints
          ..something(eye)
          ..something(eye),
      );
    }

    Future<void> hover(Offset point) async {
      await mouse.moveTo(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
    }

    expectEyes(closed: false);
    await hover(target);
    expectEyes(closed: true);
    await tester.pump(const Duration(milliseconds: 210));
    expectEyes(closed: false);
    await hover(target + const Offset(2, 0));
    expectEyes(closed: false);
    await mouse.moveTo(outside);
    await hover(target);
    expectEyes(closed: true);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expectEyes(closed: false);
    await mouse.moveTo(outside);
    await hover(target);
    expectEyes(closed: false);

    await mouse.down(target);
    await mouse.moveBy(const Offset(0, 50));
    await mouse.up();
    await tester.pump(kDoubleTapMinTime);
    expect(dragged, isTrue);
    await mouse.removePointer();
  });

  testWidgets(
    'the wordmark brackets collide once per hover and respect reduced motion',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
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
      final range = tester.getSize(trimRange);
      final scheme = Themes.dark.colorScheme;
      final hoverTarget = tester.getCenter(wordmark);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(0, 100));

      (Rect, Rect) bracketBounds() {
        final bounds = <Rect>[];
        bool recordBracket(Symbol method, List<dynamic> arguments) {
          if (method != #drawPath ||
              (arguments[1] as Paint).style != PaintingStyle.stroke) {
            return false;
          }
          bounds.add((arguments[0] as Path).getBounds());
          return true;
        }

        expect(
          trimRange,
          paints
            ..something(recordBracket)
            ..something(recordBracket),
        );
        return (bounds[0], bounds[1]);
      }

      Future<void> hoverWordmark() async {
        await mouse.moveTo(hoverTarget);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 170));
      }

      final idle = bracketBounds();
      await hoverWordmark();
      final (left, right) = bracketBounds();
      expect(left.left, greaterThan(idle.$1.left));
      expect(right.right, lessThan(idle.$2.right));
      expect(left.left + right.right, closeTo(range.width, 0.01));
      expect(left.right, lessThan(right.left));

      await tester.pump(const Duration(milliseconds: 54));
      final (leftAtImpact, rightAtImpact) = bracketBounds();
      expect(leftAtImpact.right, closeTo(range.width / 2, 0.01));
      expect(rightAtImpact.left, closeTo(range.width / 2, 0.01));
      expect(leftAtImpact.height, lessThan(left.height));
      expect(rightAtImpact.height, leftAtImpact.height);
      expect(
        trimRange,
        paints
          ..line(color: scheme.primary.withValues(alpha: 0.65))
          ..path(color: scheme.secondary)
          ..path(
            color: scheme.secondary,
            includes: [range.center(Offset.zero)],
          ),
      );

      await tester.pump(const Duration(milliseconds: 95));
      final (leftAfterImpact, rightAfterImpact) = bracketBounds();
      expect(leftAfterImpact.right, lessThan(rightAfterImpact.left));
      await tester.pumpAndSettle();
      expect(bracketBounds(), idle);
      await mouse.moveBy(const Offset(3, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(bracketBounds(), idle);

      await mouse.moveTo(const Offset(0, 100));
      await hoverWordmark();
      expect(bracketBounds(), (left, right));

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      expect(bracketBounds(), idle);
      await mouse.moveTo(const Offset(0, 100));
      await hoverWordmark();
      expect(bracketBounds(), idle);
      await mouse.removePointer();
    },
  );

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
