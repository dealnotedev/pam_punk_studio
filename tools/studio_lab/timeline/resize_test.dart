// Run with flutter test --no-pub -r expanded tools/studio_lab/timeline/resize_test.dart
// Add --dart-define=CHECK_RESIZE_STABILITY=true to assert the measured behavior.
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_timeline.dart';
import 'package:pam_punk_studio/src/editor/filmstrip_layout.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);
  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;
  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}

const _strict = bool.fromEnvironment('CHECK_RESIZE_STABILITY');
Duration _time(double seconds) =>
    Duration(microseconds: (seconds * 1e6).round());
double _seconds(Duration d) => d.inMicroseconds / 1e6;

Future<CaptionController> _mount(
  WidgetTester tester,
  double duration,
  double playhead,
  bool follow,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 620);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = CaptionController(store: _Store());
  addTearDown(controller.dispose);
  await controller.open(
    VideoInfo(
      path: 'sample.mp4',
      duration: _time(duration),
      hasAudio: true,
      averageFrameRate: 30,
    ),
  );
  final clock = ValueNotifier(_time(playhead));
  addTearDown(clock.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 280,
            child: ListenableBuilder(
              listenable: Listenable.merge([controller, clock]),
              builder: (context, _) => EditingTimeline(
                controller: controller,
                onTool: (_) {},
                trimOpen: false,
                onSelect: (layer) => controller.select(layer.id),
                onInspect: (_) {},
                onInspectGroup: () {},
                onSeek: (value) {
                  if (follow) clock.value = value;
                },
                filmstrip: ClipTimeline(
                  duration: controller.timelineDuration,
                  timeMap: controller.timeMap.plan == null
                      ? null
                      : controller.timeMap,
                  position: clock.value,
                  start: Duration.zero,
                  end: controller.timelineDuration,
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
      ),
    ),
  );
  return controller;
}

