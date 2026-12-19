import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/timecode.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_timeline.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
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

/// Trims a 60 s recording the way the editor does: a drag keeps the ruler it
/// started on and records the new cut when the pointer is released.
class _Trim {
  _Trim({this.minimumRange = Duration.zero});

  final Duration minimumRange;
  late CaptionController controller;
  TimeMap? _clock;
  ({Duration start, Duration end})? _pending;
  final _moves = ValueNotifier(0);

  ({Duration start, Duration end}) get _cut =>
      _pending ??
      (start: controller.framing.start, end: controller.framing.end);

  /// Where a handle at [position] sets the cut, as the editor's trimEdge.
  Duration _edge(TimelineTarget target, Duration position) => trimEdgeAt(
    target,
    position,
    ruler: _clock ?? controller.timeMap,
    layers: controller.layers,
    duration: controller.duration,
    minimumRange: minimumRange,
  );

  void _trim({Duration? start, Duration? end}) {
    if (_clock == null) return;
    _pending = (
      start: start == null ? _cut.start : _edge(TimelineTarget.start, start),
      end: end == null ? _cut.end : _edge(TimelineTarget.end, end),
    );
    _moves.value++;
  }

  Future<void> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 620);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    controller = CaptionController(store: _MemoryStore());
    addTearDown(controller.dispose);
    addTearDown(_moves.dispose);
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 60),
        hasAudio: true,
      ),
    );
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
                listenable: Listenable.merge([controller, _moves]),
                builder: (context, _) {
                  final frozen = _clock;
                  final map = frozen ?? controller.timeMap;
                  final cut = _cut;
                  return EditingTimeline(
                    controller: controller,
                    onTool: (_) {},
                    trimOpen: false,
                    onSelect: (layer) => controller.select(layer.id),
                    onInspect: (_) {},
                    onInspectGroup: () {},
                    onSeek: (_) {},
                    filmstrip: ClipTimeline(
                      duration:
                          controller.duration + (map.timelineEnd - map.end),
                      timeMap: map.plan == null ? null : map,
                      position: const Duration(seconds: 40),
                      start: frozen?.timelinePosition(cut.start) ?? cut.start,
                      end: frozen?.timelinePosition(cut.end) ?? map.timelineEnd,
                      enabled: true,
                      thumbnails: const [],
                      minimumRange: minimumRange,
                      trimEdge: _edge,
                      onTrimBegin: () {
                        _clock = map;
                        controller.beginGesture();
                      },
                      onTrimEnd: () {
                        _clock = null;
                        final cut = _cut;
                        _pending = null;
                        controller.setFraming(
                          start: cut.start,
                          end: cut.end,
                          crop: null,
                        );
                        controller.endGesture();
                      },
                      onTrimCancel: () {
                        _clock = null;
                        _pending = null;
                        controller.cancelGesture();
                      },
                      onStart: (value) => _trim(start: value),
                      onEnd: (value) => _trim(end: value),
                      onSeek: (_) {},
                      onStep: (_, _) {},
                      onPreviewStart: () {},
                      onPreviewEnd: () {},
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  void add(TimeEdit edit, {Duration at = const Duration(seconds: 10)}) {
    controller.addTime(timing: edit, start: at, end: at + edit.kind.duration);
    controller.select(null);
  }

  /// The ruler position of [time] and the vertical center of the frames.
  Future<({double Function(Duration) x, double y})> axis(
    WidgetTester tester,
  ) async {
    await tester.pumpAndSettle();
    final ruler = tester
        .widget<TimelineViewport>(find.byType(TimelineViewport))
        .window;
    final strip = tester.getRect(find.byType(ClipTimeline));
    final track = strip.width - 2 * ClipTimeline.trackInset;
    return (
      x: (Duration time) =>
          strip.left + ClipTimeline.trackInset + track * ruler.fraction(time),
      y: strip.center.dy,
    );
  }

  double handle(WidgetTester tester, String label) =>
      tester.getCenter(find.bySemanticsLabel(label)).dx;
}

void main() {
  testWidgets('the start handle stays under the pointer across slow motion', (
    tester,
  ) async {
    final trim = _Trim();
    await trim.mount(tester);
    trim.add(
      TimeEdit.defaults(TimeKind.slowMotion),
      at: const Duration(seconds: 2),
    );
    final (:x, :y) = await trim.axis(tester);
    // Slow Motion 0.5x over 2.0-3.25 s fills 2.0-4.5 s on the ruler.
    expect(
      tester.widget<TimelineViewport>(find.byType(TimelineViewport)).window,
      fullTimeline(const Duration(milliseconds: 61250)),
    );
    final drag = await tester.startGesture(
      Offset(x(Duration.zero), y),
      kind: PointerDeviceKind.mouse,
    );
    for (final seconds in [3, 4]) {
      final pointer = x(Duration(seconds: seconds));
      await drag.moveTo(Offset(pointer, y));
      await tester.pump();
      expect(trim.handle(tester, 'Trim start marker'), closeTo(pointer, 1));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(trim.controller.framing.start, const Duration(seconds: 3));
    await trim.controller.flush();
  });

  testWidgets('ending the clip inside a pause keeps the whole pause', (
    tester,
  ) async {
    final trim = _Trim();
    await trim.mount(tester);
    trim.add(const TimeEdit(kind: TimeKind.pause, hold: Duration(seconds: 2)));
    final (:x, :y) = await trim.axis(tester);
    expect(trim.controller.timeMap.timelineEnd, const Duration(seconds: 62));
    final drag = await tester.startGesture(
      Offset(x(const Duration(seconds: 62)), y),
      kind: PointerDeviceKind.mouse,
    );
    // The handle shows where the clip will end before the release.
    await drag.moveTo(Offset(x(const Duration(milliseconds: 10800)), y));
    await tester.pump();
    final during = trim.handle(tester, 'Trim end marker');
    expect(during, closeTo(x(const Duration(seconds: 12)), 1));
    await drag.up();
    await tester.pumpAndSettle();
    expect(trim.controller.timeMap.plan, isNotNull);
    expect(
      trim.controller.timeMap.timelineEnd - const Duration(seconds: 12),
      lessThan(const Duration(milliseconds: 1)),
    );
    expect(trim.handle(tester, 'Trim end marker'), closeTo(during, 1));
    await trim.controller.flush();
  });

  testWidgets('ending the clip inside a freeze keeps the whole hold', (
    tester,
  ) async {
    final trim = _Trim();
    await trim.mount(tester);
    trim.add(TimeEdit.defaults(TimeKind.freezeFrame));
    final (:x, :y) = await trim.axis(tester);
    // A 0.5 s span held for 1 s fills 10.0-11.0 s on the ruler.
    expect(
      trim.controller.timeMap.timelineEnd,
      const Duration(milliseconds: 60500),
    );
    final drag = await tester.startGesture(
      Offset(x(const Duration(milliseconds: 60500)), y),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(Offset(x(const Duration(milliseconds: 10400)), y));
    await tester.pump();
    final during = trim.handle(tester, 'Trim end marker');
    expect(during, closeTo(x(const Duration(seconds: 11)), 1));
    await drag.up();
    await tester.pumpAndSettle();
    expect(trim.controller.framing.end, const Duration(milliseconds: 10500));
    expect(trim.controller.timeMap.timelineEnd, const Duration(seconds: 11));
    expect(trim.handle(tester, 'Trim end marker'), closeTo(during, 1));
    await trim.controller.flush();
  });

  testWidgets('the shortest clip stops a dragged start before a repeat', (
    tester,
  ) async {
    final trim = _Trim(minimumRange: const Duration(milliseconds: 100));
    await trim.mount(tester);
    // A Replay over 10-10.9 s ends the cut and plays at 10-11.8 s.
    trim.add(TimeEdit.defaults(TimeKind.replay));
    trim.controller.setFraming(
      start: Duration.zero,
      end: const Duration(milliseconds: 10900),
      crop: null,
    );
    final (:x, :y) = await trim.axis(tester);
    expect(
      trim.controller.timeMap.timelineEnd,
      const Duration(milliseconds: 11800),
    );
    final drag = await tester.startGesture(
      Offset(x(Duration.zero), y),
      kind: PointerDeviceKind.mouse,
    );
    // Dragged far past the end, the start would stop 100 ms before it,
    // inside the Replay. It shows at the Replay's start instead.
    await drag.moveTo(Offset(x(const Duration(seconds: 30)), y));
    await tester.pump();
    final during = trim.handle(tester, 'Trim start marker');
    expect(during, closeTo(x(const Duration(seconds: 10)), 1));
    expect(
      find.semantics.byLabel('Trim start marker').evaluate().single,
      isSemantics(value: '00:10.000'),
    );
    await drag.up();
    await tester.pumpAndSettle();
    expect(trim.controller.framing.start, const Duration(seconds: 10));
    expect(trim.handle(tester, 'Trim start marker'), closeTo(during, 1));
    await trim.controller.flush();
  });
  testWidgets('at the shortest clip a dragged handle shows where the cut '
      'lands', (tester) async {
    // A clip needs 100 ms of recording. The handle used to keep 100 ms of
    // the ruler instead. Near the limit it then showed one place while the
    // drag set the cut somewhere else.
    const minimum = Duration(milliseconds: 100);
    Duration ms(int value) => Duration(milliseconds: value);

    /// Drags [target] of the cut [start]-[end] with [edits] through
    /// [pointers] on the ruler. At every move the handle shows and reads
    /// where the cut lands, and it lands there on release.
    Future<Duration> drag(
      TimelineTarget target, {
      required List<(TimeEdit, Duration, Duration)> edits,
      required Duration start,
      required Duration end,
      required List<Duration> Function(TimeMap ruler) pointers,
      required String reason,
    }) async {
      final trim = _Trim(minimumRange: minimum);
      await trim.mount(tester);
      final controller = trim.controller;
      for (final (edit, from, to) in edits) {
        expect(
          controller.addTime(timing: edit, start: from, end: to),
          isTrue,
          reason: reason,
        );
      }
      controller.select(null);
      controller.setFraming(start: start, end: end, crop: null);
      final (:x, :y) = await trim.axis(tester);
      final ruler = controller.timeMap;
      final isEnd = target == TimelineTarget.end;
      final label = isEnd ? 'Trim end marker' : 'Trim start marker';
      final gesture = await tester.startGesture(
        Offset(x(isEnd ? ruler.timelineEnd : ruler.start), y),
        kind: PointerDeviceKind.mouse,
      );
      var landed = isEnd ? end : start;
      for (final pointer in pointers(ruler)) {
        await gesture.moveTo(Offset(x(pointer), y));
        await tester.pump();
        landed = isEnd ? trim._cut.end : trim._cut.start;
        final why = '$reason, pointer at $pointer';
        expect(
          isEnd ? landed - start : end - landed,
          greaterThanOrEqualTo(minimum),
          reason: why,
        );
        expect(
          find.semantics.byLabel(label).evaluate().single,
          isSemantics(value: timecode(landed)),
          reason: why,
        );
        expect(
          trim.handle(tester, label),
          closeTo(x(ruler.timelinePosition(landed)), 1),
          reason: why,
        );
      }
      await gesture.up();
      await tester.pumpAndSettle();
      final framing = controller.framing;
      expect(isEnd ? framing.end : framing.start, landed, reason: reason);
      expect(
        find.semantics.byLabel(label).evaluate().single,
        isSemantics(value: timecode(landed)),
        reason: reason,
      );
      await controller.flush();
      return landed;
    }

    // An end dragged far left with a Replay at 2.0-2.08 s and a Reverse at
    // 2.08-2.15 s. 100 ms after the start lies inside the Reverse, so the
    // cut keeps the whole Reverse, and the handle shows it during the drag.
    expect(
      await drag(
        TimelineTarget.end,
        edits: [
          (TimeEdit.defaults(TimeKind.replay), ms(2000), ms(2080)),
          (TimeEdit.defaults(TimeKind.reverse), ms(2080), ms(2150)),
        ],
        start: ms(1990),
        end: ms(2200),
        pointers: (_) => [Duration.zero],
        reason: 'Replay and Reverse',
      ),
      ms(2150),
    );
    // A 1 s Pause at 4.0 s and a start at 3.95 s: the end stops 100 ms of
    // recording after the start, after the hold, not on the paused frame.
    expect(
      await drag(
        TimelineTarget.end,
        edits: [
          (
            TimeEdit.defaults(TimeKind.pause),
            ms(4000),
            ms(4000) + TimeKind.pause.duration,
          ),
        ],
        start: ms(3950),
        end: ms(6000),
        pointers: (_) => [Duration.zero],
        reason: 'Pause',
      ),
      ms(4050),
    );
    // Slow Motion plays 100 ms of recording in 200 ms of ruler.
    expect(
      await drag(
        TimelineTarget.start,
        edits: [(TimeEdit.defaults(TimeKind.slowMotion), ms(2000), ms(3250))],
        start: ms(1000),
        end: ms(2200),
        pointers: (_) => [const Duration(seconds: 50)],
        reason: 'Slow Motion',
      ),
      ms(2100),
    );
    // On this Speed Ramp the ruler maps 2.11 s back to 2.109999 s. The
    // handle still reads the cut it sets.
    expect(
      await drag(
        TimelineTarget.start,
        edits: [(TimeEdit.defaults(TimeKind.speedRamp), ms(2050), ms(2130))],
        start: ms(2000),
        end: ms(2210),
        pointers: (_) => [const Duration(seconds: 50)],
        reason: 'Speed Ramp',
      ),
      ms(2110),
    );
    // Every kind of time edit across the limit, for both handles. The cut
    // edges are off the frame grid.
    for (final kind in TimeKind.values) {
      final edit = TimeEdit.defaults(kind);
      final pause = kind == TimeKind.pause;
      for (final target in TimelineTarget.values) {
        if (target == TimelineTarget.playhead) continue;
        final isEnd = target == TimelineTarget.end;
        // The limit is 2.11 s for the end and 2.89 s for the start. A Pause
        // sits where the ruler's 100 ms used to end, and every other edit
        // spans the limit.
        final from = ms(isEnd ? (pause ? 2080 : 2060) : (pause ? 2950 : 2840));
        final to = pause
            ? from + TimeKind.pause.duration
            : ms(isEnd ? 2210 : 2990);
        final limit = isEnd ? ms(2110) : ms(2890);
        await drag(
          target,
          edits: [(edit, from, to)],
          start: isEnd ? ms(2010) : ms(1000),
          end: isEnd ? ms(3500) : ms(2990),
          pointers: (ruler) => [
            isEnd ? Duration.zero : const Duration(seconds: 50),
            for (var step = -4; step <= 4; step++)
              ruler.timelinePosition(limit) + ms(30 * step),
            ruler.timelinePosition(from),
            ruler.timelinePosition(to),
            isEnd ? Duration.zero : const Duration(seconds: 50),
          ],
          reason: '${kind.label} $target',
        );
      }
    }
  });
}
