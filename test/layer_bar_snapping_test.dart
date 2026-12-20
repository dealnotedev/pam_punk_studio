import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _duration = Duration(seconds: 10);

void main() {
  late CaptionController controller;
  late ValueNotifier<Duration> playhead;

  /// With [follow], the playhead moves wherever the timeline seeks, as in
  /// the editor.
  Future<void> show(
    WidgetTester tester, {
    Duration position = Duration.zero,
    bool follow = false,
  }) async {
    playhead = ValueNotifier(position);
    addTearDown(playhead.dispose);
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    await controller.open(
      const VideoInfo(
        path: 'source.mp4',
        duration: _duration,
        averageFrameRate: 30,
        hasAudio: false,
      ),
    );
    controller.add(
      text: 'Hello',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 6),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: Themes.dark,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              // A 500 px track: 50 px for each second of the timeline.
              width: 702 + CaptionTimeline.scrollGutter,
              height: 180,
              child: ListenableBuilder(
                listenable: Listenable.merge([controller, playhead]),
                builder: (_, _) => CaptionTimeline(
                  controller: controller,
                  duration: controller.timelineDuration,
                  position: playhead.value,
                  frameRate: 30,
                  enabled: true,
                  onSeek: (time) {
                    if (follow) playhead.value = time;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Offset at(WidgetTester tester, double seconds, {String row = 'Hello'}) {
    final box = tester.getRect(find.byType(CaptionTimeline));
    final width =
        box.width -
        CaptionTimeline.labelWidth -
        2 * ClipTimeline.trackInset -
        CaptionTimeline.scrollGutter;
    final y = tester.getCenter(find.bySemanticsLabel('Select layer · $row')).dy;
    return Offset(
      box.left +
          CaptionTimeline.labelWidth +
          ClipTimeline.trackInset +
          seconds *
              width *
              1000000 /
              controller.timelineDuration.inMicroseconds,
      y,
    );
  }

  bool onFrame(Duration time) {
    final frames = time.inMicroseconds * 30 / Duration.microsecondsPerSecond;
    return (frames - frames.round()).abs() < .001;
  }

  testWidgets(
    'a caption end dropped a few pixels short of a pause end snaps to it',
    (tester) async {
      await show(tester);
      // Text only during the pause: a two-second Pause at 5 s, with text
      // half a second into it.
      expect(
        controller.addTime(
          timing: const TimeEdit(
            kind: TimeKind.pause,
            hold: Duration(seconds: 2),
          ),
          start: const Duration(seconds: 5),
          end: const Duration(seconds: 5) + TimeKind.pause.duration,
        ),
        isTrue,
      );
      controller.add(
        text: 'Freeze',
        start: const Duration(milliseconds: 5500),
        end: const Duration(milliseconds: 6500),
        outputTime: true,
      );
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        at(tester, 6.5, row: 'Freeze'),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, 7, row: 'Freeze') - const Offset(3, 0));
      await tester.pump();
      expect(find.text('Snapped to Pause'), findsOneWidget);
      await drag.up();
      await tester.pump();
      expect(controller.selected!.text, 'Freeze');
      expect(controller.selected!.end, const Duration(seconds: 7));
      expect(find.text('Snapped to Pause'), findsNothing);
      await controller.flush();
    },
  );

  for (final cancel in [false, true]) {
    testWidgets(
      'dragging hides hover tips across rows until ${cancel ? 'Escape' : 'release'}',
      (tester) async {
        await show(tester, position: const Duration(seconds: 4));
        controller.add(
          text: 'Other',
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 4),
        );
        await tester.pumpAndSettle();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        final edge = at(tester, 6);
        final other = at(tester, 4, row: 'Other');
        await mouse.addPointer(location: edge);
        addTearDown(mouse.removePointer);
        await tester.pumpAndSettle();
        expect(find.textContaining('Text end · Hello ·'), findsOneWidget);

        await mouse.down(edge);
        await mouse.moveTo(at(tester, 4));
        await tester.pumpAndSettle();
        expect(find.textContaining('Text end · Hello ·'), findsNothing);
        await mouse.moveTo(other);
        await tester.pumpAndSettle();
        expect(find.textContaining('00:02.000 – 00:04.000'), findsOneWidget);
        expect(find.text('Snapped to the playhead'), findsOneWidget);
        expect(find.textContaining('Text end ·'), findsNothing);

        if (cancel) await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(controller.selected!.end, Duration(seconds: cancel ? 6 : 4));
        expect(find.text('Snapped to the playhead'), findsNothing);
        await mouse.moveTo(at(tester, 8, row: 'Other'));
        await mouse.moveTo(other);
        await tester.pumpAndSettle();
        expect(find.textContaining('Text end · Other ·'), findsOneWidget);
        await controller.flush();
      },
    );
  }

  testWidgets('a dragged edge snaps to the playhead and shows a guide', (
    tester,
  ) async {
    await show(tester, position: const Duration(seconds: 4));
    final drag = await tester.startGesture(
      at(tester, 6),
      kind: PointerDeviceKind.mouse,
    );
    // Six pixels past the playhead.
    await drag.moveTo(at(tester, 4.12));
    await tester.pump();
    expect(find.text('Snapped to the playhead'), findsOneWidget);
    final guide = tester
        .getRect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Positioned &&
                widget.width == 1 &&
                widget.child is IgnorePointer,
          ),
        )
        .center;
    expect(guide.dx, closeTo(at(tester, 4).dx, .5));
    await drag.up();
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 4));
    await controller.flush();
  });

  testWidgets(
    'a cancelled drag releases its guide and the next drag uses the new playhead',
    (tester) async {
      await show(tester, position: const Duration(seconds: 4));
      final edge = at(tester, 6);
      final first = await tester.startGesture(
        edge,
        kind: PointerDeviceKind.mouse,
      );
      await first.moveTo(at(tester, 4.1));
      await tester.pump();
      expect(find.text('Snapped to the playhead'), findsOneWidget);
      await first.cancel();
      await tester.pump();
      expect(controller.gestureActive, isFalse);
      expect(controller.selected!.end, const Duration(seconds: 6));
      expect(find.text('Snapped to the playhead'), findsNothing);

      playhead.value = const Duration(seconds: 5);
      await tester.pump();
      final second = await tester.startGesture(
        edge,
        kind: PointerDeviceKind.mouse,
      );
      await second.moveTo(at(tester, 4.1));
      await tester.pump();
      expect(controller.selected!.end, const Duration(milliseconds: 4100));
      expect(find.text('Snapped to the playhead'), findsNothing);
      await second.moveTo(at(tester, 5.1));
      await tester.pump();
      expect(find.text('Snapped to the playhead'), findsOneWidget);
      await second.up();
      expect(controller.selected!.end, const Duration(seconds: 5));
      controller.undo();
      expect(controller.selected!.end, const Duration(seconds: 6));
      await controller.flush();
    },
  );

  testWidgets('an edge never snaps to the playhead it left on itself', (
    tester,
  ) async {
    await show(tester, follow: true);
    // Make the caption end at 7 s. The playhead stops one frame earlier.
    var drag = await tester.startGesture(
      at(tester, 6),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 7));
    await drag.up();
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 7));
    expect(playhead.value, const Duration(microseconds: 6966667));
    // Four pixels further right make the caption longer, not shorter.
    drag = await tester.startGesture(
      at(tester, 7),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(4, 0));
    await tester.pump();
    expect(find.text('Snapped to the playhead'), findsNothing);
    await drag.up();
    await tester.pump();
    expect(controller.selected!.end, greaterThan(const Duration(seconds: 7)));

    // A click on the start puts the playhead there. A small drag moves it.
    drag = await tester.startGesture(
      at(tester, 2),
      kind: PointerDeviceKind.mouse,
    );
    await drag.up();
    await tester.pump();
    expect(playhead.value, const Duration(seconds: 2));
    drag = await tester.startGesture(
      at(tester, 2),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(5, 0));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(controller.selected!.start, greaterThan(const Duration(seconds: 2)));
    await controller.flush();
  });

  testWidgets('no guide shows a snap target the edge cannot reach', (
    tester,
  ) async {
    await show(tester, position: const Duration(milliseconds: 3100));
    // The sound already plays its whole source.
    controller.addSound(
      id: 'pop',
      label: 'Pop',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 3),
      duration: const Duration(seconds: 1),
      outputTime: true,
    );
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      at(tester, 3, row: 'Pop'),
      kind: PointerDeviceKind.mouse,
    );
    // Shorten it first, then drag back toward the playhead.
    await drag.moveTo(at(tester, 2.6, row: 'Pop'));
    await tester.pump();
    expect(controller.selected!.end, lessThan(const Duration(seconds: 3)));
    await drag.moveTo(at(tester, 3.06, row: 'Pop'));
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 3));
    expect(find.text('Snapped to the playhead'), findsNothing);
    await drag.up();
    await tester.pump();
    await controller.flush();
  });

  testWidgets('the drag readout shows the length', (tester) async {
    await show(tester);
    final drag = await tester.startGesture(
      at(tester, 6),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 7));
    await tester.pump();
    expect(find.text('00:02.000 – 00:07.000 · 5 s'), findsOneWidget);
    await drag.up();
    await tester.pump();
    await controller.flush();
  });

  testWidgets('a hold at the end of the ruler grows past it', (tester) async {
    await show(tester);
    // Freeze & Skip over the last two seconds: the ruler ends with its hold.
    expect(
      controller.addTime(
        timing: const TimeEdit(
          kind: TimeKind.freezeFrame,
          hold: Duration(seconds: 1),
        ),
        start: const Duration(seconds: 8),
        end: const Duration(seconds: 10),
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(controller.timelineDuration, const Duration(seconds: 9));
    final edge = at(tester, 9, row: 'Freeze & Skip') - const Offset(2, 0);
    final drag = await tester.startGesture(edge, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(
      controller.selected!.timing!.hold,
      greaterThan(const Duration(seconds: 1)),
    );
    expect(
      controller.timelineDuration,
      greaterThan(const Duration(seconds: 9)),
    );
    await controller.flush();
  });

  testWidgets('a click elsewhere, such as on the preview, releases a bar', (
    tester,
  ) async {
    await show(tester);
    await tester.tapAt(at(tester, 4), kind: PointerDeviceKind.mouse);
    await tester.pump();
    final before = controller.selected!;
    // The editor calls this for every press on the preview.
    releaseLayerFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selected, before);
    await controller.flush();
  });

  testWidgets('a whole bar snaps by whichever edge comes close', (
    tester,
  ) async {
    await show(tester, position: const Duration(seconds: 7));
    final drag = await tester.startGesture(
      at(tester, 4),
      kind: PointerDeviceKind.mouse,
    );
    // The end moves from 6 s to 6.9 s, five pixels before the playhead.
    await drag.moveTo(at(tester, 4.9));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(controller.selected!.start, const Duration(seconds: 3));
    expect(controller.selected!.end, const Duration(seconds: 7));
    await controller.flush();
  });

  testWidgets('Alt drags freely and the edge still lands on a frame', (
    tester,
  ) async {
    await show(tester, position: const Duration(seconds: 4));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final drag = await tester.startGesture(
      at(tester, 6),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 4.12));
    await tester.pump();
    expect(find.textContaining('Snapped'), findsNothing);
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    final end = controller.selected!.end;
    expect(end, isNot(const Duration(seconds: 4)));
    expect(
      (end - const Duration(milliseconds: 4120)).abs(),
      lessThanOrEqualTo(const Duration(microseconds: 16667)),
    );
    expect(onFrame(end), isTrue, reason: '$end is between frames');
    await controller.flush();
  });

  testWidgets('a free drag moves both edges onto video frames', (tester) async {
    await show(tester);
    final drag = await tester.startGesture(
      at(tester, 4),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(37.3, 0));
    await tester.pump();
    await drag.moveBy(const Offset(1.1, 0));
    await tester.pump();
    await drag.up();
    await tester.pump();
    final layer = controller.selected!;
    expect(layer.start, isNot(const Duration(seconds: 2)));
    expect(layer.end - layer.start, const Duration(seconds: 4));
    expect(onFrame(layer.start), isTrue, reason: '${layer.start}');
    expect(onFrame(layer.end), isTrue, reason: '${layer.end}');
    await controller.flush();
  });
}

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 123, modifiedAtUs: 123);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}
