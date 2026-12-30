import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/pam_punk_studio_app.dart';
import 'package:pam_punk_studio/src/app/ui/workspace_toolbar.dart';
import 'package:pam_punk_studio/src/editor/clip_workspace.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/library_sidebar.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

import 'punk_glyph_finder.dart';

void main() {
  for (final preview in [false, true]) {
    testWidgets(
      '${preview ? "expanded preview" : "editing"} fills the area below the title bar and restores the gallery',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1400, 740);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final editing = ValueNotifier(false);
        addTearDown(editing.dispose);
        const channel = MethodChannel('window_manager');
        final messenger = tester.binding.defaultBinaryMessenger;
        final windowCalls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          windowCalls.add(call.method);
          return false;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(
          PamPunkStudioApp(
            settings: AppSettings.inMemory(),
            customFrame: true,
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: editing,
                builder: (context, active, _) => ClipWorkspace(
                  editing: active && !preview,
                  previewExpanded: active && preview,
                  gallery: const Text('Gallery'),
                  exportOpen: preview || !active,
                  exportPanel: const Text('Export'),
                  editorBuilder: (split) => SizedBox.expand(
                    key: const ValueKey('player'),
                    child: Text(split ? 'Split' : 'Full'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final player = find.byKey(const ValueKey('player'));
        final header = find.byType(DesktopHeader);
        final titleBar = tester.getRect(header);
        windowCalls.clear();
        final element = tester.element(player);
        final gallery = tester.element(find.text('Gallery'));
        expect(find.text('Split'), findsOneWidget);
        expect(find.text('Export'), findsOneWidget);

        editing.value = true;
        await tester.pump();
        expect(find.text('Gallery'), findsNothing);
        expect(find.text('Export'), findsNothing);
        expect(find.text('Full'), findsOneWidget);
        expect(tester.getRect(header), titleBar);
        expect(
          tester.getRect(player),
          Rect.fromLTRB(0, titleBar.bottom, 1400, 740),
        );
        expect(tester.element(player), same(element));

        editing.value = false;
        await tester.pumpAndSettle();
        expect(tester.getRect(header), titleBar);
        expect(windowCalls, isEmpty);
        expect(tester.element(find.text('Gallery')), same(gallery));
        expect(find.text('Export'), findsOneWidget);
        expect(tester.element(player), same(element));

        // A narrow export overlay leaves the editor at the full window width.
        tester.view.physicalSize = const Size(760, 740);
        await tester.pumpAndSettle();
        expect(find.text('Gallery'), findsNothing);
        expect(find.text('Full'), findsOneWidget);
        expect(find.text('Export'), findsOneWidget);
        expect(tester.getSize(player).width, 760);
        expect(tester.element(player), same(element));
      },
    );
  }

  testWidgets('split toolbars follow the taller pane and reset in one pane', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final editorOpen = ValueNotifier(true);
    final galleryContentHeight = ValueNotifier(32.0);
    final editorContentHeight = ValueNotifier(76.0);
    addTearDown(editorOpen.dispose);
    addTearDown(galleryContentHeight.dispose);
    addTearDown(editorContentHeight.dispose);
    const galleryToolbar = ValueKey('gallery-toolbar');
    const editorToolbar = ValueKey('editor-toolbar');
    const galleryControls = ValueKey('gallery-controls');
    const editorControls = ValueKey('editor-controls');

    Widget pane(
      Key toolbar,
      Key controls,
      ValueNotifier<double> contentHeight,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspaceToolbar(
          key: toolbar,
          child: ValueListenableBuilder<double>(
            valueListenable: contentHeight,
            builder: (context, height, _) => LayoutBuilder(
              builder: (context, constraints) => SizedBox(
                key: controls,
                width: constraints.maxWidth,
                height: height,
              ),
            ),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: editorOpen,
            child: pane(galleryToolbar, galleryControls, galleryContentHeight),
            builder: (context, open, gallery) => ClipWorkspace(
              gallery: gallery!,
              editorBuilder: open
                  ? (_) =>
                        pane(editorToolbar, editorControls, editorContentHeight)
                  : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Rect paintedToolbar(Key key) => tester.getRect(find.byKey(key));

    void expectSplitToolbars(double height) {
      final gallery = paintedToolbar(galleryToolbar);
      final editor = paintedToolbar(editorToolbar);
      expect(gallery.height, height);
      expect(editor.height, height);
      expect(gallery.top, editor.top);
      expect(gallery.bottom, editor.bottom);
      expect(gallery.right, editor.left);
      expect(
        tester.getCenter(find.byKey(galleryControls)).dy,
        gallery.center.dy,
      );
      expect(tester.getCenter(find.byKey(editorControls)).dy, editor.center.dy);
    }

    expectSplitToolbars(92);

    editorContentHeight.value = 52;
    await tester.pumpAndSettle();
    expectSplitToolbars(68);

    galleryContentHeight.value = 88;
    await tester.pumpAndSettle();
    expectSplitToolbars(104);

    tester.view.physicalSize = const Size(999, 640);
    await tester.pumpAndSettle();
    expect(find.byKey(galleryToolbar), findsNothing);
    expect(paintedToolbar(editorToolbar), const Rect.fromLTWH(0, 0, 999, 68));

    tester.view.physicalSize = const Size(1000, 640);
    await tester.pumpAndSettle();
    expectSplitToolbars(104);
    expect(paintedToolbar(galleryToolbar).width, 248);

    galleryContentHeight.value = 32;
    await tester.pumpAndSettle();
    expectSplitToolbars(68);

    editorOpen.value = false;
    await tester.pumpAndSettle();
    expect(find.byKey(editorToolbar), findsNothing);
    expect(paintedToolbar(galleryToolbar).height, 64);
  });

  testWidgets('the gallery pauses automatic scans while hidden or inactive', (
    tester,
  ) async {
    final controller = _StaticGalleryController()
      ..value = const GameplayRecordingScan(
        folders: [],
        hasUnreadableFolders: false,
      );
    final visible = ValueNotifier(false);
    addTearDown(controller.dispose);
    addTearDown(visible.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: visible,
            child: HighlightsGallery(controller: controller, onOpen: (_) {}),
            builder: (context, visible, child) => Visibility(
              visible: visible,
              maintainState: true,
              child: child!,
            ),
          ),
        ),
      ),
    );
    expect(controller.activity, [false]);
    expect(controller.activeAtStart, isFalse);

    visible.value = true;
    await tester.pump();
    expect(controller.activity, [false, true]);

    final context = tester.element(find.byType(HighlightsGallery));
    final dialog = showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(content: Text('Exporting')),
    );
    await tester.pumpAndSettle();
    expect(controller.activity.last, isFalse);
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    await dialog;
    expect(controller.activity.last, isTrue);

    Future<void> lifecycle(AppLifecycleState state) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.lifecycle.name,
        SystemChannels.lifecycle.codec.encodeMessage(state.toString()),
        (_) {},
      );
      await tester.pump();
    }

    await lifecycle(AppLifecycleState.inactive);
    expect(controller.activity.last, isFalse);
    await lifecycle(AppLifecycleState.resumed);
    expect(controller.activity, [false, true, false, true, false, true]);

    await tester.pumpWidget(const SizedBox());
    expect(controller.activity.last, isFalse);
  });

  testWidgets(
    'opening a clip shrinks the same gallery and reveals its selection',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      const obs = r'D:\Recordings\OBS';
      const highlights = r'D:\Recordings\Highlights';
      final modified = DateTime(2026);
      final controller = _StaticGalleryController()
        ..value = GameplayRecordingScan(
          folders: [
            GameplayRecordingFolder(
              path: obs,
              kinds: const [GameplayRecordingSourceKind.obs],
              clips: [
                (
                  path: '$obs\\Archived clip.mp4',
                  name: 'Archived clip.mp4',
                  game: '',
                  created: modified,
                  modified: modified,
                  size: 1,
                ),
              ],
            ),
            GameplayRecordingFolder(
              path: highlights,
              kinds: const [GameplayRecordingSourceKind.nvidiaHighlights],
              clips: [
                for (var index = 1; index <= 36; index++)
                  (
                    path: '$highlights\\Clip $index.mp4',
                    name: 'Clip $index.mp4',
                    game: '',
                    created: modified,
                    modified: modified,
                    size: 1,
                  ),
              ],
            ),
          ],
          hasUnreadableFolders: false,
        );
      final selection = ValueNotifier<String?>(null);
      addTearDown(controller.dispose);
      addTearDown(selection.dispose);
      var pickerRequests = 0;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder<String?>(
              valueListenable: selection,
              builder: (context, path, _) => ClipWorkspace(
                gallery: HighlightsGallery(
                  controller: controller,
                  selectedPath: path,
                  onOpen: (path) => selection.value = path,
                  onPickVideo: () => pickerRequests++,
                ),
                editorBuilder: path == null
                    ? null
                    : (split) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          WorkspaceToolbar(
                            child: Row(
                              children: [
                                TextButton(
                                  key: const ValueKey('dismiss-editor'),
                                  style: TextButton.styleFrom(
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => selection.value = null,
                                  child: Text(
                                    split
                                        ? 'Close editor'
                                        : 'Back to the gallery',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gallery = find.byType(HighlightsGallery);
      final galleryState = tester.state(gallery);
      final scrollable = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      );
      final scrollPosition = tester.state<ScrollableState>(scrollable).position;
      final openVideo = find.byTooltip('Open video (Ctrl+O)');
      final dismiss = find.byKey(const ValueKey('dismiss-editor'));
      final close = find.text('Close editor');
      final back = find.text('Back to the gallery');
      final fullTitle = find.text('Sources');
      final selectedPath = '$highlights\\Clip 22.mp4';
      final card = find.byKey(ValueKey(selectedPath));
      expect(tester.getSize(gallery).width, 1200);
      final sidebar = find.byType(LibrarySidebar);
      final homeWidth = tester.getSize(sidebar).width;
      await tester.tap(find.descendant(of: sidebar, matching: fullTitle));
      await tester.pumpAndSettle();
      expect(fullTitle, findsNWidgets(2));
      expect(find.text('Archived clip.mp4'), findsOneWidget);
      await tester.tap(findPunkGlyph(PunkGlyph.chevronDown).first);
      await tester.pumpAndSettle();
      expect(find.text('Archived clip.mp4'), findsNothing);

      await tester.scrollUntilVisible(card, 300, scrollable: scrollable);
      await tester.pumpAndSettle();
      final homeOffset = scrollPosition.pixels;
      expect(homeOffset, greaterThan(0));
      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(selection.value, selectedPath);
      expect(tester.state(gallery), same(galleryState));
      expect(
        tester.state<ScrollableState>(scrollable).position,
        same(scrollPosition),
      );
      expect(tester.getSize(gallery).width, homeWidth);
      expect(
        tester.getTopRight(gallery).dx,
        lessThan(tester.getTopLeft(dismiss).dx),
      );
      expect(close, findsOneWidget);
      expect(back, findsNothing);
      expect(fullTitle, findsOneWidget);
      final title = tester.renderObject<RenderParagraph>(fullTitle);
      expect(title.maxLines, 1);
      expect(title.didExceedMaxLines, isFalse);
      expect(find.byTooltip('Add clips folder'), findsNothing);
      expect(find.byTooltip('Refresh clips'), findsNothing);

      final toolbars = find.byType(WorkspaceToolbar);
      final galleryToolbar = tester.getRect(toolbars.first);
      final editorToolbar = tester.getRect(toolbars.last);
      expect(galleryToolbar.top, editorToolbar.top);
      expect(galleryToolbar.bottom, editorToolbar.bottom);
      expect(galleryToolbar.right, editorToolbar.left);
      Color toolbarColor(Finder toolbar) => tester
          .widget<ColoredBox>(
            find
                .descendant(of: toolbar, matching: find.byType(ColoredBox))
                .first,
          )
          .color;
      expect(toolbarColor(toolbars.first), toolbarColor(toolbars.last));
      expect(card.hitTestable(), findsOneWidget);
      final highlighted = find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      );
      expect(highlighted, findsOneWidget);
      expect(openVideo, findsNothing);
      expect(pickerRequests, 0);

      scrollPosition.jumpTo(0);
      await tester.pumpAndSettle();
      expect(card.hitTestable(), findsNothing);
      final editorElement = tester.element(dismiss);
      tester.view.physicalSize = const Size(999, 640);
      await tester.pumpAndSettle();
      expect(gallery, findsNothing);
      expect(controller.activity, [true, false]);
      expect(close, findsNothing);
      expect(back, findsOneWidget);
      expect(toolbars, findsOneWidget);
      expect(tester.getSize(toolbars).width, 999);
      expect(tester.element(dismiss), same(editorElement));
      expect(selection.value, selectedPath);

      tester.view.physicalSize = const Size(1200, 640);
      await tester.pumpAndSettle();
      expect(tester.state(gallery), same(galleryState));
      expect(controller.activity, [true, false, true]);
      expect(close, findsOneWidget);
      expect(back, findsNothing);
      expect(tester.element(dismiss), same(editorElement));
      expect(card.hitTestable(), findsOneWidget);
      expect(tester.getSize(gallery).width, homeWidth);

      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(tester.getSize(gallery).width, 1200);
      expect(scrollPosition.pixels, closeTo(homeOffset, 0.1));
      expect(highlighted, findsNothing);
      scrollPosition.jumpTo(0);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: findPunkGlyph(PunkGlyph.chevronRight),
        ),
        findsOneWidget,
      );
      expect(find.text('Archived clip.mp4'), findsNothing);

      tester.view.physicalSize = const Size(760, 640);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 96);
      await tester.tap(find.byKey(ValueKey('$highlights\\Clip 1.mp4')));
      await tester.pumpAndSettle();
      expect(gallery, findsNothing);
      expect(close, findsNothing);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(selection.value, isNull);
      expect(tester.state(gallery), same(galleryState));
      expect(tester.getSize(sidebar).width, 96);
      expect(fullTitle, findsOneWidget);
      expect(find.text('Archived clip.mp4'), findsNothing);
    },
  );
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  final activity = <bool>[];
  bool? activeAtStart;

  @override
  void setActive(bool active) => activity.add(active);

  @override
  void start() => activeAtStart = activity.lastOrNull;
}
