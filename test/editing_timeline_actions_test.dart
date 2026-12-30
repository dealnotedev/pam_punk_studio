import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent, kSecondaryMouseButton;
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
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/preview_playback_controls.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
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
    ValueChanged<Duration>? scrub,
    void Function(TimelineTarget, int)? step,
    ThemeData? theme,
    ValueNotifier<Duration>? clock,
    double height = 620,
    VoidCallback? savePreset,
    Duration? clockOrigin,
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
                    onScrub: scrub,
                    onSavePreset: savePreset,
                    filmstrip: ClipTimeline(
                      duration: controller.timelineDuration,
                      timeMap: controller.timeMap.plan == null
                          ? null
                          : controller.timeMap,
                      position: start,
                      start: start,
                      end: end ?? controller.timelineDuration,
                      clockOrigin: clockOrigin,
                      enabled: true,
                      thumbnails: const [],
                      onStart: (_) {},
                      onEnd: (_) {},
                      onSeek: seek ?? (_) {},
                      onStep: step ?? (_, _) {},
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

  testWidgets('a trim drag keeps the video clock of the cut it started '
      'with', (tester) async {
    final clock = ValueNotifier(const Duration(seconds: 5));
    addTearDown(clock.dispose);
    // The dragged start is at 3 s, the committed cut still starts at 2 s.
    await show(
      tester,
      width: 1280,
      start: const Duration(seconds: 3),
      clockOrigin: const Duration(seconds: 2),
      clock: clock,
    );
    expect(
      tester.widget<TimelineViewport>(find.byType(TimelineViewport)).origin,
      const Duration(seconds: 2),
    );
    final readout = find.ancestor(
      of: find.text('Video time'),
      matching: find.byType(Column),
    );
    expect(
      find.descendant(of: readout.first, matching: find.text('00:03.000')),
      findsOneWidget,
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Playhead marker')),
      isSemantics(value: '00:03.000'),
    );
    await controller.flush();
  });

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
      expect(find.text('Video time'), findsOneWidget);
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

  testWidgets(
    'the readout, ruler and preview chip share video time from the cut start',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      controller = CaptionController(store: _MemoryStore());
      addTearDown(controller.dispose);
      framing = CropController();
      addTearDown(framing.dispose);
      await controller.open(
        const VideoInfo(
          path: 'clip.mp4',
          duration: Duration(seconds: 90),
          hasAudio: true,
          averageFrameRate: 60,
        ),
      );
      // Cut 1:12-1:30 with Slow Motion over 1:14-1:15.250.
      const cut = Duration(seconds: 72);
      controller.setFraming(
        start: cut,
        end: const Duration(seconds: 90),
        crop: null,
      );
      expect(
        controller.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: const Duration(seconds: 74),
          end: const Duration(milliseconds: 75250),
        ),
        isTrue,
      );
      final clock = controller.timeMap;
      // The player reports the output position of the frame at 1:17.
      final reported = clock.outputAt(const Duration(seconds: 77));
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Column(
              children: [
                PreviewPosition(
                  position: reported,
                  duration: clock.duration,
                  edited: true,
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      height: 280,
                      child: EditingTimeline(
                        crop: CropControls(controller: framing, enabled: true),
                        controller: controller,
                        onTool: (_) {},
                        trimOpen: false,
                        onSelect: (_) {},
                        onInspect: (_) {},
                        onInspectGroup: () {},
                        onSeek: (_) {},
                        filmstrip: ClipTimeline(
                          duration: controller.timelineDuration,
                          timeMap: clock,
                          position: clock.start + reported,
                          start: cut,
                          end: clock.timelineEnd,
                          enabled: true,
                          thumbnails: const [],
                          onStart: (_) {},
                          onEnd: (_) {},
                          onSeek: (_) {},
                          onStep: (_, _) {},
                          onPreviewStart: () {},
                          onPreviewEnd: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Video · 00:06.250 / 00:19.250'), findsOneWidget);
      final readout = find.ancestor(
        of: find.text('Video time'),
        matching: find.byType(Column),
      );
      expect(
        find.descendant(of: readout.first, matching: find.text('00:06.250')),
        findsOneWidget,
      );
      // Screen readers hear the playhead marker on the same clock.
      expect(
        tester.getSemantics(find.bySemanticsLabel('Playhead marker')),
        isSemantics(value: '00:06.250'),
      );
      // The short cut opens fitted (D4). On the whole recording, ruler
      // labels count from the cut and the excluded start reads negative.
      await tester.tap(find.byTooltip('Show full recording'));
      await tester.pumpAndSettle();
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('00:10'), findsOneWidget);
      expect(find.text('-00:10'), findsOneWidget);
      expect(find.text('01:20'), findsNothing);
      await controller.flush();
    },
  );

  testWidgets(
    'a pause stretched by key or past the end shows the whole ruler again',
    (tester) async {
      await show(tester, width: 1280, duration: const Duration(seconds: 9));
      const at = Duration(seconds: 8);
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.pause),
        start: at,
        end: at + TimeKind.pause.duration,
      );
      await tester.pumpAndSettle();
      TimelineWindow window() =>
          tester.widget<TimelineViewport>(find.byType(TimelineViewport)).window;
      expect(window(), fullTimeline(const Duration(seconds: 10)));
      final edge = find.bySemanticsLabel('Time edit end · Pause');
      final click = await tester.startGesture(
        tester.getCenter(edge),
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        controller.timelineDuration,
        greaterThan(const Duration(seconds: 10)),
      );
      expect(window(), fullTimeline(controller.timelineDuration));

      final strip = tester.getRect(find.byType(ClipTimeline));
      final drag = await tester.startGesture(
        tester.getCenter(edge),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(
        Offset(
          strip.right - ClipTimeline.trackInset - 2,
          tester.getCenter(edge).dy,
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final grown = controller.timelineDuration;
      expect(grown, greaterThan(const Duration(seconds: 11)));
      await drag.up();
      await tester.pumpAndSettle();
      expect(window(), fullTimeline(grown));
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

  testWidgets(
    'keyboard steps and drags near the edge pan a zoomed timeline at the same scale',
    (tester) async {
      await show(tester, width: 1280);
      controller.add(
        text: 'Edge',
        start: const Duration(seconds: 1),
        end: const Duration(seconds: 3),
      );
      await tester.pumpAndSettle();
      final zoom = find.byTooltip('Zoom in (Ctrl+wheel)');
      for (var i = 0; i < 2; i++) {
        await tester.tap(zoom);
        await tester.pumpAndSettle();
      }
      TimelineWindow window() =>
          tester.widget<TimelineViewport>(find.byType(TimelineViewport)).window;
      expect(window(), (start: Duration.zero, end: const Duration(seconds: 3)));
      final edge = find.bySemanticsLabel('Text end · Edge');
      final click = await tester.startGesture(
        tester.getCenter(edge),
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.selected!.end, const Duration(microseconds: 3033333));
      expect(window().span, const Duration(seconds: 3));
      expect(window().containsTime(controller.selected!.end), isTrue);

      final before = window();
      final end = controller.selected!.end;
      final strip = tester.getRect(find.byType(ClipTimeline));
      final drag = await tester.startGesture(
        tester.getCenter(edge),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(
        Offset(
          strip.right - ClipTimeline.trackInset - 4,
          tester.getCenter(edge).dy,
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(window().span, before.span);
      expect(window().start, greaterThan(before.start));
      expect(controller.selected!.end, greaterThan(before.end));
      controller.undo();
      expect(controller.selected!.end, end);
      await controller.flush();
    },
  );

  testWidgets('Shift+wheel pans the view during a drag and the bar follows', (
    tester,
  ) async {
    await show(tester, width: 1280);
    controller.add(
      text: 'Edge',
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 2),
    );
    await tester.pumpAndSettle();
    final zoom = find.byTooltip('Zoom in (Ctrl+wheel)');
    for (var i = 0; i < 2; i++) {
      await tester.tap(zoom);
      await tester.pumpAndSettle();
    }
    TimelineWindow window() =>
        tester.widget<TimelineViewport>(find.byType(TimelineViewport)).window;
    expect(window(), (start: Duration.zero, end: const Duration(seconds: 3)));
    final strip = tester.getRect(find.byType(ClipTimeline));
    final width = strip.width - 2 * ClipTimeline.trackInset;
    final drag = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Move text interval · Edge')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(10, 0));
    await tester.pump();
    final moved = controller.selected!.start;
    expect(moved, greaterThan(const Duration(seconds: 1)));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: strip.center,
        scrollDelta: Offset(0, width / 6),
      ),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    await tester.pump();
    // The view moves half a second and the bar stays under the pointer.
    expect(window(), (
      start: const Duration(milliseconds: 500),
      end: const Duration(milliseconds: 3500),
    ));
    expect(
      (controller.selected!.start - moved - const Duration(milliseconds: 500))
          .abs(),
      lessThan(const Duration(milliseconds: 1)),
    );
    await drag.up();
    await tester.pumpAndSettle();
    expect(window().start, const Duration(milliseconds: 500));
    controller.undo();
    expect(controller.selected!.start, const Duration(seconds: 1));
    await controller.flush();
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
        // A short bar keeps a larger target than its painted width.
        final painted = find.byKey(
          ValueKey(('layer-bar', controller.selected!.id, 0)),
        );
        final paintedWidth = tester.getSize(painted).width;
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
        // A 15 s cut of a 5 min recording opens fitted to the cut.
        final fitted = tester.getRect(bar);
        await tester.tap(find.byTooltip('Show full recording'));
        await tester.pumpAndSettle();
        final original = tester.getRect(bar);
        // Compare the painted bars. A short bar keeps a larger target.
        expect(paintedWidth, greaterThan(tester.getSize(painted).width * 5));
        await tester.tap(find.byTooltip('Fit selection'));
        await tester.pumpAndSettle();
        expect(controller.layers, same(before));
        final enlarged = tester.getRect(bar);
        expect(enlarged, fitted);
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
        final readout = find.text('02:06.000 – 02:07.000 · 1 s');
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

  testWidgets('scrolled layers reach both edges of the layer viewport', (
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
    final top = tester.getRect(find.byType(CaptionTimeline)).top;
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

    await scrollTo(7, top + 2);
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

  TimelineWindow window(WidgetTester tester) =>
      tester.widget<TimelineViewport>(find.byType(TimelineViewport)).window;

  group('speed handle viewport', () {
    Finder endHandle() => find.bySemanticsLabel('Time edit end · Speed Up');
    double usable(WidgetTester tester) =>
        tester.getSize(find.byType(ClipTimeline)).width -
        2 * ClipTimeline.trackInset;

    Future<void> addSpeed(WidgetTester tester, {double rate = 2}) async {
      expect(
        controller.addTime(
          timing: TimeEdit(kind: TimeKind.speedUp, speed: rate),
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 4),
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'no oscillation at the recording limit, even after an odd tick',
      (tester) async {
        final end = endHandle();
        await show(tester, width: 1280);
        await addSpeed(tester);
        final view = window(tester);
        final drag = await tester.startGesture(
          tester.getCenter(end),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(Offset(usable(tester) * 7.9 / 11, 0));
        await tester.pump();
        final stopped = tester.getCenter(end);
        for (var i = 0; i < 9; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(window(tester), view);
          expect(tester.getCenter(end), stopped);
        }
        await drag.up();
        await tester.pumpAndSettle();
        expect(controller.timelineDuration, const Duration(seconds: 7));
        expect(window(tester), view);
        expect(tester.getCenter(end), stopped);
        await controller.flush();
      },
    );

    testWidgets(
      'repeated trims keep their scale, ignore blank space and allow an explicit fit',
      (tester) async {
        final end = endHandle();
        final scrubs = <Duration>[];
        await show(tester, width: 1280, scrub: scrubs.add);
        await addSpeed(tester, rate: 4);
        final view = window(tester);
        final original = controller.selected;
        final step = Offset(usable(tester) / 21, 0);
        final origin = tester.getCenter(end);
        for (var i = 1; i <= 2; i++) {
          final drag = await tester.startGesture(
            tester.getCenter(end),
            kind: PointerDeviceKind.mouse,
          );
          await drag.moveBy(step);
          // A move and release can both arrive before the first rebuild.
          if (i == 2) await tester.pump();
          await drag.up();
          await tester.pumpAndSettle();
          expect(window(tester), view);
          expect(tester.getCenter(end).dx, closeTo(origin.dx + i * step.dx, 1));
        }
        final last = controller.selected;
        final strip = tester.getRect(find.byType(ClipTimeline));
        final tail = Offset(
          strip.right - ClipTimeline.trackInset - 40,
          origin.dy,
        );
        await tester.tapAt(tail);
        await tester.pumpAndSettle();
        expect(scrubs, isEmpty);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: strip.center,
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(window(tester), view);
        controller.undo();
        await tester.pumpAndSettle();
        expect(tester.getCenter(end).dx, closeTo(origin.dx + step.dx, 1));
        controller.undo();
        await tester.pumpAndSettle();
        expect(controller.selected, original);
        controller.redo();
        controller.redo();
        await tester.pumpAndSettle();
        expect(controller.selected, last);
        expect(window(tester), view);
        await tester.tap(find.byTooltip('Show full recording'));
        await tester.pumpAndSettle();
        expect(window(tester), fullTimeline(controller.timelineDuration));
        await controller.flush();
      },
    );

    testWidgets('Esc restores a panned speed trim and the original edit', (
      tester,
    ) async {
      final end = endHandle();
      await show(tester, width: 1280);
      await addSpeed(tester);
      await tester.tap(find.byTooltip('Zoom in (Ctrl+wheel)'));
      await tester.pumpAndSettle();
      final view = window(tester);
      final original = controller.selected;
      final strip = tester.getRect(find.byType(ClipTimeline));
      final start = tester.getCenter(end);
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(
        Offset(strip.right - ClipTimeline.trackInset - 8, start.dy),
      );
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(window(tester), view);
      await tester.pump(const Duration(milliseconds: 32));
      expect(window(tester).start, greaterThan(view.start));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.selected, original);
      expect(window(tester), view);
      expect(controller.gestureActive, isFalse);
      await controller.flush();
    });

    testWidgets('keyboard and screen reader steps keep one scale', (
      tester,
    ) async {
      final end = endHandle();
      await show(tester, width: 1280);
      await addSpeed(tester);
      final before = controller.timelineDuration;
      final view = window(tester);
      await tester.tap(end);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.timelineDuration, lessThan(before));
      expect(window(tester), view);
      final stepped = controller.timelineDuration;
      tester.semantics.performAction(
        find.semantics.byLabel('Time edit end · Speed Up'),
        SemanticsAction.increase,
      );
      await tester.pumpAndSettle();
      expect(controller.timelineDuration, lessThan(stepped));
      expect(window(tester), view);
      await controller.flush();
    });

    testWidgets(
      'a touch trim keeps its final pan through release and a delayed frame',
      (tester) async {
        final clock = ValueNotifier(Duration.zero);
        addTearDown(clock.dispose);
        final seeks = <Duration>[];
        await show(tester, width: 1280, clock: clock, seek: seeks.add);
        controller.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: const Duration(seconds: 6),
          end: const Duration(seconds: 9),
        );
        await tester.pumpAndSettle();
        final full = window(tester);
        final edge = find.bySemanticsLabel('Time edit end · Slow Motion');
        final drag = await tester.startGesture(tester.getCenter(edge));
        await drag.moveBy(Offset(usable(tester) * 2.8 / 15, 0));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final panned = window(tester);
        final last = tester.getCenter(edge);
        expect(panned.start, greaterThan(Duration.zero));
        expect(panned.span, full.span);
        await drag.up();
        await tester.pumpAndSettle();
        clock.value = seeks.last;
        await tester.pumpAndSettle();
        expect(window(tester), panned);
        expect(tester.getCenter(edge).dx, closeTo(last.dx, 1));
        await tester.tap(find.byTooltip('Fit selection'));
        await tester.pumpAndSettle();
        expect(window(tester), fullTimeline(controller.timelineDuration));
        await controller.flush();
      },
    );
  });

  Future<void> zoomIn(WidgetTester tester, {int times = 2}) async {
    for (var i = 0; i < times; i++) {
      await tester.tap(find.byTooltip('Zoom in (Ctrl+wheel)'));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('selecting a group that is partly in view keeps the view', (
    tester,
  ) async {
    await show(tester, width: 1280);
    controller.add(
      text: 'Lead',
      start: const Duration(milliseconds: 500),
      end: const Duration(seconds: 1),
      outputTime: true,
    );
    final lead = controller.selected!;
    controller.add(
      text: 'Long',
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 11),
      outputTime: true,
    );
    expect(
      controller.groupLayers({lead.id, controller.selected!.id}, 'Duo'),
      isTrue,
    );
    controller.select(null);
    await tester.pumpAndSettle();
    await zoomIn(tester);
    // Show the right part of the group. Its first member is out of view.
    final strip = tester.getRect(find.byType(ClipTimeline));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: strip.center,
        scrollDelta: Offset(0, strip.width * 2),
      ),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    final view = window(tester);
    expect(view.containsTime(const Duration(seconds: 1)), isFalse);
    controller.selectGroup(lead.id);
    await tester.pumpAndSettle();
    expect(window(tester), view);
    await controller.flush();
  });

  testWidgets('zoom responds right after a drag that ends where it started', (
    tester,
  ) async {
    await show(tester, width: 1280, duration: const Duration(seconds: 9));
    const at = Duration(seconds: 3);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.pause),
      start: at,
      end: at + TimeKind.pause.duration,
    );
    await tester.pumpAndSettle();
    final full = window(tester);
    final hold = controller.selected!.timing!.hold;
    final width =
        tester.getSize(find.byType(ClipTimeline)).width -
        2 * ClipTimeline.trackInset;
    final drag = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Time edit end · Pause')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(Offset(width * .1, 0));
    await tester.pump();
    expect(controller.timelineDuration, const Duration(seconds: 11));
    await drag.moveBy(Offset(-width * .1, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.selected!.timing!.hold, hold);
    expect(window(tester), full);
    await zoomIn(tester, times: 1);
    expect(window(tester).span, lessThan(full.span));
    await controller.flush();
  });

  group('opening the layer editor', () {
    const recording = Duration(minutes: 5);

    Widget editor({
      required bool open,
      Duration start = const Duration(seconds: 120),
      Duration end = const Duration(seconds: 135),
    }) => MaterialApp(
      theme: Themes.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 280,
            // The editor builds the layer timeline only while it is open.
            child: !open
                ? const SizedBox.shrink()
                : EditingTimeline(
                    controller: controller,
                    onTool: (_) {},
                    trimOpen: false,
                    onSelect: (layer) => controller.select(layer.id),
                    onInspect: (_) {},
                    onInspectGroup: () {},
                    onSeek: (_) {},
                    filmstrip: ClipTimeline(
                      key: const ValueKey('clip.mp4'),
                      duration: recording,
                      position: start,
                      start: start,
                      end: end,
                      enabled: true,
                      thumbnails: const [],
                      onStart: (_) {},
                      onEnd: (_) {},
                      onSeek: (_) {},
                      onStep: (_, _) {},
                      onPreviewStart: () {},
                      onPreviewEnd: () {},
                    ),
                  ),
          ),
        ),
      ),
    );

    Future<void> open(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      controller = CaptionController(store: _MemoryStore());
      addTearDown(controller.dispose);
      await controller.open(
        const VideoInfo(path: 'clip.mp4', duration: recording, hasAudio: true),
      );
      controller.add(
        text: 'Action',
        start: const Duration(seconds: 125),
        end: const Duration(seconds: 127),
      );
      await tester.pumpWidget(editor(open: true));
      await tester.pumpAndSettle();
    }

    testWidgets('a short cut of a long recording opens fitted to the cut', (
      tester,
    ) async {
      await open(tester);
      const fitted = (
        start: Duration(milliseconds: 119250),
        end: Duration(milliseconds: 135750),
      );
      expect(window(tester), fitted);
      final bar = tester.getRect(
        find.bySemanticsLabel('Move text interval · Action'),
      );
      expect(bar.width, greaterThan(100));
      await controller.flush();
    });

    testWidgets('the zoom survives leaving and reopening the editor', (
      tester,
    ) async {
      await open(tester);
      await zoomIn(tester, times: 1);
      final zoomed = window(tester);
      await tester.pumpWidget(editor(open: false));
      await tester.pumpWidget(editor(open: true));
      await tester.pumpAndSettle();
      expect(window(tester), zoomed);
      await tester.tap(find.byTooltip('Show full recording'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(editor(open: false));
      await tester.pumpWidget(editor(open: true));
      await tester.pumpAndSettle();
      expect(window(tester), fullTimeline(recording));
      // A new cut opens fitted to that cut instead.
      await tester.pumpWidget(editor(open: false));
      await tester.pumpWidget(
        editor(
          open: true,
          start: const Duration(seconds: 60),
          end: const Duration(seconds: 80),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        window(tester),
        fitTimeline(
          recording,
          const Duration(seconds: 60),
          const Duration(seconds: 80),
        ),
      );
      await controller.flush();
    });

    testWidgets('a cut of most of the recording opens on all of it', (
      tester,
    ) async {
      await open(tester);
      await tester.pumpWidget(editor(open: false));
      await tester.pumpWidget(
        editor(
          open: true,
          start: Duration.zero,
          end: const Duration(minutes: 4),
        ),
      );
      await tester.pumpAndSettle();
      expect(window(tester), fullTimeline(recording));
      await controller.flush();
    });
  });

  testWidgets('playback pages a zoomed view along with the playhead', (
    tester,
  ) async {
    final clock = ValueNotifier(Duration.zero);
    addTearDown(clock.dispose);
    await show(
      tester,
      width: 1280,
      clock: clock,
      seek: (time) => clock.value = time,
    );
    await zoomIn(tester);
    expect(window(tester), (
      start: Duration.zero,
      end: const Duration(seconds: 3),
    ));
    for (var ms = 0; ms <= 5000; ms += 250) {
      clock.value = Duration(milliseconds: ms);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(window(tester).containsTime(clock.value), isTrue);
    expect(window(tester).span, const Duration(seconds: 3));
    expect(find.bySemanticsLabel('Playhead marker'), findsOneWidget);
    // Panning away from a paused playhead leaves the view where it is.
    final strip = tester.getRect(find.byType(ClipTimeline));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: strip.center,
        scrollDelta: Offset(0, strip.width),
      ),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(window(tester).containsTime(clock.value), isFalse);
    // Playback leaves that view alone too, until the playhead reaches it.
    final panned = window(tester);
    for (var ms = 5250; ms <= 6000; ms += 250) {
      clock.value = Duration(milliseconds: ms);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(window(tester), panned);
    await controller.flush();
  });

  testWidgets('a focused playhead marker keeps focus past the view edge', (
    tester,
  ) async {
    final clock = ValueNotifier(Duration.zero);
    addTearDown(clock.dispose);
    await show(
      tester,
      width: 1280,
      clock: clock,
      seek: (time) => clock.value = time,
      step: (target, direction) {
        if (target != TimelineTarget.playhead) return;
        clock.value += Duration(microseconds: direction * 1000000 ~/ 30);
      },
    );
    await zoomIn(tester);
    clock.value = const Duration(milliseconds: 2900);
    await tester.pumpAndSettle();
    final marker = find.bySemanticsLabel('Playhead marker');
    Focus.of(tester.element(marker)).requestFocus();
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(clock.value, greaterThan(const Duration(milliseconds: 3050)));
    expect(window(tester).containsTime(clock.value), isTrue);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<ClipTimeline>(),
      isNotNull,
    );
    expect(tester.getSemantics(marker), isSemantics(isFocused: true));
    await controller.flush();
  });

  testWidgets('selecting a layer outside a zoomed view scrolls to it', (
    tester,
  ) async {
    await show(tester, width: 1280);
    controller.add(
      text: 'Late',
      start: const Duration(seconds: 10),
      end: const Duration(seconds: 11),
    );
    final late = controller.selected!;
    controller.select(null);
    await tester.pumpAndSettle();
    await zoomIn(tester);
    expect(window(tester).containsTime(late.start), isFalse);
    controller.select(late.id);
    await tester.pumpAndSettle();
    expect(window(tester).containsTime(late.start), isTrue);
    expect(window(tester).span, const Duration(seconds: 3));
    await controller.flush();
  });

  testWidgets(
    'dragging a trim handle past the edge of a zoomed view scrolls it',
    (tester) async {
      await show(tester, width: 1280);
      await zoomIn(tester);
      final before = window(tester);
      expect(before.start, Duration.zero);
      final strip = tester.getRect(find.byType(ClipTimeline));
      final handle = tester.getCenter(
        find.bySemanticsLabel('Trim start marker'),
      );
      final drag = await tester.startGesture(
        Offset(handle.dx, strip.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(Offset(strip.right + 40, strip.center.dy));
      await tester.pump();
      // Holding the pointer still past the edge keeps scrolling, a little
      // at a time.
      await tester.pump(const Duration(milliseconds: 16));
      final first = window(tester);
      expect(first.start, greaterThan(Duration.zero));
      expect(first.start, lessThan(before.span ~/ 10));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // The view scrolls along at the same scale and keeps the handle in it.
      final during = window(tester);
      expect(during.start, greaterThan(first.start));
      expect(during.span, before.span);
      final moved = tester.getCenter(
        find.bySemanticsLabel('Trim start marker'),
      );
      expect(moved.dx, lessThanOrEqualTo(strip.right));
      await drag.up();
      await tester.pumpAndSettle();
      expect(window(tester).span, before.span);
      await controller.flush();
    },
  );

  testWidgets(
    'Ctrl+wheel zooms over the layer rows and a plain wheel scrolls',
    (tester) async {
      await show(tester, width: 1280);
      for (var i = 1; i <= 8; i++) {
        controller.add(
          text: 'Layer $i',
          start: Duration.zero,
          end: controller.duration,
        );
      }
      controller.select(null);
      await tester.pumpAndSettle();
      final full = window(tester);
      final row = find.bySemanticsLabel('Select layer · Layer 8');
      final list = tester.state<ScrollableState>(
        find.ancestor(of: row, matching: find.byType(Scrollable)).first,
      );
      final pointer = Offset(
        tester.getCenter(find.byType(ClipTimeline)).dx,
        tester.getCenter(row).dy,
      );
      Future<void> wheel(double dy, {bool control = false}) async {
        if (control) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        }
        await tester.sendEventToBinding(
          PointerScrollEvent(position: pointer, scrollDelta: Offset(0, dy)),
        );
        if (control) {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }
        await tester.pumpAndSettle();
      }

      await wheel(-120, control: true);
      expect(list.position.pixels, 0);
      expect(window(tester).span, lessThan(full.span));
      await wheel(120, control: true);
      expect(list.position.pixels, 0);
      expect(window(tester), full);
      await wheel(120);
      expect(list.position.pixels, greaterThan(0));
      expect(window(tester), full);
      await controller.flush();
    },
  );

  testWidgets('a layer added while Ctrl is held keeps the rows scrollable by '
      'touch', (tester) async {
    await show(tester, width: 1280);
    for (var i = 1; i <= 8; i++) {
      controller.add(
        text: 'Layer $i',
        start: Duration.zero,
        end: controller.duration,
      );
    }
    await tester.pumpAndSettle();
    // Ctrl+D adds a row while Ctrl is still down.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    controller.duplicate();
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final row = find.bySemanticsLabel('Select layer · Layer 7');
    final list = tester.state<ScrollableState>(
      find.ancestor(of: row, matching: find.byType(Scrollable)).first,
    );
    expect(list.position.pixels, 0);
    final touch = await tester.startGesture(
      tester.getCenter(row),
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 8; i++) {
      await touch.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await touch.up();
    await tester.pumpAndSettle();
    expect(list.position.pixels, greaterThan(0));
    await controller.flush();
  });

  testWidgets('a touchpad pinch zooms and a sideways swipe pans', (
    tester,
  ) async {
    await show(tester, width: 1280);
    final full = window(tester);
    final strip = tester.getCenter(find.byType(ClipTimeline));
    final pad = TestPointer(1, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pad.panZoomStart(strip));
    for (var i = 1; i <= 5; i++) {
      await tester.sendEventToBinding(
        pad.panZoomUpdate(strip, scale: 1 + i * .2),
      );
    }
    await tester.sendEventToBinding(pad.panZoomEnd());
    await tester.pumpAndSettle();
    final zoomed = window(tester);
    // Spreading two fingers to twice their distance doubles the scale.
    expect(
      zoomed.span.inMilliseconds,
      closeTo(full.span.inMilliseconds / 2, 1),
    );
    final swipe = TestPointer(2, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(swipe.panZoomStart(strip));
    await tester.sendEventToBinding(
      swipe.panZoomUpdate(strip, pan: const Offset(-200, 0)),
    );
    await tester.sendEventToBinding(swipe.panZoomEnd());
    await tester.pumpAndSettle();
    expect(window(tester).span, zoomed.span);
    expect(window(tester).start, greaterThan(zoomed.start));
  });

  void insertInstantReplay() {
    final preset = FunPreset.builtIns(const {})
        .firstWhere((p) => p.id == 'instant-replay');
    final clock = controller.timeMap;
    final plan = preset.place(
      timeline: clock,
      position: const Duration(seconds: 2),
    );
    expect(controller.addPreset(preset.name, plan.layers), isTrue);
    controller.select(null);
  }

  int replayMembers() =>
      controller.layers.where((l) => l.groupName == 'Instant Replay').length;

  testWidgets(
    'a group header selects the whole group for Duplicate and Remove',
    (tester) async {
      await show(tester, width: 1240);
      insertInstantReplay();
      await tester.pumpAndSettle();
      final members = replayMembers();
      expect(members, greaterThan(1));
      await tester.tap(find.text('Instant Replay').first);
      await tester.pumpAndSettle();
      expect(controller.groupSelected, isTrue);
      expect(find.byTooltip('Delete layer').hitTestable(), findsNothing);
      expect(find.byTooltip('Duplicate layer').hitTestable(), findsNothing);
      expect(
        find.text('Instant Replay · $members layers').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Duplicate group'));
      await tester.pumpAndSettle();
      expect(replayMembers(), 2 * members);
      expect(controller.groupSelected, isTrue);
      expect(
        controller.layers.map((l) => l.groupId).toSet(),
        hasLength(2),
        reason: 'The copy is a separate group',
      );
      expect(Caption.validTimeTrack(controller.layers), isTrue);
      controller.undo();
      await tester.pumpAndSettle();
      expect(replayMembers(), members);
      // Undo selects the original group again, not one of its members.
      expect(controller.groupSelected, isTrue);
      expect(find.byTooltip('Duplicate group').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Delete layer').hitTestable(), findsNothing);
      await tester.tap(find.text('Instant Replay').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove group'));
      await tester.pumpAndSettle();
      expect(find.text('Remove group and layers?'), findsOneWidget);
      await tester.tap(find.text('Remove all layers'));
      await tester.pumpAndSettle();
      expect(controller.layers, isEmpty);
      // Undo brings the group back as a whole.
      controller.undo();
      await tester.pumpAndSettle();
      expect(replayMembers(), members);
      expect(controller.groupSelected, isTrue);
      await controller.flush();
    },
  );

  testWidgets('a member row selects only that member', (tester) async {
    await show(tester, width: 1240);
    insertInstantReplay();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Instant Replay').first);
    await tester.pumpAndSettle();
    expect(controller.groupSelected, isTrue);
    final member = controller.selectedGroup.firstWhere((l) => !l.isTime);
    await tester.tap(
      find.bySemanticsLabel(RegExp('^Select layer · ${member.text}')),
    );
    await tester.pumpAndSettle();
    expect(controller.groupSelected, isFalse);
    expect(controller.selected!.id, member.id);
    expect(find.byTooltip('Delete layer').hitTestable(), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'the selected layer keeps Delete and Duplicate next to grouping checks',
    (tester) async {
      var saves = 0;
      await show(tester, width: 1280, savePreset: () => saves++);
      for (final name in ['Caption', 'Sticker']) {
        controller.add(
          text: name,
          start: Duration.zero,
          end: const Duration(seconds: 2),
        );
      }
      controller.select(controller.layers.first.id);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Group layer · Sticker'));
      await tester.pumpAndSettle();
      expect(controller.selected?.text, 'Caption');
      expect(controller.checked, {controller.layers.last.id});
      expect(find.text('Select at least two layers to group them'), findsOne);
      for (final width in [416.0, 560.0, 780.0, 1080.0, 1440.0]) {
        tester.view.physicalSize = Size(width, 620);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'At $width px');
        for (final tooltip in [
          'Delete layer',
          'Duplicate layer',
          'Save as preset',
          'Clear selection',
          'Precise trim',
        ]) {
          expect(
            find.byTooltip(tooltip).hitTestable(),
            findsOneWidget,
            reason: '$tooltip at $width px',
          );
        }
      }
      await tester.tap(find.byTooltip('Save as preset'));
      await tester.pumpAndSettle();
      expect(saves, 1);
      await tester.tap(find.byTooltip('Delete layer'));
      await tester.pumpAndSettle();
      expect(controller.layers.map((l) => l.text), ['Sticker']);
      expect(controller.checked, {controller.layers.single.id});
      await controller.flush();
    },
  );

  testWidgets(
    'a double-click on Delete layer removes only the selected layer',
    (tester) async {
      await show(tester, width: 1240);
      controller.add(
        text: 'Keep me',
        start: const Duration(seconds: 1),
        end: const Duration(seconds: 3),
      );
      final keep = controller.selected!;
      controller.add(
        text: 'Delete me',
        start: const Duration(seconds: 4),
        end: const Duration(seconds: 6),
      );
      await tester.pumpAndSettle();
      final point = tester.getCenter(find.byTooltip('Delete layer'));
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(controller.layers.map((l) => l.id), [keep.id]);
      expect(controller.selected, isNull);
      expect(find.text('Deleted Delete me'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(controller.layers, hasLength(2));
      expect(find.text('Deleted Delete me'), findsNothing);
      await controller.flush();
    },
  );

  for (final (change, apply) in <(String, Future<void> Function(WidgetTester))>[
    (
      'muting the recording',
      (tester) => tester.tap(
        find.byTooltip('Mute original audio in preview and export'),
      ),
    ),
    (
      'a crop',
      (_) async => controller.setFraming(
        start: Duration.zero,
        end: controller.duration,
        crop: VideoCrop.square,
      ),
    ),
    (
      'a trim',
      (_) async => controller.setFraming(
        start: Duration.zero,
        end: const Duration(seconds: 8),
        crop: null,
      ),
    ),
  ]) {
    testWidgets('Undo in the deletion message expires after $change', (
      tester,
    ) async {
      await show(tester, width: 1240);
      controller.add(
        text: 'Delete me',
        start: const Duration(seconds: 1),
        end: const Duration(seconds: 4),
        outputTime: true,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete layer'));
      await tester.pumpAndSettle();
      expect(find.text('Deleted Delete me'), findsOneWidget);
      final layers = controller.layers;
      await apply(tester);
      await tester.pumpAndSettle();
      final state = (controller.sourceMuted, controller.framing);
      // The edit keeps the layer list, but Undo would revert it instead of
      // the deletion.
      expect(controller.layers, same(layers));
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Deleted Delete me'), findsNothing);
      expect((controller.sourceMuted, controller.framing), state);
      await controller.flush();
    });
  }

  testWidgets('the deletion message closes by itself', (tester) async {
    await show(tester, width: 1240);
    controller.add(
      text: 'Delete me',
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 4),
      outputTime: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete layer'));
    await tester.pumpAndSettle();
    expect(find.text('Deleted Delete me'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Deleted Delete me'), findsNothing);
    await controller.flush();
  });

  testWidgets('a sound without room beside it offers no Duplicate', (
    tester,
  ) async {
    const reason = 'No room for a copy next to it in the video';
    await show(tester, width: 1240, duration: const Duration(seconds: 10));
    controller.addSound(
      id: 'bass',
      label: 'Bass',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 8),
      duration: const Duration(seconds: 6),
      outputTime: true,
    );
    await tester.pumpAndSettle();
    // The button keeps its name, and the tooltip adds the reason.
    expect(find.byTooltip('Duplicate layer'), findsNothing);
    final button = _tooltip('Duplicate layer\n$reason');
    expect(button.hitTestable(), findsOneWidget);
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: 'Duplicate layer',
        hint: reason,
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
      ),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(controller.layers, hasLength(1));
    await tester.tap(
      find.bySemanticsLabel('Move sound interval · Bass'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final item = find.widgetWithText(MenuItemButton, 'Duplicate layer');
    expect(tester.widget<MenuItemButton>(item).onPressed, isNull);
    final tips = find.ancestor(of: item, matching: find.byType(Tooltip));
    expect(tester.widgetList<Tooltip>(tips).map((tip) => tip.message), [
      reason,
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.layers, hasLength(1));
    await controller.flush();
  });

  testWidgets('a group without room keeps the name of Duplicate group', (
    tester,
  ) async {
    const reason = 'No room for a copy next to it in the video';
    await show(tester, width: 1240, duration: const Duration(seconds: 10));
    controller.add(
      text: 'GG',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 8),
      outputTime: true,
    );
    final title = controller.selected!;
    controller.addSound(
      id: 'bass',
      label: 'Bass',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 8),
      duration: const Duration(seconds: 6),
      outputTime: true,
    );
    expect(
      controller.groupLayers({title.id, controller.selected!.id}, 'Big'),
      isTrue,
    );
    controller.selectGroup(title.id);
    await tester.pumpAndSettle();
    expect(controller.canDuplicateGroup, isFalse);
    final button = _tooltip('Duplicate group\n$reason');
    expect(button.hitTestable(), findsOneWidget);
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: 'Duplicate group',
        hint: reason,
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
      ),
    );
    await controller.flush();
  });

  testWidgets('right-clicking a bar or a row opens its actions', (
    tester,
  ) async {
    await show(tester, width: 1240);
    controller.add(
      text: 'GG',
      start: const Duration(seconds: 3),
      end: const Duration(seconds: 6),
    );
    controller.select(null);
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsLabel('Move text interval · GG'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(controller.selected?.text, 'GG');
    for (final item in [
      'Edit layer',
      'Duplicate layer',
      'Bring forward',
      'Send backward',
      'Hide layer',
      'Delete layer',
    ]) {
      expect(find.widgetWithText(MenuItemButton, item), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(MenuItemButton, 'Hide layer'));
    await tester.pumpAndSettle();
    expect(controller.selected!.bypassed, isTrue);
    // The menu key opens the same actions on a focused bar.
    await tester.tap(find.bySemanticsLabel('Move text interval · GG'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Hide layer'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Hide layer'), findsNothing);
    await tester.tap(
      find.bySemanticsLabel('Select layer · GG'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Delete layer'));
    await tester.pumpAndSettle();
    expect(controller.layers, isEmpty);
    await controller.flush();
  });

  testWidgets('right-clicking a group header offers the group actions', (
    tester,
  ) async {
    await show(tester, width: 1240);
    insertInstantReplay();
    await tester.pumpAndSettle();
    final members = replayMembers();
    await tester.tap(
      find.bySemanticsLabel('Select group · Instant Replay'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(controller.groupSelected, isTrue);
    expect(find.widgetWithText(MenuItemButton, 'Delete layer'), findsNothing);
    for (final item in ['Edit group', 'Ungroup', 'Remove group']) {
      expect(find.widgetWithText(MenuItemButton, item), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(MenuItemButton, 'Duplicate group'));
    await tester.pumpAndSettle();
    expect(replayMembers(), 2 * members);
    await controller.flush();
  });

  testWidgets('collapsed groups stay collapsed after reopening the editor', (
    tester,
  ) async {
    await show(tester, width: 1240);
    insertInstantReplay();
    await tester.pumpAndSettle();
    final rows = find.bySemanticsLabel(RegExp(r'^Select layer · '));
    expect(rows, findsWidgets);
    await tester.tap(find.byTooltip('Collapse group · Instant Replay'));
    await tester.pumpAndSettle();
    expect(rows, findsNothing);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Expand group · Instant Replay'), findsOneWidget);
    expect(rows, findsNothing);
    await controller.flush();
  });

  testWidgets('clicking an empty layer track scrubs without pausing', (
    tester,
  ) async {
    final seeks = <Duration>[];
    final scrubs = <Duration>[];
    await show(tester, width: 1280, seek: seeks.add, scrub: scrubs.add);
    controller.add(
      text: 'Short',
      start: Duration.zero,
      end: const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    seeks.clear();
    final strip = tester.getRect(find.byType(ClipTimeline));
    final width = strip.width - 2 * ClipTimeline.trackInset;
    final row = tester.getCenter(find.bySemanticsLabel('Select layer · Short'));
    await tester.tapAt(
      Offset(strip.left + ClipTimeline.trackInset + width / 2, row.dy),
    );
    await tester.pumpAndSettle();
    expect(scrubs, [const Duration(seconds: 6)]);
    expect(seeks, isEmpty);
    await controller.flush();
  });
}

/// A tooltip that screen readers do not hear, because its button already
/// names the action and the reason.
Finder _tooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
);
