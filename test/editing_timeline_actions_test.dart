import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/crop_controls.dart';
import 'package:pam_punk_studio/src/editor/editing_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_workspace.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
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
  late CropController framing;
  final tools = <EditorTool>[];
  final inspected = <Caption>[];

  Future<void> show(
    WidgetTester tester, {
    double width = 440,
    Duration duration = const Duration(seconds: 12),
    Duration start = Duration.zero,
    Duration? end,
    ValueChanged<Duration>? seek,
    ThemeData? theme,
    ValueNotifier<Duration>? clock,
    double height = 620,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tools.clear();
    inspected.clear();
    controller = CaptionController(store: _MemoryStore());
    addTearDown(controller.dispose);
    framing = CropController();
    addTearDown(framing.dispose);
    await controller.open(
      VideoInfo(path: 'clip.mp4', duration: duration, hasAudio: true),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 280,
              child: ListenableBuilder(
                listenable: Listenable.merge([framing, controller]),
                builder: (context, _) {
                  final timeline = EditingTimeline(
                    crop: CropControls(controller: framing, enabled: true),
                    controller: controller,
                    onTool: tools.add,
                    trimOpen: false,
                    onSelect: (layer) => controller.select(layer.id),
                    onInspect: inspected.add,
                    onInspectGroup: () {},
                    onSeek: seek ?? (_) {},
                    filmstrip: ClipTimeline(
                      duration: controller.timelineDuration,
                      timeMap: controller.timeMap.plan == null
                          ? null
                          : controller.timeMap,
                      position: start,
                      start: start,
                      end: end ?? controller.timelineDuration,
                      enabled: true,
                      thumbnails: const [],
                      onStart: (_) {},
                      onEnd: (_) {},
                      onSeek: seek ?? (_) {},
                      onStep: (_, _) {},
                      onPreviewStart: () {},
                      onPreviewEnd: () {},
                    ),
                  );
                  if (clock == null) return timeline;
                  return ValueListenableBuilder(
                    valueListenable: clock,
                    child: timeline,
                    builder: (_, position, child) =>
                        TimelinePlayhead(position: position, child: child!),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'dragging a pause keeps the ruler steady until release and undo restores it',
    (tester) async {
      await show(tester, width: 1280, duration: const Duration(seconds: 9));
      const at = Duration(seconds: 3);
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.pause),
        start: at,
        end: at + TimeKind.pause.duration,
      );
      await tester.pumpAndSettle();
      expect(find.text('Result'), findsOneWidget);
      Duration rulerEnd() => tester
          .widget<TimelineViewport>(find.byType(TimelineViewport))
          .window
          .end;
      final edge = find.bySemanticsLabel('Time edit end · Pause');
      final width =
          tester.getSize(find.byType(ClipTimeline)).width -
          2 * ClipTimeline.trackInset;
      expect(rulerEnd(), const Duration(seconds: 10));
      final drag = await tester.startGesture(
        tester.getCenter(edge),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(Offset(width * .1, 0));
      await tester.pump();
      expect(controller.timelineDuration, const Duration(seconds: 11));
      expect(rulerEnd(), const Duration(seconds: 10));
      await drag.moveBy(Offset(width * .1, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(rulerEnd(), const Duration(seconds: 12));
      expect(controller.selected!.timing!.hold, const Duration(seconds: 3));
      controller.undo();
      await tester.pumpAndSettle();
      expect(rulerEnd(), const Duration(seconds: 10));
      await controller.flush();
    },
  );

  testWidgets('mute sits 8 pixels to the left of the source timecode', (
    tester,
  ) async {
    await show(tester);
    final mute = find.byTooltip('Mute original audio in preview and export');
    final time = find.text('00:00.000');
    for (final width in [440.0, 1240.0]) {
      tester.view.physicalSize = Size(width, 620);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(time).dx - tester.getTopRight(mute).dx, 8);
    }
  });

  testWidgets('mute by the filmstrip is undoable without a sound layer', (
    tester,
  ) async {
    await show(tester);
    final mute = find.byTooltip('Mute original audio in preview and export');
    final restore = find.byTooltip(
      'Restore original audio in preview and export',
    );
    await tester.tap(mute);
    await tester.pumpAndSettle();
    expect(controller.sourceMuted, isTrue);
    expect(controller.layers, isEmpty);
    expect(restore.hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Undo (Ctrl+Z)'));
    await tester.pumpAndSettle();
    expect(controller.sourceMuted, isFalse);
    tester.view.physicalSize = const Size(1440, 620);
    await tester.pumpAndSettle();
    await tester.tap(mute);
    await tester.pumpAndSettle();
    await tester.tap(restore);
    expect(controller.sourceMuted, isFalse);
    await controller.flush();
  });

  testWidgets(
    'playback advances the marker without rebuilding controls or tiles',
    (tester) async {
      final clock = ValueNotifier(Duration.zero);
      addTearDown(clock.dispose);
      await show(tester, width: 1280, clock: clock);
      for (var i = 0; i < 10; i++) {
        controller.add(
          text: 'Layer $i',
          start: Duration(seconds: i),
          end: Duration(seconds: i + 1),
        );
      }
      await tester.pumpAndSettle();
      final action = find.byTooltip('Undo (Ctrl+Z)');
      final tiles = find.descendant(
        of: find.byType(ClipTimeline),
        matching: find.byWidgetPredicate(
          (w) => w is Row && w.children.length >= 8,
        ),
      );
      var lastAction = tester.widget(action);
      var lastTiles = tester.widget(tiles);
      var actions = 0, rows = 0;
      final marker = find.bySemanticsLabel('Playhead marker');
      final original = tester.getCenter(marker);
      for (var i = 1; i <= 60; i++) {
        clock.value = Duration(microseconds: i * 1000000 ~/ 60);
        await tester.pump(const Duration(milliseconds: 16));
        if (!identical(lastAction, tester.widget(action))) actions++;
        if (!identical(lastTiles, tester.widget(tiles))) rows++;
        lastAction = tester.widget(action);
        lastTiles = tester.widget(tiles);
      }
      expect(tester.getCenter(marker).dx, greaterThan(original.dx));
      expect(find.text('00:01.000'), findsOneWidget);
      expect((actions, rows), (0, 0));
      await controller.flush();
    },
  );

  testWidgets('wheel zoom holds the source under the mouse and shift pans', (
    tester,
  ) async {
    final seeks = <Duration>[];
    await show(tester, width: 1280, seek: seeks.add);
    final strip = tester.getRect(find.byType(ClipTimeline));
    final width = strip.width - 2 * ClipTimeline.trackInset;
    final pointer = strip.center - Offset(width / 4, 0);
    Future<void> scroll(LogicalKeyboardKey key, double dy) async {
      await tester.sendKeyDownEvent(key);
      await tester.sendEventToBinding(
        PointerScrollEvent(position: pointer, scrollDelta: Offset(0, dy)),
      );
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
    }

    await scroll(LogicalKeyboardKey.controlLeft, -120);
    final viewport = find.byType(TimelineViewport);
    expect(tester.widget<TimelineViewport>(viewport).window, (
      start: const Duration(milliseconds: 600),
      end: const Duration(milliseconds: 10200),
    ));
    await tester.tapAt(pointer);
    await scroll(LogicalKeyboardKey.shiftLeft, width / 8);
    await tester.tapAt(pointer);
    expect(seeks, [
      const Duration(seconds: 3),
      const Duration(milliseconds: 4200),
    ]);
    expect(controller.canUndo, isFalse);
  });

  for (final (width, height, light) in [
    (1280.0, 720.0, false),
    (1280.0, 720.0, true),
    (1600.0, 900.0, false),
    (1600.0, 900.0, true),
  ]) {
    testWidgets(
      'fit keeps filmstrip and layer times aligned at $width in ${light ? "light" : "dark"} mode',
      (tester) async {
        final seeks = <Duration>[];
        await show(
          tester,
          width: width,
          height: height,
          theme: light ? Themes.light : Themes.dark,
          duration: const Duration(minutes: 5),
          start: const Duration(seconds: 120),
          end: const Duration(seconds: 135),
          seek: seeks.add,
        );
        controller.add(
          text: 'Outside',
          start: const Duration(seconds: 119),
          end: const Duration(seconds: 120),
        );
        controller.add(
          text: 'Partial',
          start: const Duration(seconds: 134),
          end: const Duration(seconds: 136),
        );
        controller.add(
          text: 'Action',
          start: const Duration(seconds: 125),
          end: const Duration(seconds: 126),
        );
        await tester.pumpAndSettle();
        final before = controller.layers;
        final strip = tester.getRect(find.byType(ClipTimeline));
        final bar = find.bySemanticsLabel('Move text interval · Action');
        expect(
          find.byTooltip('Outside selection · Excluded from export'),
          findsOneWidget,
        );
        expect(
          find.byTooltip(
            'Partly outside selection · Only the selected part will export',
          ),
          findsOneWidget,
        );
        final original = tester.getRect(bar);
        await tester.tap(find.byTooltip('Fit selection'));
        await tester.pumpAndSettle();
        expect(controller.layers, same(before));
        final enlarged = tester.getRect(bar);
        expect(enlarged.width, greaterThan(original.width * 5));
        await tester.tapAt(strip.center);
        await tester.tapAt(Offset(strip.center.dx, enlarged.center.dy));
        await tester.pumpAndSettle();
        expect(seeks, [
          const Duration(milliseconds: 127500),
          const Duration(milliseconds: 127500),
        ]);
        final usable = strip.width - 2 * ClipTimeline.trackInset;
        final drag = await tester.startGesture(enlarged.center);
        await drag.moveBy(Offset(usable / 16.5, 0));
        await tester.pump();
        final readout = find.text('02:06.000 – 02:07.000');
        expect(readout, findsOneWidget);
        await drag.up();
        await tester.pumpAndSettle();
        expect(readout, findsNothing);
        expect(controller.selected!.start, const Duration(seconds: 126));
        expect(controller.selected!.end, const Duration(seconds: 127));
        controller.undo();
        expect(controller.layers, before);
        await tester.tap(find.byTooltip('Show full recording'));
        await tester.pumpAndSettle();
        expect(tester.getRect(bar), original);
        expect(controller.canRedo, isTrue);
        await controller.flush();
      },
    );
  }

  testWidgets('Add layer returns to its idle appearance after a mouse click', (
    tester,
  ) async {
    await show(tester, width: 1240);
    await tester.pumpAndSettle();
    final add = find.bySemanticsLabel('Add layer');
    final boundary = tester
        .element(add)
        .findAncestorRenderObjectOfType<RenderRepaintBoundary>()!;
    final rect = tester.getRect(add);
    final region = boundary.globalToLocal(rect.topLeft) & rect.size;
    final layer = boundary.debugLayer! as OffsetLayer;
    final idle = layer.toImageSync(region);
    addTearDown(idle.dispose);

    for (final select in [false, true]) {
      await tester.tap(add, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final stickers = find.text('Stickers');
      expect(stickers, findsOneWidget);
      if (select) {
        await tester.tap(stickers, kind: PointerDeviceKind.mouse);
      } else {
        await tester.tapAt(
          const Offset(1000, 20),
          kind: PointerDeviceKind.mouse,
        );
      }
      await tester.pumpAndSettle();
      expect(stickers, findsNothing);
      expect(tester.getSemantics(add), isSemantics(isFocused: false));
      final closed = layer.toImageSync(region);
      addTearDown(closed.dispose);
      await expectLater(closed, matchesReferenceImage(idle));
    }
    expect(tools, [EditorTool.stickers]);
  });

  testWidgets('only the precise trim button opens timing controls', (
    tester,
  ) async {
    await show(tester, width: 1240);
    final add = find.text('Add layer');
    final playhead = find.text('00:00.000');
    final strip = find.byType(ClipTimeline);
    expect(find.text('No layers'), findsNothing);
    expect(find.text('Timeline'), findsNothing);
    expect(find.text('Drop an image or sound here'), findsNothing);
    final start = tester.getCenter(add);
    final clock = tester.getCenter(playhead);
    final filmstrip = tester.getRect(strip);
    for (final width in [416.0, 1240.0]) {
      tester.view.physicalSize = Size(width, 620);
      await tester.pumpAndSettle();
      expect(find.text('Video'), findsNothing);
      expect(find.text('Trim'), findsNothing);
      expect(playhead, findsOneWidget);
      final bounds = tester.getRect(strip);
      expect(tester.getRect(playhead).right, lessThan(bounds.left));
      expect(
        tester.getCenter(playhead).dy,
        inInclusiveRange(bounds.top, bounds.bottom),
      );
      await tester.tap(playhead);
      await tester.pumpAndSettle();
      expect(tools, isEmpty);
      expect(find.byType(TrimControls), findsNothing);
      expect(
        find.byTooltip('Edit start, playhead and end times'),
        findsNothing,
      );
      expect(find.byTooltip('Precise trim').hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Precise trim'));
    expect(tools, [EditorTool.trim]);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Text'));
    await tester.pumpAndSettle();
    expect(tools, [EditorTool.trim, EditorTool.text]);
    controller.add(
      text: 'Hello',
      start: Duration.zero,
      end: controller.duration,
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('1 layer'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(tester.getCenter(add), start);
    expect(tester.getCenter(playhead), clock);
    expect(tester.getRect(strip), filmstrip);
    await controller.flush();
  });

  testWidgets('scrolled layers reach the divider and the bottom of the panel', (
    tester,
  ) async {
    await show(tester, width: 1240);
    for (var i = 1; i <= 8; i++) {
      controller.add(
        text: 'Layer $i',
        start: Duration.zero,
        end: controller.duration,
      );
    }
    await tester.pumpAndSettle();
    final divider = tester.getCenter(find.byType(Divider).last).dy;
    final bottom = tester.getRect(find.byType(EditingTimeline)).bottom;
    Finder title(int i) => find.bySemanticsLabel('Select layer · Layer $i');
    final first = tester.getCenter(title(8));

    Future<void> scrollTo(int layer, double y) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: first,
          scrollDelta: Offset(0, tester.getCenter(title(layer)).dy - y),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(title(layer)).dy, closeTo(y, .01));
      expect(title(layer).hitTestable(), findsOneWidget);
    }

    await scrollTo(7, divider + 2);
    await scrollTo(3, bottom - 2);
    controller.select(controller.layers.first.id);
    await tester.pumpAndSettle();
    expect(tester.getRect(title(1)).bottom, lessThan(bottom));
    controller.select(controller.layers.last.id);
    await tester.pumpAndSettle();
    expect(tester.getCenter(title(8)), first);
    await controller.flush();
  });

  testWidgets('only the row pencil opens the settings for that layer', (
    tester,
  ) async {
    await show(tester, width: 1440);
    for (final name in ['First', 'Second']) {
      controller.add(
        text: name,
        start: Duration.zero,
        end: controller.duration,
      );
    }
    await tester.pumpAndSettle();
    expect(controller.selected!.text, 'Second');
    for (final width in [1440.0, 440.0]) {
      tester.view.physicalSize = Size(width, 620);
      await tester.pumpAndSettle();
      expect(find.text('Edit layer'), findsNothing);
      expect(find.byTooltip('Edit layer'), findsNothing);
      expect(find.byTooltip('Duplicate layer').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Edit layer · First'));
      await tester.pumpAndSettle();
      expect(inspected.last.text, 'First');
    }
    expect(inspected, hasLength(2));
    await controller.flush();
  });

  testWidgets(
    'the layer timeline applies a crop in one tap beside precise trim',
    (tester) async {
      await show(tester, width: 1240);
      final trim = find.byTooltip('Precise trim');
      final redo = find.byTooltip('Redo (Ctrl+Y or Ctrl+Shift+Z)');
      final crop = find.byType(CropControls);
      final original = tester.getRect(crop);
      expect(original.center.dy, closeTo(tester.getCenter(trim).dy, 1));
      expect(original.left, greaterThan(tester.getRect(redo).right));
      expect(
        tester.getRect(trim).left - original.right,
        inInclusiveRange(1, 16),
      );
      for (final label in [
        'Original',
        'Square · 1:1',
        'Landscape · 16:9',
        'Portrait · 9:16',
      ]) {
        final option = find.bySemanticsLabel(label);
        expect(option.hitTestable(), findsOneWidget);
        final hint = tester.widget<Tooltip>(
          find.descendant(of: option, matching: find.byType(Tooltip)),
        );
        expect(hint.message, label);
      }
      await tester.tap(find.bySemanticsLabel('Portrait · 9:16'));
      await tester.pumpAndSettle();
      expect(framing.applied, VideoCrop.vertical);
      expect(framing.editing, isFalse);
      expect(tester.getRect(crop), original);
      await tester.tap(find.bySemanticsLabel('Portrait · 9:16'));
      await tester.pumpAndSettle();
      expect(framing.editing, isTrue);
      expect(tester.getRect(crop), original);
      expect(trim.hitTestable(), findsOneWidget);
      expect(find.text('Add layer').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Add layer'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Original'));
      await tester.pumpAndSettle();
      expect(framing.applied, isNull);
      expect(framing.editing, isFalse);
      expect(tools, isEmpty);
    },
  );

  testWidgets(
    'the first timeline control opens all six layer tools by keyboard',
    (tester) async {
      await show(tester);
      final add = find.byTooltip('Add layer');
      expect(add.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Add layer'), findsOneWidget);
      for (final label in [
        'Text',
        'Stickers',
        'Effects',
        'Speed & Time',
        'Sound FX',
        'Fun Presets',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Precise trim'), findsNothing);
      expect(tools, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tools, [EditorTool.stickers]);
      expect(find.text('Stickers'), findsNothing);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Add layer')),
        isSemantics(isFocused: true),
      );
    },
  );

  testWidgets(
    'grouping keeps insertion and history available on a narrow timeline',
    (tester) async {
      await show(tester);
      for (final name in ['First', 'Second']) {
        controller.add(
          text: name,
          start: Duration.zero,
          end: const Duration(seconds: 2),
        );
      }
      await tester.pumpAndSettle();
      final add = find.bySemanticsLabel('Add layer');
      final undo = find.byTooltip('Undo (Ctrl+Z)');
      final redo = find.byTooltip('Redo (Ctrl+Y or Ctrl+Shift+Z)');
      final origin = tester.getCenter(add);
      for (final name in ['First', 'Second']) {
        await tester.tap(find.bySemanticsLabel('Group layer · $name'));
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip('Create group').hitTestable(), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tools, isEmpty);
      await tester.tap(find.byTooltip('Create group'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, hasLength(2));
      expect(tester.getCenter(add), origin);
      expect(tester.getCenter(undo).dx, lessThan(tester.getCenter(redo).dx));
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, isEmpty);
      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, hasLength(2));
      for (final width in [
        416.0,
        560.0,
        568.0,
        570.0,
        680.0,
        780.0,
        990.0,
        1080.0,
        1240.0,
        1440.0,
      ]) {
        tester.view.physicalSize = Size(width, 620);
        await tester.pumpAndSettle();
        for (final button in [
          add,
          undo,
          redo,
          find.byTooltip('Duplicate layer'),
          find.byTooltip('Precise trim'),
          find.bySemanticsLabel('Original'),
          find.bySemanticsLabel('Square · 1:1'),
          find.bySemanticsLabel('Landscape · 16:9'),
          find.bySemanticsLabel('Portrait · 9:16'),
        ]) {
          expect(button.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        expect(find.byType(TrimControls), findsNothing);
        if (width == 416) {
          await tester.tap(find.bySemanticsLabel('Square · 1:1'));
          await tester.pumpAndSettle();
          expect(framing.applied, VideoCrop.square);
          expect(controller.selectedGroup, hasLength(2));
        }
      }
      expect(
        tester.getCenter(add).dx,
        lessThan(tester.getCenter(find.bySemanticsLabel('2 layers')).dx),
      );
      await controller.flush();
    },
  );
}
