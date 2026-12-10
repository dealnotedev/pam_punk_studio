import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';

void main() {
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

  Future<void> mount(
    WidgetTester tester, {
    bool enabled = true,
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
              width: 400,
              child: ClipTimeline(
                duration: duration,
                start: start,
                end: end,
                position: Duration.zero,
                thumbnails: const [],
                enabled: enabled,
                onStart: startChanges.add,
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
