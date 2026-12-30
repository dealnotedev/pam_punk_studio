import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;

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
import 'package:pam_punk_studio/src/editor/sounds/library_text_field.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

class _MemoryStore extends CaptionStore {
  /// The last project autosave wrote.
  CaptionProject? saved;

  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {
    saved = project;
  }
}

void main() {
  late CaptionController controller;
  late _MemoryStore store;

  setUp(() async {
    store = _MemoryStore();
    controller = CaptionController(store: store);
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

  testWidgets(
    'timeline grip supports keyboard resize, reset and drag feedback',
    (tester) async {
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
              timeline: timeline((_) {}),
              palette: null,
              onDismiss: () {},
              onDone: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final grip = find.byTooltip(
        'Drag to resize the timeline. Double-click to reset.',
      );
      final face = find.descendant(
        of: grip,
        matching: find.byType(PunkSurface),
      );
      double height() => tester.getSize(find.byType(EditingTimeline)).height;
      final initial = height();
      Focus.of(tester.element(grip)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(height(), initial + 16);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(height(), initial);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(height(), initial - 16);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(height(), initial);

      final mouse = await tester.startGesture(
        tester.getCenter(grip),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(tester.widget<PunkSurface>(face).depth, PunkDepth.pressed);
      await mouse.cancel();
      await tester.pumpAndSettle();
      expect(tester.widget<PunkSurface>(face).depth, PunkDepth.inset);
      expect(height(), initial);
    },
  );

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

  Future<void> showWorkspace(
    WidgetTester tester, {
    Widget? timelineOverride,
    Widget? palette,
    VoidCallback? onDone,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    EditorTool? tool = palette == null ? null : EditorTool.sounds;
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
              preview: const SizedBox.expand(),
              previewAspectRatio: 16 / 9,
              timeline: timelineOverride ?? timeline((_) {}),
              palette: tool == null ? null : palette,
              onDismiss: () => update(() => tool = null),
              onDone: onDone ?? () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Escape clears the checks, then the selection, then leaves the editor',
    (tester) async {
      for (final text in ['First', 'Second']) {
        controller.add(
          text: text,
          start: Duration.zero,
          end: const Duration(seconds: 2),
        );
      }
      var done = 0;
      await showWorkspace(tester, onDone: () => done++);
      controller.toggleChecked(controller.layers.first.id);
      await tester.pumpAndSettle();
      expect(controller.selected?.text, 'Second');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.checked, isEmpty);
      expect(controller.selected?.text, 'Second');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.selected, isNull);
      expect(done, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(done, 1);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets('Escape clears a library search before it closes the library', (
    tester,
  ) async {
    final query = TextEditingController();
    addTearDown(query.dispose);
    final searches = <String>[];
    await showWorkspace(
      tester,
      palette: LibraryTextField(
        label: 'Search sounds',
        controller: query,
        onChanged: searches.add,
      ),
    );
    await tester.enterText(find.byType(TextField), 'boom');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(query.text, isEmpty);
    expect(searches.last, isEmpty);
    expect(find.byType(LibraryTextField), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(LibraryTextField), findsNothing);
  });

  testWidgets(
    'Delete and Backspace remove the selection and Ctrl+D duplicates it',
    (tester) async {
      controller.add(
        text: 'GG',
        start: Duration.zero,
        end: const Duration(seconds: 2),
      );
      await showWorkspace(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(controller.layers.map((l) => l.text), ['GG', 'GG']);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(controller.layers, hasLength(1));
      expect(controller.selected, isNull);
      expect(find.text('Deleted GG'), findsOneWidget);
      controller.select(controller.layers.single.id);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(controller.layers, isEmpty);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(controller.layers.single.text, 'GG');
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('Ctrl+D adds nothing for a sound without room beside it', (
    tester,
  ) async {
    controller.addSound(
      id: 'bass',
      label: 'Bass',
      start: const Duration(seconds: 3),
      end: const Duration(seconds: 10),
      duration: const Duration(seconds: 7),
      outputTime: true,
    );
    await showWorkspace(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.layers, hasLength(1));
    // The shortcut gives the reason the disabled button and menu item give.
    expect(
      find.text('No room for a copy next to it in the video'),
      findsOneWidget,
    );
  });

  testWidgets('Ctrl+D and the menu agree that a group has no room', (
    tester,
  ) async {
    const reason = 'No room for a copy next to it in the video';
    controller.add(
      text: 'GG',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 10),
      outputTime: true,
    );
    final title = controller.selected!.id;
    controller.addSound(
      id: 'bass',
      label: 'Bass',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 10),
      duration: const Duration(seconds: 8),
      outputTime: true,
    );
    expect(
      controller.groupLayers({title, controller.selected!.id}, 'Big'),
      isTrue,
    );
    controller.selectGroup(title);
    await showWorkspace(tester);
    expect(controller.canDuplicateGroup, isFalse);
    await tester.tap(
      find.bySemanticsLabel('Move group · Big'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final item = find.widgetWithText(MenuItemButton, 'Duplicate group');
    expect(tester.widget<MenuItemButton>(item).onPressed, isNull);
    final tips = find.ancestor(of: item, matching: find.byType(Tooltip));
    expect(tester.widgetList<Tooltip>(tips).map((tip) => tip.message), [
      reason,
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(reason), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.layers, hasLength(2));
    expect(find.text(reason), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the layer menu closes on a click in the timeline and keeps '
      'Delete to itself', (tester) async {
    for (final (text, start) in [('Intro', 0), ('Outro', 6)]) {
      controller.add(
        text: text,
        start: Duration(seconds: start),
        end: Duration(seconds: start + 3),
      );
    }
    controller.select(null);
    await showWorkspace(tester);
    await tester.tap(
      find.bySemanticsLabel('Move text interval · Intro'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final delete = find.widgetWithText(MenuItemButton, 'Delete layer');
    expect(delete, findsOneWidget);
    expect(controller.selected?.text, 'Intro');
    // The first item has the keyboard. Delete never acts behind the menu.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(controller.layers, hasLength(2));
    expect(delete, findsOneWidget);
    // A click on another bar closes the menu.
    await tester.tap(
      find.bySemanticsLabel('Move text interval · Outro'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(delete, findsNothing);
    expect(controller.layers, hasLength(2));
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('Delete and Backspace keep editing text in a field', (
    tester,
  ) async {
    controller.add(
      text: 'GG',
      start: Duration.zero,
      end: const Duration(seconds: 2),
    );
    await showWorkspace(tester, timelineOverride: const TextField());
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.layers, hasLength(1));
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('Delete on a selected group asks before removing every member', (
    tester,
  ) async {
    for (final text in ['First', 'Second']) {
      controller.add(
        text: text,
        start: Duration.zero,
        end: const Duration(seconds: 2),
      );
    }
    expect(
      controller.groupLayers({
        for (final layer in controller.layers) layer.id,
      }, 'Combo'),
      isTrue,
    );
    controller.selectGroup(controller.layers.first.id);
    await showWorkspace(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text('Remove group and layers?'), findsOneWidget);
    expect(controller.layers, hasLength(2));
    await tester.tap(find.text('Remove all layers'));
    await tester.pumpAndSettle();
    expect(controller.layers, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'the timeline height and palette position survive reopening the editor',
    (tester) async {
      await showWorkspace(tester, palette: const Text('Library'));
      final tracks = find.byType(EditingTimeline);
      final height = tester.getSize(tracks).height;
      final handle = find.byTooltip('Drag to move');
      final divider = find.byTooltip(
        'Drag to resize the timeline. Double-click to reset.',
      );
      await tester.drag(divider, const Offset(0, -60));
      await tester.drag(handle, const Offset(-120, 40));
      await tester.pumpAndSettle();
      final resized = tester.getSize(tracks).height;
      final moved = tester.getCenter(handle);
      expect(resized, greaterThan(height + 40));
      await tester.pumpWidget(const SizedBox());
      await showWorkspace(tester, palette: const Text('Library'));
      expect(tester.getSize(tracks).height, resized);
      expect(tester.getCenter(handle), moved);
    },
  );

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
      // The next Escape clears the selection before leaving the editor.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.selected, isNull);
      expect(find.text('Edit video'), findsNothing);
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

  // The timeline names a group by its earliest member on the video. The
  // controller can stand for it with another member, for example after
  // Duplicate, Redo or the Fun panel's group menu. A drag of the group bar
  // must move the group and end its gesture whichever member that is.
  group('a group bar drag ends its gesture', () {
    const second = Duration(seconds: 1);

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    List<int> titles(List<String> texts) {
      final ids = <int>[];
      for (final text in texts) {
        controller.add(
          text: text,
          outputTime: true,
          start: second * 2,
          end: second * 4,
        );
        ids.add(controller.selected!.id);
      }
      return ids;
    }

    void makeGroup(List<int> ids) =>
        expect(controller.groupLayers({...ids}, 'Intro'), isTrue);

    // The copy is the bar further right.
    Offset bar(WidgetTester tester) {
      final bars = find.bySemanticsLabel('Move group · Intro');
      final centers = [
        for (var i = 0; i < bars.evaluate().length; i++)
          tester.getCenter(bars.at(i)),
      ]..sort((a, b) => a.dx.compareTo(b.dx));
      return centers.last;
    }

    Future<TestGesture> grab(WidgetTester tester) async {
      final drag = await tester.startGesture(
        bar(tester),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-60, 0));
      await tester.pump();
      return drag;
    }

    Future<void> dragCopy(WidgetTester tester) async {
      final drag = await grab(tester);
      await drag.up();
      // Leave the bar so its hover tooltip cannot consume the next Escape.
      await drag.removePointer();
      await tester.pumpAndSettle();
    }

    // The controller opened in setUp, outside the test's fake clock, so a
    // write that autosave starts after its delay finishes on the real loop.
    Future<void> autosave(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: 600));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }

    // Autosave runs and Delete asks about the group again.
    Future<void> expectReleased(
      WidgetTester tester, {
      required int group,
      required Duration before,
    }) async {
      expect(controller.gestureActive, isFalse);
      expect(controller.selected?.groupId, group);
      final start = controller.timelineGroupBounds!.start;
      expect(start, lessThan(before));
      controller.setSourceMuted(true);
      await autosave(tester);
      expect(store.saved?.sourceMuted, isTrue);
      expect(store.saved?.layers, controller.layers);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(find.text('Remove group and layers?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.timelineGroupBounds?.start, start);
    }

    testWidgets('after duplicating two titles that start together', (
      tester,
    ) async {
      final ids = titles(['First', 'Second']);
      makeGroup(ids);
      controller.selectGroup(ids.first);
      await showWorkspace(tester);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      expect(controller.layers, hasLength(4));
      final copy = controller.selected!.groupId!;
      final before = controller.timelineGroupBounds!.start;
      await dragCopy(tester);
      await expectReleased(tester, group: copy, before: before);
    });

    testWidgets('after duplicating a beep placed before its title', (
      tester,
    ) async {
      expect(
        controller.addSound(
          id: SoundSource.censorId,
          label: 'Censor beep',
          start: second * 2,
          end: second * 3,
          duration: second,
        ),
        isTrue,
      );
      final beep = controller.selected!.id;
      controller.add(
        text: 'Bleep',
        outputTime: true,
        start: second * 2,
        end: second * 3,
      );
      makeGroup([beep, controller.selected!.id]);
      controller.select(null);
      await showWorkspace(tester);
      await tester.tap(
        find.bySemanticsLabel('Move group · Intro'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await ctrl(tester, LogicalKeyboardKey.keyD);
      final copy = controller.selected!.groupId!;
      final before = controller.timelineGroupBounds!.start;
      await dragCopy(tester);
      // The focused group bar keeps the arrow keys after the drag.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      // A trim, as the precise trim drag sets it, keeps the copy together.
      controller.beginGesture();
      controller.setFraming(
        start: const Duration(milliseconds: 500),
        end: controller.duration,
        crop: null,
      );
      controller.endGesture();
      final members = [
        for (final layer in controller.layers)
          if (layer.groupId == copy) controller.timelineSpan(layer).start,
      ];
      expect(members, hasLength(2));
      expect(members.first, members.last);
      await expectReleased(tester, group: copy, before: before);
    });

    testWidgets('after the Fun panel selects the group by another member', (
      tester,
    ) async {
      final ids = titles(['First', 'Second']);
      makeGroup(ids);
      // The Fun panel's group menu picks the first layer in the list.
      controller.selectGroup(controller.layers.first.id);
      await showWorkspace(tester);
      final before = controller.timelineGroupBounds!.start;
      await dragCopy(tester);
      await expectReleased(
        tester,
        group: controller.layers.first.groupId!,
        before: before,
      );
    });

    testWidgets('after a speed edit puts the beep first on the video', (
      tester,
    ) async {
      expect(
        controller.addTime(
          timing: TimeEdit.defaults(TimeKind.speedUp),
          start: Duration.zero,
          end: second * 2,
        ),
        isTrue,
      );
      // The title starts first in the recording, the beep on the video.
      controller.add(
        text: 'Bleep',
        outputTime: true,
        start: const Duration(milliseconds: 4800),
        end: const Duration(milliseconds: 5800),
      );
      final title = controller.selected!.id;
      expect(
        controller.addSound(
          id: SoundSource.censorId,
          label: 'Censor beep',
          start: const Duration(milliseconds: 5500),
          end: second * 6,
          duration: const Duration(milliseconds: 500),
        ),
        isTrue,
      );
      final beep = controller.selected!.id;
      expect(
        controller.timelineSpan(controller.selected!).start,
        const Duration(milliseconds: 4500),
      );
      makeGroup([title, beep]);
      controller.selectGroup(title);
      await showWorkspace(tester);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      final copy = controller.selected!.groupId!;
      expect(copy, isNot(controller.layers.first.groupId));
      final before = controller.timelineGroupBounds!.start;
      await dragCopy(tester);
      await expectReleased(tester, group: copy, before: before);
    });

    testWidgets('after Redo brings back a duplicated group', (tester) async {
      final ids = titles(['First', 'Second']);
      makeGroup(ids);
      controller.select(null);
      await showWorkspace(tester);
      await tester.tap(
        find.bySemanticsLabel('Move group · Intro'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await ctrl(tester, LogicalKeyboardKey.keyD);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(controller.layers, hasLength(2));
      await ctrl(tester, LogicalKeyboardKey.keyY);
      expect(controller.layers, hasLength(4));
      final copy = controller.selected!.groupId!;
      final before = controller.timelineGroupBounds!.start;
      await dragCopy(tester);
      await expectReleased(tester, group: copy, before: before);
    });

    testWidgets('a cancelled pointer puts the copy back and ends the gesture', (
      tester,
    ) async {
      final ids = titles(['First', 'Second']);
      makeGroup(ids);
      controller.selectGroup(ids.first);
      await showWorkspace(tester);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      final layers = controller.layers;
      final drag = await grab(tester);
      expect(controller.layers, isNot(layers));
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(controller.gestureActive, isFalse);
      expect(controller.layers, layers);
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('Escape and closing keep every edit made after the drag', (
      tester,
    ) async {
      final ids = titles(['First', 'Second']);
      makeGroup(ids);
      controller.selectGroup(ids.first);
      await showWorkspace(tester);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      await dragCopy(tester);
      expect(controller.gestureActive, isFalse);
      final releasedAt = controller.timelineGroupBounds!.start;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(controller.timelineGroupBounds!.start, lessThan(releasedAt));
      controller.setSourceMuted(true);
      final layers = controller.layers;
      // Esc steps back to deselecting instead of reverting a drag.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.selected, isNull);
      // Closing the editor cancels a running gesture. None is left.
      controller.cancelGesture();
      expect(controller.layers, layers);
      expect(controller.sourceMuted, isTrue);
      await autosave(tester);
      await tester.runAsync(controller.flush);
      expect(controller.dirty, isFalse);
      expect(store.saved?.layers, layers);
      expect(store.saved?.sourceMuted, isTrue);
    });
  });
}
