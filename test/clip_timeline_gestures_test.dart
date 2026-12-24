import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/editor/timeline_waveform.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
import 'package:pam_punk_studio/src/media/source_waveform.dart';

import 'source_frame.dart';

void main() {
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAECAIAAAA8r+mnAAAACXBIWXMAAAABAAAAAQBPJcTWAAAAEklEQVR4nGP4y8CAFWEXJUsCAE2eH6EtU7PFAAAAAElFTkSuQmCC',
  );

  testWidgets('peaks load without shifting the strip and share its gestures', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    const window = (start: Duration(seconds: 2), end: Duration(seconds: 8));
    final audio = SourceWaveform(
      duration: _TimelineFixture.duration,
      peaks: [0, .5, 1, .75],
    );
    final wave = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is TimelineWaveform,
    );
    await timeline.mount(tester, window: window);
    expect(wave, findsNothing);
    final silent = tester.getSize(find.byType(ClipTimeline));
    await timeline.mount(tester, window: window, hasAudio: true);
    final bounds = tester.getRect(find.byType(ClipTimeline));
    expect(bounds.height, silent.height + ClipTimeline.waveformHeight);
    expect(wave, findsNothing);
    await timeline.mount(
      tester,
      window: window,
      hasAudio: true,
      waveform: audio,
    );
    expect(tester.getRect(find.byType(ClipTimeline)), bounds);
    expect(find.byTooltip('Original audio waveform'), findsOneWidget);
    final strip = tester.getRect(wave);
    expect(strip.left, bounds.left + ClipTimeline.trackInset);
    expect(strip.right, bounds.right - ClipTimeline.trackInset);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: strip.center);
    await mouse.moveTo(strip.center);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Original audio waveform'), findsOneWidget);
    await mouse.removePointer();
    await tester.tapAt(strip.center);
    expect(timeline.seeks.single, const Duration(seconds: 5));
    final painter =
        tester.widget<CustomPaint>(wave).painter! as TimelineWaveform;
    expect(painter.window, window);
    await timeline.mount(
      tester,
      window: window,
      hasAudio: true,
      waveform: audio,
      sourceMuted: true,
    );
    expect(find.byTooltip('Original audio waveform (muted)'), findsOneWidget);
    final muted = tester.widget<CustomPaint>(wave).painter! as TimelineWaveform;
    expect(muted.color, painter.mutedColor);
    expect(muted.shouldRepaint(painter), isTrue);
    expect(timeline.requests, [window]);
  });

  testWidgets('the empty end ignores presses but the last trim grip works', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    const duration = _TimelineFixture.end;
    await timeline.mount(
      tester,
      window: fullTimeline(_TimelineFixture.duration),
      fullDuration: duration,
      frames: List.filled(8, png),
    );
    expect(timeline.requests, [fullTimeline(duration)]);
    final end = timeline.point(tester, duration);
    expect(tester.getRect(find.byType(Image).last).right, closeTo(end.dx, .01));
    final grip = find.bySemanticsLabel('Trim end marker');
    expect(tester.getCenter(grip).dx, closeTo(end.dx, .01));

    const outside = Duration(seconds: 11);
    final tail = timeline.point(tester, outside);
    final inside = timeline.point(tester, const Duration(seconds: 7));
    await tester.tapAt(timeline.point(tester, outside, ruler: true));
    final ignored = await tester.startGesture(tail);
    await ignored.moveTo(inside);
    await ignored.up();
    expect(timeline.seeks, isEmpty);
    expect(timeline.gestures, isEmpty);

    final scrub = await tester.startGesture(inside);
    await scrub.moveTo(tail);
    await scrub.up();
    expect(timeline.seeks, [const Duration(seconds: 7), duration]);
    const offset = Offset(5, 0);
    final trim = await tester.startGesture(end + offset);
    await trim.moveTo(inside + offset);
    await trim.moveTo(tail);
    await trim.up();
    expect(timeline.gestures, ['begin', 'end']);
    expect(timeline.endChanges, [const Duration(seconds: 7), duration]);
  });

  testWidgets('a shifted edited strip keeps its real trim margin and '
      'positions pending images only over footage', (tester) async {
    final timeline = _TimelineFixture();
    final map = TimeMap(
      layers: [
        Caption(
          id: 1,
          text: 'Fast',
          start: const Duration(seconds: 5),
          end: const Duration(seconds: 7),
          timing: TimeEdit.defaults(TimeKind.speedUp),
        ),
      ],
      start: _TimelineFixture.start,
      end: const Duration(seconds: 10),
      sourceFrame: testSourceFrame,
    );
    const window = (start: Duration(seconds: 4), end: Duration(seconds: 16));
    final duration = map.timelineDuration(_TimelineFixture.duration);
    final positions = <List<Duration>>[];
    final loaded = List<Uint8List?>.filled(8, png);
    Future<void> show(List<Uint8List?> frames) => timeline.mount(
      tester,
      window: window,
      fullDuration: duration,
      timeMap: map,
      onEdited: positions.add,
      frameWindow:
          timeline.requests.lastOrNull ??
          fullTimeline(_TimelineFixture.duration),
      framePositions: positions.lastOrNull,
      frames: frames,
    );
    await show(loaded);
    expect(timeline.requests, [(start: window.start, end: duration)]);
    expect(positions.single, everyElement(lessThan(_TimelineFixture.duration)));
    expect(positions.single.last, greaterThan(map.end));
    final end = timeline.point(tester, duration - window.start);
    final margin = find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          widget.message ==
              'Not in your video · Drag the handles to include it',
    );
    expect(tester.getRect(margin).right, closeTo(end.dx, .01));
    await tester.tapAt(tester.getCenter(margin));
    expect(timeline.seeks.single, const Duration(seconds: 10));
    void checkStrip() {
      expect(find.byType(Image), findsNWidgets(8));
      expect(
        tester.getRect(find.byType(Image).last).right,
        closeTo(end.dx, .01),
      );
    }

    checkStrip();
    await show(const []);
    checkStrip();
    await show(List.filled(8, null));
    checkStrip();
    await show(loaded);
    checkStrip();
  });

  testWidgets('a window past all footage cancels a pending thumbnail request', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    Future<void> show(int start) => timeline.mount(
      tester,
      window: (
        start: Duration(seconds: start),
        end: const Duration(seconds: 15),
      ),
      frames: List.filled(8, png),
    );
    await show(0);
    await show(4);
    await show(13);
    await tester.pump(const Duration(milliseconds: 250));
    expect(timeline.requests, [fullTimeline(_TimelineFixture.duration)]);
    expect(find.byType(Image), findsNothing);
    expect(find.bySemanticsLabel('Trim end marker'), findsNothing);
    await tester.tap(find.byType(ClipTimeline));
    expect(timeline.seeks, isEmpty);
  });

  testWidgets('the last loaded strip stays visible while a pause is resized', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    final loaded = List<Uint8List?>.filled(8, png);
    await timeline.mount(tester, frames: loaded);
    expect(find.byType(Image), findsNWidgets(8));
    final requests = <List<Duration>>[];
    final map = TimeMap(
      layers: [
        Caption(
          id: 1,
          text: 'Pause',
          start: const Duration(seconds: 5),
          end: const Duration(seconds: 6),
          timing: TimeEdit.defaults(TimeKind.pause),
        ),
      ],
      start: _TimelineFixture.start,
      end: const Duration(seconds: 8),
      sourceFrame: testSourceFrame,
    );
    await timeline.mount(
      tester,
      frames: loaded,
      timeMap: map,
      onEdited: requests.add,
    );
    expect(find.byType(Image), findsNWidgets(8));
    await tester.pump(const Duration(milliseconds: 250));
    await timeline.mount(
      tester,
      timeMap: map,
      framePositions: requests.single,
      frames: List.filled(8, null),
    );
    expect(find.byType(Image), findsNWidgets(8));
  });

  testWidgets(
    'same-length edits replace filmstrip samples without remapping taps',
    (tester) async {
      final timeline = _TimelineFixture();
      final requests = <List<Duration>>[];
      Future<void> show(int anchor) => timeline.mount(
        tester,
        timeMap: TimeMap(
          layers: [
            Caption(
              id: 1,
              text: 'Pause',
              start: Duration(seconds: anchor),
              end: Duration(seconds: anchor + 1),
              timing: const TimeEdit(
                kind: TimeKind.pause,
                hold: Duration(seconds: 3),
              ),
            ),
          ],
          start: _TimelineFixture.start,
          end: const Duration(seconds: 6),
          sourceFrame: testSourceFrame,
        ),
        onEdited: requests.add,
      );
      await show(4);
      expect(
        requests.single.where((t) => t == const Duration(seconds: 4)),
        hasLength(2),
      );
      await show(4);
      await tester.pump(const Duration(milliseconds: 250));
      expect(requests, hasLength(1));
      await show(5);
      await tester.pump(const Duration(milliseconds: 250));
      expect(requests, hasLength(2));
      expect(
        requests.last.where((t) => t == const Duration(seconds: 5)),
        hasLength(2),
      );
      await tester.tapAt(timeline.point(tester, const Duration(seconds: 7)));
      expect(timeline.seeks, [const Duration(seconds: 7)]);
    },
  );

  testWidgets('thumbnail density follows the settled width of the track', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(3200, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final timeline = _TimelineFixture();
    final counts = <int>[];
    Future<void> resize(double width) => timeline.mount(
      tester,
      width: width + 2 * ClipTimeline.trackInset,
      onThumbnailCountChanged: counts.add,
    );

    await resize(1024);
    expect(counts, [16]);
    await resize(1280);
    await tester.pump(const Duration(milliseconds: 100));
    await resize(1536);
    await tester.pump(const Duration(milliseconds: 150));
    expect(counts, [16]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(counts, [16, 24]);

    await resize(1540);
    await tester.pump(const Duration(milliseconds: 300));
    expect(counts, [16, 24]);
    await resize(3000);
    await tester.pump(const Duration(milliseconds: 300));
    await resize(400);
    await tester.pump(const Duration(milliseconds: 300));
    expect(counts, [16, 24, 32, 8]);
    await tester.tapAt(timeline.point(tester, const Duration(seconds: 6)));
    expect(timeline.seeks.single, const Duration(seconds: 6));
  });

  testWidgets('portrait and square videos fit more tiles on the same track', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(3200, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final timeline = _TimelineFixture();
    final counts = <int>[];
    Future<void> show(int width, int height, {double track = 1024}) async {
      await timeline.mount(
        tester,
        width: track + 2 * ClipTimeline.trackInset,
        frameSize: (width: width, height: height),
        onThumbnailCountChanged: counts.add,
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    await show(1920, 1080);
    await show(1080, 1080);
    await show(720, 960);
    await show(1080, 1920);
    expect(counts, [16, 20, 27, 36]);
    await tester.tapAt(timeline.point(tester, const Duration(seconds: 6)));
    expect(timeline.seeks.single, const Duration(seconds: 6));
    await show(1080, 1920, track: 1536);
    await show(1080, 1920, track: 3000);
    expect(counts.skip(4), [54, 64]);
  });

  testWidgets('low frame rates limit the tile count to available frames', (
    tester,
  ) async {
    final counts = <int>[];
    await _TimelineFixture().mount(
      tester,
      frameRate: 0.5,
      onThumbnailCountChanged: counts.add,
    );
    expect(counts, [6]);
  });

  testWidgets('clicking a trim handle only seeks to its marker', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);

    final mouse = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.start, offset: 4),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.moveBy(const Offset(2, 5));
    expect(timeline.seeks, isEmpty);
    expect(timeline.previews, isEmpty);

    await mouse.up();
    await tester.tapAt(
      timeline.point(tester, _TimelineFixture.end, offset: -5),
      kind: PointerDeviceKind.mouse,
    );
    expect(timeline.seeks, [_TimelineFixture.start, _TimelineFixture.end]);
    expect(timeline.startChanges, isEmpty);
    expect(timeline.endChanges, isEmpty);
    expect(timeline.previews, isEmpty);

    const filmstripPosition = Duration(seconds: 6);
    await tester.tapAt(timeline.point(tester, filmstripPosition));
    expect(timeline.seeks.last, filmstripPosition);
  });

  testWidgets('a click on a trim grip gives the arrow keys to the playhead', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);
    await tester.tapAt(
      timeline.point(tester, _TimelineFixture.end, offset: -5),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(timeline.seeks, [_TimelineFixture.end]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(timeline.steps, [(TimelineTarget.playhead, 1)]);
  });

  testWidgets('Escape rolls back a trim drag until the pointer is released', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);
    final mouse = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.start),
    );
    await mouse.moveBy(const Offset(20, 0));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await mouse.moveBy(const Offset(20, 0));
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(timeline.gestures, ['begin', 'cancel']);
    expect(timeline.startChanges, hasLength(1));
    expect(timeline.previews, isEmpty);
  });

  testWidgets('removing the track cancels the in-progress trim exactly once', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);
    final mouse = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.end),
    );
    await mouse.moveBy(const Offset(-20, 0));
    await tester.pumpWidget(const SizedBox());
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(timeline.gestures, ['begin', 'cancel']);
    expect(timeline.previews, isEmpty);
  });

  testWidgets(
    'a changing output duration does not move a released trim twice',
    (tester) async {
      final timeline = _TimelineFixture();
      await timeline.mount(tester);
      final pointer = await tester.startGesture(
        timeline.point(tester, _TimelineFixture.end),
      );
      await pointer.moveTo(timeline.point(tester, const Duration(seconds: 8)));
      await timeline.mount(tester, fullDuration: const Duration(seconds: 16));
      await pointer.up();
      expect(timeline.endChanges, [const Duration(seconds: 8)]);
    },
  );

  testWidgets('a trim drag previews after idle and again on release', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);

    final mouse = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.start),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(25, 0));
    expect(timeline.startChanges.single, greaterThan(_TimelineFixture.start));
    await tester.pump(const Duration(milliseconds: 80));
    await mouse.moveBy(const Offset(0, 4));
    await tester.pump(const Duration(milliseconds: 119));
    expect(timeline.previews, isEmpty);
    expect(timeline.startChanges, hasLength(1));

    await tester.pump(const Duration(milliseconds: 1));
    expect(timeline.previews, ['start']);
    await tester.pump(const Duration(milliseconds: 200));
    expect(timeline.previews, ['start']);

    await mouse.moveBy(const Offset(10, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await mouse.moveBy(const Offset(10, 0));
    await tester.pump(const Duration(milliseconds: 199));
    expect(timeline.previews, ['start']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(timeline.previews, ['start', 'start']);

    await mouse.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(timeline.previews, ['start', 'start', 'start']);
    expect(timeline.gestures, ['begin', 'end']);
    expect(timeline.seeks, isEmpty);
  });

  testWidgets('moving past a clamped handle does not delay the preview', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester, minimumRange: const Duration(seconds: 2));

    final mouse = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.start),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(timeline.point(tester, const Duration(seconds: 8)));
    expect(timeline.startChanges, [const Duration(seconds: 7)]);
    await tester.pump(const Duration(milliseconds: 60));
    await mouse.moveTo(timeline.point(tester, const Duration(seconds: 9)));
    await tester.pump(const Duration(milliseconds: 139));
    expect(timeline.startChanges, [const Duration(seconds: 7)]);
    expect(timeline.previews, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(timeline.previews, ['start']);

    await mouse.up();
    expect(timeline.previews, ['start', 'start']);
  });

  testWidgets(
    'the end handle uses its own callback and clears canceled timers',
    (tester) async {
      final timeline = _TimelineFixture();
      await timeline.mount(tester);

      Future<TestGesture> dragEnd() async {
        final mouse = await tester.startGesture(
          timeline.point(tester, _TimelineFixture.end),
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveBy(const Offset(-25, 0));
        return mouse;
      }

      final released = await dragEnd();
      expect(timeline.endChanges.single, lessThan(_TimelineFixture.end));
      await released.up();
      expect(timeline.previews, ['end']);
      await tester.pump(const Duration(milliseconds: 200));
      expect(timeline.previews, ['end']);

      final canceled = await dragEnd();
      await canceled.cancel();
      await tester.pump(const Duration(milliseconds: 200));
      expect(timeline.previews, ['end']);

      final disabled = await dragEnd();
      await timeline.mount(tester, enabled: false);
      await tester.pump(const Duration(milliseconds: 200));
      await disabled.up();
      expect(timeline.previews, ['end']);
      expect(timeline.startChanges, isEmpty);
      expect(timeline.seeks, isEmpty);
    },
  );

  for (final (name, position, direction) in [
    ('away from a handle', const Duration(seconds: 6), 1),
    ('on the start handle', _TimelineFixture.start, 1),
    ('on the end handle', _TimelineFixture.end, -1),
  ]) {
    testWidgets('dragging the playhead knob $name scrubs', (tester) async {
      final timeline = _TimelineFixture();
      await timeline.mount(tester, position: position);
      final mouse = await tester.startGesture(
        timeline.point(tester, position, ruler: true),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(Offset(20.0 * direction, 0));
      await mouse.up();
      expect(timeline.startChanges, isEmpty);
      expect(timeline.endChanges, isEmpty);
      expect(timeline.gestures, isEmpty);
      expect(timeline.seeks, isNotEmpty);
      expect(
        (timeline.seeks.last - position) * direction,
        greaterThan(Duration.zero),
      );
    });
  }

  testWidgets('a trim handle reacts only to its own grip', (tester) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);
    final near = timeline.point(tester, _TimelineFixture.start, offset: 10);
    final mouse = await tester.startGesture(
      near,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(20, 0));
    await mouse.up();
    expect(timeline.startChanges, isEmpty);
    expect(timeline.seeks.first, greaterThan(_TimelineFixture.start));
    final grip = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.start, offset: 7),
      kind: PointerDeviceKind.mouse,
    );
    await grip.moveBy(const Offset(20, 0));
    await grip.up();
    expect(timeline.startChanges, isNotEmpty);
  });

  testWidgets('clicking the filmstrip lets the arrow keys step the playhead', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);
    await tester.tapAt(
      timeline.point(tester, const Duration(seconds: 6)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(timeline.steps, [
      (TimelineTarget.playhead, 1),
      (TimelineTarget.playhead, -1),
    ]);
  });

  testWidgets('time edits are labelled on the filmstrip with plain hints', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    final map = TimeMap(
      layers: [
        Caption(
          id: 1,
          text: 'Slow',
          start: const Duration(seconds: 4),
          end: const Duration(milliseconds: 4500),
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
        Caption(
          id: 4,
          text: 'Freeze',
          start: const Duration(seconds: 5),
          end: const Duration(milliseconds: 5500),
          timing: TimeEdit.defaults(TimeKind.freezeFrame),
        ),
        Caption(
          id: 2,
          text: 'Replay',
          start: const Duration(seconds: 6),
          end: const Duration(seconds: 7),
          timing: TimeEdit.defaults(TimeKind.replay),
        ),
        Caption(
          id: 3,
          text: 'Pause',
          start: const Duration(seconds: 8),
          end: const Duration(seconds: 8) + TimeKind.pause.duration,
          timing: TimeEdit.defaults(TimeKind.pause),
        ),
      ],
      start: _TimelineFixture.start,
      end: _TimelineFixture.end,
      sourceFrame: testSourceFrame,
    );
    await timeline.mount(tester, width: 1200, timeMap: map);
    for (final label in [
      '0.5×',
      'Freeze & Skip 1 s',
      'Replay 1/2',
      'Replay 2/2',
      'Pause 1 s',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    final pause = tester.widget<Tooltip>(
      find.ancestor(of: find.text('Pause 1 s'), matching: find.byType(Tooltip)),
    );
    expect(pause.message, contains('Pause 1 s · '));
    expect(pause.message, contains('snap to the edges'));
    final slow = tester.widget<Tooltip>(
      find.ancestor(of: find.text('0.5×'), matching: find.byType(Tooltip)),
    );
    expect(slow.message, isNot(contains('snap')));
    // Both dimmed margins explain themselves.
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            w.message == 'Not in your video · Drag the handles to include it',
      ),
      findsNWidgets(2),
    );
    expect(find.bySemanticsLabel(RegExp(r'^Replay 2/2 · ')), findsOneWidget);
  });

  testWidgets('a band that starts before a zoomed view keeps its label in '
      'view', (tester) async {
    final map = TimeMap(
      layers: [
        Caption(
          id: 1,
          text: 'Slow',
          start: const Duration(seconds: 4),
          end: const Duration(seconds: 7),
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
      ],
      start: _TimelineFixture.start,
      end: _TimelineFixture.end,
      sourceFrame: testSourceFrame,
    );
    // The Slow Motion plays from 4 s to 10 s on the ruler. The view shows
    // 6-9 s.
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: TimelineViewport(
                window: (
                  start: const Duration(seconds: 6),
                  end: const Duration(seconds: 9),
                ),
                child: ClipTimeline(
                  duration: const Duration(seconds: 15),
                  timeMap: map,
                  start: _TimelineFixture.start,
                  end: map.timelineEnd,
                  position: Duration.zero,
                  thumbnails: const [],
                  enabled: true,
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
      ),
    );
    final label = find.text('0.5×');
    expect(label, findsOneWidget);
    final strip = tester.getRect(find.byType(ClipTimeline));
    expect(tester.getRect(label).left, greaterThanOrEqualTo(strip.left));
  });

  testWidgets('a dragged trim handle stays under the pointer until release', (
    tester,
  ) async {
    // Across a time edit the new cut lands on a different ruler position.
    var start = _TimelineFixture.start;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: StatefulBuilder(
                builder: (context, setState) => ClipTimeline(
                  duration: _TimelineFixture.duration,
                  start: start,
                  end: _TimelineFixture.end,
                  position: Duration.zero,
                  thumbnails: const [],
                  enabled: true,
                  onStart: (value) => setState(
                    () => start = value - const Duration(seconds: 1),
                  ),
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
      ),
    );
    final timeline = _TimelineFixture();
    final handle = find.bySemanticsLabel('Trim start marker');
    final mouse = await tester.startGesture(
      timeline.point(tester, _TimelineFixture.start),
      kind: PointerDeviceKind.mouse,
    );
    final pointer = timeline.point(tester, const Duration(seconds: 6));
    await mouse.moveTo(pointer);
    await tester.pump();
    expect(start, const Duration(seconds: 5));
    expect(tester.getCenter(handle).dx, closeTo(pointer.dx, 1));
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.getCenter(handle).dx,
      closeTo(timeline.point(tester, const Duration(seconds: 5)).dx, 1),
    );
  });
}

