import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/pam_punk_studio_app.dart';
import 'package:pam_punk_studio/src/app/ui/studio_wordmark.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';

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

  testWidgets('wide title bars offer direct access to each theme', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    final settings = AppSettings.inMemory();
    const content = SizedBox.expand(key: ValueKey('content'));
    await tester.pumpWidget(
      PamPunkStudioApp(settings: settings, home: content),
    );
    await tester.pumpAndSettle();

    for (final (label, mode, brightness) in [
      ('Dark', ThemeMode.dark, Brightness.dark),
      ('Light', ThemeMode.light, Brightness.light),
      ('System', ThemeMode.system, Brightness.dark),
    ]) {
      final option = find.text(label);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(settings.themeMode.value, mode);
      expect(
        Theme.of(tester.element(find.byWidget(content))).brightness,
        brightness,
      );
      expect(tester.getSemantics(option), isSemantics(isSelected: true));
    }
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
    final title = find.byType(StudioWordmark);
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

  testWidgets('the wordmark uses only text in both themes', (tester) async {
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

      final wordmark = find.byType(StudioWordmark);
      final pam = tester.getRect(findPunkGlyph(PunkGlyph.pam));
      expect(pam.size, const Size.square(30));
      expect(pam.right, lessThan(tester.getTopLeft(wordmark).dx));
      expect(pam.center.dy, tester.getCenter(wordmark).dy);
      expect(
        find.descendant(of: wordmark, matching: find.byType(CustomPaint)),
        findsNothing,
      );
      final name = tester.widget<Text>(find.text('PAM PUNK')).style!;
      final studio = tester.widget<Text>(find.text('STUDIO')).style!;
      expect(name.fontWeight, FontWeight.bold);
      expect(name.fontStyle, FontStyle.italic);
      expect(studio.fontStyle, isNot(FontStyle.italic));
      expect(studio.fontSize, lessThan(name.fontSize!));
      expect(studio.color, theme.textColorSecondary);
    }
  });

  testWidgets('only Pam blinks on hover and the whole title allows drags', (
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
    final title = tester.getCenter(find.byType(StudioWordmark));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    const outside = Offset(0, 100);
    await mouse.addPointer(location: outside);

    // Compare the mascot's own frames so the test is independent of its palette.
    final boundary = tester
        .element(pam)
        .findAncestorRenderObjectOfType<RenderRepaintBoundary>()!;
    Future<Uint8List?> frame() => tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        return (await image.toByteData())!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    });

    Future<void> hover(Offset point) async {
      await mouse.moveTo(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
    }

    final idle = (await frame())!;
    await hover(title);
    expect(await frame(), idle);
    await hover(target);
    final blink = (await frame())!;
    expect(blink, isNot(equals(idle)));
    await tester.pump(const Duration(milliseconds: 210));
    expect(await frame(), idle);
    await hover(target + const Offset(2, 0));
    expect(await frame(), idle);
    await mouse.moveTo(outside);
    await hover(target);
    expect(await frame(), blink);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expect(await frame(), idle);
    await mouse.moveTo(outside);
    await hover(target);
    expect(await frame(), idle);

    const filename = 'A recording with a long name that gets truncated.mp4';
    var done = false;
    final header = tester.element(find.byType(DesktopHeader));
    DesktopFrame.editorOf(header)!((
      filename: filename,
      onDone: () => done = true,
    ));
    await tester.pumpAndSettle();
    final clipTitle = tester.getCenter(find.text(filename));
    await hover(clipTitle);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip(filename), findsNothing);
    expect(find.bySemanticsLabel(filename), findsOneWidget);

    for (final start in [target, title, clipTitle]) {
      dragged = false;
      await mouse.down(start);
      await mouse.moveBy(const Offset(0, 50));
      await mouse.up();
      await tester.pump(kDoubleTapMinTime);
      expect(dragged, isTrue);
    }
    await mouse.removePointer();
    expect(done, isFalse);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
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
    final title = find.byType(StudioWordmark);
    final minimize = find.byTooltip('Minimize');

    void expectTrailingExportFolder() {
      final toolbar = tester.getRect(find.byType(DesktopHeader));
      final export = tester.getRect(exportFolder);

      expect(toolbar.height, 42);
      expect(export.height, 30);
      expect(tester.getCenter(title).dx, lessThan(toolbar.center.dx));
      expect(export.left, greaterThan(toolbar.center.dx));
      expect(export.right, lessThan(tester.getTopLeft(minimize).dx));
      expect(export.center.dy, tester.getCenter(title).dy);
    }

    expectTrailingExportFolder();
    expect(exportLabel, findsOneWidget);
    expect(findPunkGlyph(PunkGlyph.folderOpen), findsOneWidget);
    final exportSurface = find.descendant(
      of: exportFolder,
      matching: find.byType(PunkSurface),
    );
    bool hovered() => tester.widget<PunkSurface>(exportSurface).hovered;
    expect(hovered(), isFalse);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(exportFolder));
    await tester.pumpAndSettle();
    expect(hovered(), isTrue);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(hovered(), isFalse);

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
