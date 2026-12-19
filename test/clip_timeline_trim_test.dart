import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_timeline.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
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
  late CaptionController controller;
  TimeMap? _clock;
  ({Duration start, Duration end})? _pending;
  final _moves = ValueNotifier(0);

  ({Duration start, Duration end}) get _cut =>
      _pending ??
      (start: controller.framing.start, end: controller.framing.end);

  void _trim({Duration? start, Duration? end}) {
    final clock = _clock;
    if (clock == null) return;
    _pending = (
      start: start == null ? _cut.start : clock.trimSource(start),
      end: end == null ? _cut.end : clock.trimSource(end, end: true),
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
}
