import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/punk_text_field.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_workspace.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

class _MemoryStore extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}

void main() {
  late CaptionController controller;

  setUp(() async {
    controller = CaptionController(store: _MemoryStore());
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 12),
        hasAudio: true,
      ),
    );
  });
  tearDown(() => controller.dispose());

  EditingTimeline timeline(
    ValueChanged<EditorTool> onTool, {
    bool trimOpen = false,
    VoidCallback? onInspect,
  }) => EditingTimeline(
    controller: controller,
    onTool: onTool,
    trimOpen: trimOpen,
    onSelect: (layer) => controller.select(layer.id),
    onInspect: (_) => onInspect?.call(),
    onInspectGroup: () {},
    onSeek: (_) {},
    filmstrip: ClipTimeline(
      duration: controller.duration,
      position: Duration.zero,
      start: Duration.zero,
      end: controller.duration,
      enabled: true,
      thumbnails: const [],
      onStart: (_) {},
      onEnd: (_) {},
      onSeek: (_) {},
      onStep: (_, _) {},
      onPreviewStart: () {},
      onPreviewEnd: () {},
    ),
  );

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(find.bySemanticsLabel('Add layer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, label));
    await tester.pumpAndSettle();
  }

  testWidgets('Escape cancels a pending crop before leaving the workspace', (
    tester,
  ) async {
    var cropping = true;
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => EditingWorkspace(
              filename: 'clip.mp4',
              controller: controller,
              enabled: true,
              tool: null,
              inspecting: false,
              preview: const SizedBox.expand(),
              previewAspectRatio: 16 / 9,
              timeline: timeline((_) {}),
              palette: null,
              onDismiss: () {},
              onCancelCrop: cropping
                  ? () => update(() => cropping = false)
                  : null,
              onDone: () => done = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.beginGesture();
    controller.setFraming(
      start: const Duration(milliseconds: 100),
      end: controller.duration,
      crop: null,
    );
    expect(controller.gestureActive, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.gestureActive, isFalse);
    expect(controller.framing.start, Duration.zero);
    expect(cropping, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(cropping, isFalse);
    expect(done, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });

  testWidgets('the title bar keeps Done clear of dialogs in a small window', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 420);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (_, child) => DesktopFrame(
          customFrame: true,
          onOpenExports: () {},
          onThemeModeChanged: (_) {},
          child: child!,
        ),
        home: Scaffold(
          body: EditingWorkspace(
            filename: 'A long video name that does not fit this window.mp4',
            controller: controller,
            enabled: true,
            tool: null,
            inspecting: false,
            preview: const SizedBox.expand(),
            previewAspectRatio: 16 / 9,
            timeline: timeline((_) {}),
            palette: null,
            onDismiss: () {},
            onDone: () => done = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final workspace = tester.element(find.byType(EditingWorkspace));
    showDialog<void>(
      context: workspace,
      builder: (_) => const AlertDialog(title: Text('Group layers')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(done, isFalse);
    expect(find.text('Group layers'), findsOneWidget);
    Navigator.of(workspace).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    expect(done, isTrue);
  });

  testWidgets('layer undo and redo work with Cyrillic and Latin layouts', (
    tester,
  ) async {
    controller.add(
      text: 'Title',
      start: Duration.zero,
      end: controller.duration,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: EditingWorkspace(
            filename: 'clip.mp4',
            controller: controller,
            enabled: true,
            tool: null,
            inspecting: false,
            preview: const SizedBox.expand(),
            previewAspectRatio: 16 / 9,
            timeline: const TextField(),
            palette: null,
            onDismiss: () {},
            onDone: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The web key simulator accepts arbitrary Unicode logical keys.
    Future<bool> cyrillicKey(int code, PhysicalKeyboardKey physical) =>
        tester.sendKeyEvent(
          LogicalKeyboardKey(code),
          physicalKey: physical,
          platform: 'web',
        );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await cyrillicKey(0x044f, PhysicalKeyboardKey.keyZ);
    expect(controller.layers, isEmpty);
    await cyrillicKey(0x043d, PhysicalKeyboardKey.keyY);
    expect(controller.layers.single.text, 'Title');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    expect(controller.layers, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(controller.layers.single.text, 'Title');

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await cyrillicKey(0x044f, PhysicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(controller.layers.single.text, 'Title');
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'repeated text insertion selects the new placeholder and returns keyboard focus on Escape',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final textFocus = FocusNode();
      addTearDown(textFocus.dispose);
      var editing = false;
      var writing = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (_, child) => DesktopFrame(
            customFrame: false,
            onOpenExports: () {},
            child: child!,
          ),
          home: Scaffold(
            body: Focus(
              autofocus: true,
              child: StatefulBuilder(
                builder: (context, update) {
                  if (!editing) {
                    return GestureDetector(
                      onTap: () => update(() => editing = true),
                      child: const Text('Edit video'),
                    );
                  }
                  void add() {
                    controller.add(
                      text: 'Your text',
                      start: const Duration(seconds: 4),
                      end: const Duration(seconds: 6),
                    );
                    update(() => writing = true);
                  }

                  void dismiss() {
                    textFocus.unfocus();
                    update(() => writing = false);
                  }

                  return EditingWorkspace(
                    filename: 'clip.mp4',
                    controller: controller,
                    enabled: true,
                    tool: writing ? EditorTool.text : null,
                    inspecting: writing,
                    preview: const SizedBox.expand(key: ValueKey('preview')),
                    previewAspectRatio: 16 / 9,
                    timeline: timeline((_) => add()),
                    palette: writing
                        ? CaptionDrawer(
                            key: ValueKey(controller.selected!.id),
                            controller: controller,
                            mode: LayerToolMode.inspect,
                            textFocus: textFocus,
                            autofocus: true,
                            onClose: dismiss,
                            onAdd: add,
                            onSelect: (_) {},
                            onPreview: () {},
                          )
                        : null,
                    onDismiss: dismiss,
                    onDone: () => update(() => editing = false),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit video'));
      await tester.pumpAndSettle();
      final header = tester.getRect(find.byType(DesktopHeader));
      expect(find.bySemanticsLabel('Pam Punk Studio'), findsOneWidget);
      expect(find.bySemanticsLabel('clip.mp4'), findsOneWidget);
      expect(header.contains(tester.getCenter(find.text('Done'))), isTrue);
      expect(
        tester.getCenter(find.text('Done')).dx,
        greaterThan(header.right - 100),
      );
      expect(find.text('Export'), findsNothing);
      expect(find.text('Export folder'), findsNothing);
      expect(find.text('Text'), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('preview'))).dy,
        lessThanOrEqualTo(header.bottom + 8),
      );
      for (final line in ['First caption', 'Final round']) {
        await choose(tester, 'Text');
        final field = find.descendant(
          of: find.byType(PunkTextField),
          matching: find.byType(TextField),
        );
        expect(textFocus.hasFocus, isTrue, reason: 'Inserting $line');
        final content = tester.widget<TextField>(field).controller!;
        expect(content.selection.textInside(content.text), 'Your text');
        await tester.enterText(field, line);
        await tester.pumpAndSettle();
      }
      expect(controller.layers.map((l) => l.text), [
        'First caption',
        'Final round',
      ]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PunkTextField), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Edit video'), findsOneWidget);
      await tester.tap(find.text('Edit video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Edit video'), findsOneWidget);
      expect(find.text('Export folder'), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets(
    'adding layers keeps the filmstrip fixed and the group selection follows undo',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 378);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: SizedBox(height: 204, child: timeline((_) {}))),
        ),
      );
      final filmstrip = find.byType(ClipTimeline);
      final original = tester.getRect(filmstrip);
      for (final text in ['First', 'Second']) {
        controller.add(
          text: text,
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 3),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(PunkCheckbox).first);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Create group'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, hasLength(2));
      expect(tester.getRect(filmstrip), original);
      controller.undo();
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, isEmpty);
      expect(find.byTooltip('Create group'), findsNothing);
      expect(tester.getRect(filmstrip), original);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets('precise trim stays reachable above a short timeline', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 378);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    EditorTool? tool;
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => EditingWorkspace(
              filename: 'clip.mp4',
              controller: controller,
              enabled: true,
              tool: tool,
              inspecting: false,
              previewAspectRatio: 16 / 9,
              preview: const SizedBox.expand(),
              timeline: timeline(
                (next) => update(() => tool = tool == next ? null : next),
                trimOpen: tool == EditorTool.trim,
              ),
              palette: tool == null
                  ? null
                  : const SizedBox(
                      height: 180,
                      child: Center(
                        child: TrimControls(
                          onSetStart: null,
                          onSetEnd: null,
                          onReset: null,
                        ),
                      ),
                    ),
              onDismiss: () => update(() => tool = null),
              onDone: () =>
                  fail('Closing precise trim should keep the editor open'),
            ),
          ),
        ),
      ),
    );
    final toggle = find.byTooltip('Precise trim');
    expect(find.byType(TrimControls), findsNothing);
    for (final dismiss in [toggle, find.byTooltip('Close')]) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('Precise trim'), findsOneWidget);
      expect(find.byType(TrimControls), findsOneWidget);
      expect(toggle.hitTestable(), findsOneWidget);
      await tester.tap(dismiss);
      await tester.pumpAndSettle();
      expect(find.byType(TrimControls), findsNothing);
    }
  });

  testWidgets(
    'the sticker inspector highlights Close only on hover or keyboard focus',
    (tester) async {
      controller.add(
        text: 'GG!',
        stickerId: 'gg',
        start: Duration.zero,
        end: const Duration(seconds: 2),
      );
      var open = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => EditingWorkspace(
                filename: 'clip.mp4',
                controller: controller,
                enabled: true,
                tool: open ? EditorTool.stickers : null,
                inspecting: open,
                previewAspectRatio: 16 / 9,
                preview: const SizedBox.expand(),
                timeline: timeline(
                  (_) {},
                  onInspect: () => update(() => open = true),
                ),
                palette: CaptionDrawer(
                  controller: controller,
                  stickers: true,
                  mode: LayerToolMode.inspect,
                  onClose: () {},
                  onAdd: () {},
                  onSelect: (_) {},
                  onPreview: () {},
                ),
                onDismiss: () => update(() => open = false),
                onDone: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mouse = await tester.startGesture(
        tester.getCenter(find.byTooltip('Edit layer · GG!')),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('Sticker start'), findsOneWidget);

      final close = find.byTooltip('Close');
      final surface = find.descendant(
        of: close,
        matching: find.byType(Material),
      );
      expect(surface, findsOneWidget);
      expect(tester.getSemantics(close), isSemantics(isFocused: false));
      expect(surface, isNot(paints..rrect()));

      await mouse.moveTo(tester.getCenter(close));
      await tester.pumpAndSettle();
      expect(surface, paints..rrect());
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(surface, isNot(paints..rrect()));

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(surface, paints..rrect());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'tools stay available while editing, Escape dismisses tools before leaving',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      EditorTool? tool;
      var done = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => EditingWorkspace(
                filename: 'clip.mp4',
                controller: controller,
                enabled: true,
                tool: tool,
                inspecting: false,
                previewAspectRatio: 9 / 16,
                preview: const Center(
                  child: AspectRatio(
                    key: ValueKey('portrait'),
                    aspectRatio: 9 / 16,
                  ),
                ),
                timeline: timeline((next) => update(() => tool = next)),
                palette: tool == null ? null : const Text('Library'),
                onDismiss: () => update(() => tool = null),
                onDone: () => done = true,
              ),
            ),
          ),
        ),
      );
      await choose(tester, 'Stickers');
      expect(tool, EditorTool.stickers);
      expect(find.text('Library'), findsOneWidget);
      final divider = find.byTooltip(
        'Drag to resize the timeline. Double-click to reset.',
      );
      final tracks = find.byType(EditingTimeline);
      final height = tester.getSize(tracks).height;
      final handle = find.byTooltip('Drag to move');
      final portrait = tester.getRect(find.byKey(const ValueKey('portrait')));
      expect(tester.getRect(handle).left, greaterThan(portrait.right));
      final start = tester.getCenter(handle);
      await tester.drag(handle, const Offset(-130, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(handle).dx, lessThan(start.dx - 90));
      expect(tester.getSize(tracks).height, height);
      // A fast mouse drag can arrive as a single movement between down and up.
      final mouse = await tester.startGesture(
        tester.getCenter(divider),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -86));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(tracks).height, closeTo(height + 86, 0.01));
      await tester.tap(divider);
      await tester.pump(const Duration(milliseconds: 90));
      await tester.tap(divider);
      await tester.pumpAndSettle();
      expect(tester.getSize(tracks).height, height);
      await choose(tester, 'Effects');
      expect(tool, EditorTool.effects);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsNothing);
      expect(done, isFalse);
      tester.view.physicalSize = const Size(480, 378);
      await tester.pumpAndSettle();
      await choose(tester, 'Text');
      expect(tool, EditorTool.text);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(done, isTrue);
    },
  );
}