class _TimelineFixture {
  static const duration = Duration(seconds: 12);
  static const start = Duration(seconds: 3);
  static const end = Duration(seconds: 9);

  final seeks = <Duration>[];
  final startChanges = <Duration>[];
  final endChanges = <Duration>[];
  final previews = <String>[];
  final gestures = <String>[];
  final steps = <(TimelineTarget, int)>[];
  final requests = <TimelineWindow>[];

  Future<void> mount(
    WidgetTester tester, {
    bool enabled = true,
    double width = 400,
    Duration fullDuration = duration,
    TimelineWindow? window,
    TimelineWindow? frameWindow,
    ({int width, int height})? frameSize,
    double? frameRate,
    ValueChanged<int>? onThumbnailCountChanged,
    TimeMap? timeMap,
    List<Duration>? framePositions,
    List<Uint8List?> frames = const [],
    bool hasAudio = false,
    SourceWaveform? waveform,
    bool sourceMuted = false,
    ValueChanged<List<Duration>>? onEdited,
    Duration minimumRange = Duration.zero,
    Duration position = Duration.zero,
  }) {
    final strip = ClipTimeline(
      duration: fullDuration,
      frameSize: frameSize,
      frameRate: frameRate,
      timeMap: timeMap,
      onEditedThumbnailsRequested: (positions, view) {
        requests.add(view);
        onEdited?.call(positions);
      },
      onThumbnailsRequested: (count, view) {
        requests.add(view);
        onThumbnailCountChanged?.call(count);
      },
      start: start,
      end: end,
      position: position,
      thumbnails: frames,
      hasAudio: hasAudio,
      waveform: waveform,
      sourceMuted: sourceMuted,
      framePositions: framePositions,
      frameWindow: frameWindow,
      enabled: enabled,
      onStart: startChanges.add,
      onTrimBegin: () => gestures.add('begin'),
      onTrimEnd: () => gestures.add('end'),
      onTrimCancel: () => gestures.add('cancel'),
      onEnd: endChanges.add,
      onSeek: seeks.add,
      onStep: (target, direction) => steps.add((target, direction)),
      onPreviewStart: () => previews.add('start'),
      onPreviewEnd: () => previews.add('end'),
      minimumRange: minimumRange,
    );
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: window == null
                  ? strip
                  : TimelineViewport(window: window, child: strip),
            ),
          ),
        ),
      ),
    );
  }

  Offset point(
    WidgetTester tester,
    Duration time, {
    double offset = 0,
    bool ruler = false,
  }) {
    final bounds = tester.getRect(find.byType(ClipTimeline));
    const trackPadding = 9.0;
    final fraction = time.inMilliseconds / duration.inMilliseconds;
    return Offset(
      bounds.left +
          trackPadding +
          (bounds.width - 2 * trackPadding) * fraction +
          offset,
      // The playhead knob sits in the ruler band above the frames.
      ruler ? bounds.top + 4 : bounds.center.dy,
    );
  }
}
