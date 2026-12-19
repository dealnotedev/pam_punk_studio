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

void main() {
  testWidgets('the last loaded strip stays visible while a pause is resized', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAECAIAAAA8r+mnAAAACXBIWXMAAAABAAAAAQBPJcTWAAAAEklEQVR4nGP4y8CAFWEXJUsCAE2eH6EtU7PFAAAAAElFTkSuQmCC',
    );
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

  Future<void> mount(
    WidgetTester tester, {
    bool enabled = true,
    double width = 400,
    Duration fullDuration = duration,
    ({int width, int height})? frameSize,
    double? frameRate,
    ValueChanged<int>? onThumbnailCountChanged,
    TimeMap? timeMap,
    List<Duration>? framePositions,
    List<Uint8List?> frames = const [],
    ValueChanged<List<Duration>>? onEdited,
    Duration minimumRange = Duration.zero,
  }) {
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
              child: ClipTimeline(
                duration: fullDuration,
                frameSize: frameSize,
                frameRate: frameRate,
                timeMap: timeMap,
                onEditedThumbnailsRequested: (positions, _) =>
                    onEdited?.call(positions),
                onThumbnailsRequested: (count, _) =>
                    onThumbnailCountChanged?.call(count),
                start: start,
                end: end,
                position: Duration.zero,
                thumbnails: frames,
                framePositions: framePositions,
                enabled: enabled,
                onStart: startChanges.add,
                onTrimBegin: () => gestures.add('begin'),
                onTrimEnd: () => gestures.add('end'),
                onTrimCancel: () => gestures.add('cancel'),
                onEnd: endChanges.add,
                onSeek: seeks.add,
                onStep: (_, _) {},
                onPreviewStart: () => previews.add('start'),
                onPreviewEnd: () => previews.add('end'),
                minimumRange: minimumRange,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Offset point(WidgetTester tester, Duration time, {double offset = 0}) {
    final bounds = tester.getRect(find.byType(ClipTimeline));
    const trackPadding = 9.0;
    final fraction = time.inMilliseconds / duration.inMilliseconds;
    return Offset(
      bounds.left +
          trackPadding +
          (bounds.width - 2 * trackPadding) * fraction +
          offset,
      bounds.center.dy,
    );
  }
}