void main() {
  const slow = TimeEdit(kind: TimeKind.slowMotion, speed: .5);
  const fast = TimeEdit(kind: TimeKind.speedUp, speed: 2);
  const faster = TimeEdit(kind: TimeKind.speedUp, speed: 4);
  const ramp = TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 2);

  void measure(
    String name,
    TimeEdit edit,
    double delta, {
    double duration = 12,
    double start = 3,
    double end = 5,
    double playhead = 0,
    bool left = false,
    bool zoom = false,
    bool tail = false,
    bool neighbor = false,
    bool expectContact = false,
    int dwell = 0,
    bool follow = false,
  }) {
    testWidgets(name, (tester) async {
      final c = await _mount(tester, duration, playhead, follow);
      if (neighbor) {
        expect(
          c.addTime(
            timing: const TimeEdit(kind: TimeKind.reverse),
            start: _time(5),
            end: _time(6),
          ),
          isTrue,
        );
      }
      expect(
        c.addTime(timing: edit, start: _time(start), end: _time(end)),
        isTrue,
      );
      await tester.pumpAndSettle();
      final before = c.selected!;
      final strip = tester.getRect(find.byType(ClipTimeline));
      final width = strip.width - 2 * ClipTimeline.trackInset;
      TimelineWindow window() =>
          tester.widget<TimelineViewport>(find.byType(TimelineViewport)).window;
      if (zoom) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: Offset(
              tail
                  ? strip.right - ClipTimeline.trackInset
                  : strip.left + ClipTimeline.trackInset,
              strip.center.dy,
            ),
            scrollDelta: const Offset(0, -120),
          ),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(window().span, lessThan(c.timelineDuration));
      }
      final edge = find.bySemanticsLabel(
        'Time edit ${left ? 'start' : 'end'} · ${edit.kind.label}',
      );
      final initial = window();
      final at = tester.getCenter(edge);
      final dx = delta / _seconds(initial.span) * width;
      final drag = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
      await drag.moveBy(Offset(dx, 0));
      await tester.pump();
      final moved = tester.getCenter(edge).dx;
      final change = c.timelineDuration;
      final trace = <TimelineWindow>[window()];
      final handles = <double>[moved];
      for (var i = 0; i < dwell; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        trace.add(window());
        handles.add(tester.getCenter(edge).dx);
      }
      final during = window();
      final x = tester.getCenter(edge).dx;
      final bounds = c.selectionBounds()!;
      double? gap;
      if (neighbor) {
        final next = c.layers.singleWhere(
          (e) => e.timing?.kind == TimeKind.reverse,
        );
        gap = _seconds(c.timeMap.timelineSpans(next).first.start - bounds.end);
      }
      final guide = find
          .textContaining('Snapped to Reverse')
          .evaluate()
          .isNotEmpty;
      // A viewport extending past the media cannot be sampled in full.
      final positions = FilmstripLayout(c.timeMap, during, 12, 30).positions;
      final invalid = positions
          .where((t) => t.isNegative || t >= c.duration)
          .length;
      final lastDuration = c.timelineDuration;
      await drag.up();
      await tester.pumpAndSettle();
      final after = window();
      final capturedDuration = c.timelineDuration;
      final jump = tester.getCenter(edge).dx - x;
      String view(TimelineWindow w) =>
          '${_seconds(w.start)}..${_seconds(w.end)}';
      String px(double v) => v.toStringAsFixed(2);
      debugPrint(
        'RESIZE $name | W=$width | ${view(initial)} -> ${view(during)} -> ${view(after)} '
        '| deltaPx=${px(dx)} errorPx=${px(moved - at.dx - dx)} releasePx=${px(jump)} '
        '| length=${_seconds(change)}->${_seconds(c.timelineDuration)} '
        '| ticks=${_seconds(during.tickStep(width))}->${_seconds(after.tickStep(width))} '
        '| gap=$gap guide=$guide outside=$invalid/12',
      );
      if (dwell > 0) {
        debugPrint(
          'DWELL $name starts=${trace.map((w) => _seconds(w.start)).join(",")} x=${handles.map(px).join(",")}',
        );
      }
      expect(c.selected, isNot(before));
      expect(during.span, initial.span);
      c.undo();
      await tester.pumpAndSettle();
      expect(c.selected, before);
      await c.flush();
      if (_strict) {
        expect(invalid, 0, reason: 'Only request frames inside the recording.');
        for (final w in trace) {
          expect(w.start, greaterThanOrEqualTo(Duration.zero));
        }
        if (expectContact) {
          expect(guide, isTrue, reason: 'Name the neighbor at exact contact.');
        }
        if (gap != null && guide) {
          expect(
            gap,
            closeTo(0, .001),
            reason: 'The indicated neighbor must actually touch.',
          );
        }
        expect(
          capturedDuration,
          lastDuration,
          reason:
              'Releasing a stationary pointer should not edit another frame.',
        );
        expect(
          jump.abs(),
          lessThanOrEqualTo(1.0),
          reason: 'The handle must stay where it was released.',
        );
        expect(
          after,
          during,
          reason: 'Releasing a speed handle should not move the viewport.',
        );
      }
    });
  }

  measure('slow', slow, 1.4);
  measure('playhead', slow, 1.4, playhead: 2);
  measure('seek feedback', slow, 1.4, follow: true);
  measure('zoom', slow, 1.4, zoom: true);
  measure('left', slow, 1.4, left: true);
  measure(
    'left eighth',
    const TimeEdit(kind: TimeKind.slowMotion, speed: .125),
    .5,
    left: true,
  );
  measure('fast', fast, 1);
  measure('fast 4x', faster, 1);
  measure('ramp', ramp, 1);
  measure('reverse control', const TimeEdit(kind: TimeKind.reverse), 1);
  measure('ticks', slow, 1, duration: 10, end: 4.5);
  measure('zoom at tail', fast, 1, zoom: true, tail: true);
  measure('zoom wider than result', faster, 1, zoom: true, tail: true);
  measure('neighbor slow', slow, 1, start: 2, end: 4, neighbor: true);
  measure('neighbor fast', fast, 1, start: 2, end: 4, neighbor: true);
  measure(
    'contact slow',
    slow,
    2,
    start: 2,
    end: 4,
    neighbor: true,
    expectContact: true,
  );
  measure(
    'contact fast',
    fast,
    .5,
    start: 2,
    end: 4,
    neighbor: true,
    expectContact: true,
  );
  measure('shorten odd', fast, 7.9, start: 2, end: 4, dwell: 9);
  measure('shorten at edge', fast, 7.9, start: 2, end: 4, dwell: 10);
  measure('dwell', slow, 2.8, start: 6, end: 9, dwell: 10);
}
