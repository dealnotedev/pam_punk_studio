import 'dart:ui' show SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';

import 'source_frame.dart';

const _startLabel = 'Trim start marker';
const _playheadLabel = 'Playhead marker';
const _endLabel = 'Trim end marker';

void main() {
  testWidgets('Tab visits each marker and arrow keys step the focused one', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(
      tester,
      width: 144,
      position: const Duration(seconds: 10),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_marker(_startLabel), isSemantics(isFocused: true));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(timeline.steps, [
      (TimelineTarget.start, 1),
      (TimelineTarget.start, 1),
    ]);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_marker(_playheadLabel), isSemantics(isFocused: true));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_marker(_endLabel), isSemantics(isFocused: true));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);

    expect(timeline.steps, [
      (TimelineTarget.start, 1),
      (TimelineTarget.start, 1),
      (TimelineTarget.playhead, -1),
      (TimelineTarget.end, 1),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('marker semantics announce values and only usable adjustments', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(
      tester,
      position: Duration.zero,
      minimumRange: const Duration(seconds: 6),
    );

    expect(
      _marker(_startLabel),
      isSemantics(
        label: _startLabel,
        value: '00:03.000',
        isSlider: true,
        hasDecreaseAction: true,
        hasIncreaseAction: false,
      ),
    );
    expect(
      _marker(_playheadLabel),
      isSemantics(
        label: _playheadLabel,
        value: '00:00.000',
        isSlider: true,
        hasDecreaseAction: false,
        hasIncreaseAction: true,
      ),
    );
    expect(
      _marker(_endLabel),
      isSemantics(
        label: _endLabel,
        value: '00:09.000',
        isSlider: true,
        hasDecreaseAction: false,
        hasIncreaseAction: true,
      ),
    );

    tester.semantics.performAction(
      find.semantics.byLabel(_endLabel),
      SemanticsAction.focus,
    );
    await tester.pump();
    expect(_marker(_endLabel), isSemantics(isFocused: true));

    tester.semantics.performAction(
      find.semantics.byLabel(_startLabel),
      SemanticsAction.decrease,
    );
    tester.semantics.performAction(
      find.semantics.byLabel(_playheadLabel),
      SemanticsAction.increase,
    );
    tester.semantics.performAction(
      find.semantics.byLabel(_endLabel),
      SemanticsAction.increase,
    );
    expect(timeline.steps, [
      (TimelineTarget.start, -1),
      (TimelineTarget.playhead, 1),
      (TimelineTarget.end, 1),
    ]);
  });

  testWidgets(
    'the focused playhead keeps the arrow keys after stepping out of a zoomed view',
    (tester) async {
      final earlier = FocusNode(debugLabel: 'Earlier control');
      addTearDown(earlier.dispose);
      final stolen = <LogicalKeyboardKey>[];
      var position = const Duration(milliseconds: 5900);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                Focus(
                  focusNode: earlier,
                  onKeyEvent: (_, event) {
                    if (event is! KeyUpEvent) stolen.add(event.logicalKey);
                    return KeyEventResult.handled;
                  },
                  child: const SizedBox(width: 20, height: 20),
                ),
                SizedBox(
                  width: 400,
                  child: StatefulBuilder(
                    builder: (context, setState) => TimelineViewport(
                      // Both trim markers are outside the view.
                      window: (
                        start: const Duration(seconds: 4),
                        end: const Duration(seconds: 6),
                      ),
                      child: ClipTimeline(
                        duration: const Duration(seconds: 12),
                        start: const Duration(seconds: 1),
                        end: const Duration(seconds: 11),
                        position: position,
                        thumbnails: const [],
                        enabled: true,
                        frameRate: 30,
                        onStart: (_) {},
                        onEnd: (_) {},
                        onSeek: (_) {},
                        onPreviewStart: () {},
                        onPreviewEnd: () {},
                        onStep: (target, direction) => setState(
                          () => position = stepTimelineFrame(
                            position,
                            30,
                            direction,
                          ),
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
      earlier.requestFocus();
      await tester.pump();
      Focus.of(tester.element(find.bySemanticsLabel(_playheadLabel)))
          .requestFocus();
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      expect(position, greaterThan(const Duration(seconds: 6)));
      expect(earlier.hasFocus, isFalse);
      expect(stolen, isEmpty);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
      }
      expect(position, const Duration(seconds: 6));
      expect(_marker(_playheadLabel), isSemantics(isFocused: true));
    },
  );

  testWidgets('markers keep their focus when another marker leaves the view', (
    tester,
  ) async {
    final window = ValueNotifier<TimelineWindow>((
      start: Duration.zero,
      end: const Duration(seconds: 6),
    ));
    addTearDown(window.dispose);
    final timeline = _TimelineFixture();
    await timeline.mount(
      tester,
      position: const Duration(seconds: 5),
      window: window,
    );
    Focus.of(tester.element(find.bySemanticsLabel(_playheadLabel)))
        .requestFocus();
    await tester.pump();
    // Zooming in hides the start marker in front of the playhead.
    window.value = (
      start: const Duration(seconds: 4),
      end: const Duration(seconds: 6),
    );
    await tester.pump();
    expect(_marker(_playheadLabel), isSemantics(isFocused: true));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(timeline.steps, [(TimelineTarget.playhead, 1)]);
  });

  testWidgets('disabled timeline markers cannot take focus or step', (
    tester,
  ) async {
    final timeline = _TimelineFixture();
    await timeline.mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_marker(_startLabel), isSemantics(isFocused: true));

    await timeline.mount(tester, enabled: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);

    for (final label in [_startLabel, _playheadLabel, _endLabel]) {
      expect(
        _marker(label),
        isSemantics(
          isEnabled: false,
          isFocusable: false,
          hasFocusAction: false,
          hasDecreaseAction: false,
          hasIncreaseAction: false,
        ),
      );
    }
    expect(timeline.steps, isEmpty);
  });

  group('markers read the clock shown next to them', () {
    // A 90 s recording cut to 1:12-1:30 with Slow Motion at 1:14.
    const second = Duration(seconds: 1);
    final map = TimeMap(
      layers: [
        Caption(
          id: 1,
          text: 'Slow',
          start: second * 74,
          end: second * 74 + const Duration(milliseconds: 1250),
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
      ],
      start: second * 72,
      end: second * 90,
      sourceFrame: testSourceFrame,
    );

    Future<void> mount(WidgetTester tester, {required bool layerEditor}) {
      // The playhead is on the recording frame at 1:17.
      final timeline = ClipTimeline(
        duration: second * 90 + (map.duration - second * 18),
        timeMap: map,
        start: map.start,
        end: map.timelineEnd,
        position: map.timelinePosition(second * 77),
        thumbnails: const [],
        enabled: true,
        onStart: (_) {},
        onEnd: (_) {},
        onSeek: (_) {},
        onPreviewStart: () {},
        onPreviewEnd: () {},
        onStep: (_, _) {},
        // A trim marker's preview is the recording time the press sets.
        stepPreview: (target, direction, _) => switch (target) {
          TimelineTarget.end => map.end - second * direction.abs(),
          _ => null,
        },
      );
      return tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: layerEditor
                    ? TimelineViewport(
                        window: (start: Duration.zero, end: second * 92),
                        origin: map.start,
                        child: timeline,
                      )
                    : timeline,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('the layer editor reads trims in recording time and the '
        'playhead in video time', (tester) async {
      await mount(tester, layerEditor: true);
      expect(map.duration, const Duration(milliseconds: 19250));
      expect(_marker(_startLabel), isSemantics(value: '01:12.000'));
      expect(
        _marker(_endLabel),
        isSemantics(value: '01:30.000', decreasedValue: '01:29.000'),
      );
      expect(_marker(_playheadLabel), isSemantics(value: '00:06.250'));
      expect(
        find.bySemanticsLabel('Timeline selection from 01:12.000 to 01:30.000'),
        findsOneWidget,
      );
    });

    testWidgets('the simple trim view reads the playhead in recording '
        'time', (tester) async {
      await mount(tester, layerEditor: false);
      expect(_marker(_playheadLabel), isSemantics(value: '01:17.000'));
      expect(_marker(_endLabel), isSemantics(value: '01:30.000'));
    });
  });
  testWidgets('a trim step into a repeat announces the end it sets', (
    tester,
  ) async {
    // A 12 s recording at 30 fps with the only Replay at 10-11.2 s. Like
    // the editor, every step goes through timelineKeyStep.
    const second = Duration(seconds: 1);
    final replay = [
      Caption(
        id: 1,
        text: 'Replay',
        start: second * 10,
        end: const Duration(milliseconds: 11200),
        timing: TimeEdit.defaults(TimeKind.replay),
      ),
    ];
    Future<void> mount(Duration end) {
      final map = TimeMap(
        layers: replay,
        start: Duration.zero,
        end: end,
        sourceFrame: testSourceFrame,
      );
      return tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: ClipTimeline(
                  key: ValueKey(end),
                  duration: second * 12 + (map.duration - end),
                  timeMap: map.plan == null ? null : map,
                  start: Duration.zero,
                  end: map.timelineEnd,
                  position: second,
                  thumbnails: const [],
                  enabled: true,
                  frameRate: 30,
                  onStart: (_) {},
                  onEnd: (_) {},
                  onSeek: (_) {},
                  onPreviewStart: () {},
                  onPreviewEnd: () {},
                  onStep: (_, _) {},
                  stepPreview: (target, direction, playhead) => timelineKeyStep(
                    target,
                    direction,
                    ruler: map,
                    layers: replay,
                    duration: second * 12,
                    minimumRange: second,
                    playhead: playhead,
                    frameRate: 30,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // No time edit is left in the cut.
    await mount(second * 10);
    expect(
      _marker(_endLabel),
      isSemantics(
        value: '00:10.000',
        increasedValue: '00:11.200',
        decreasedValue: '00:09.966',
      ),
    );
    // One frame of the Replay is in the cut and the ruler shows both plays.
    await mount(const Duration(microseconds: 10033333));
    expect(
      _marker(_endLabel),
      isSemantics(
        value: '00:10.033',
        increasedValue: '00:11.200',
        decreasedValue: '00:10.000',
      ),
    );
  });

  testWidgets('the playhead step reads from where the playhead is now', (
    tester,
  ) async {
    // The layer editor builds the filmstrip once and moves the playhead
    // through TimelinePlayhead while the video plays. The cut has no time
    // edit, so the playhead steps through the recording's own frames.
    const second = Duration(seconds: 1);
    final map = TimeMap(
      layers: const [],
      start: Duration.zero,
      end: second * 12,
      sourceFrame: testSourceFrame,
    );
    final asked = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: TimelinePlayhead(
                position: second * 5,
                child: ClipTimeline(
                  duration: second * 12,
                  start: Duration.zero,
                  end: second * 12,
                  position: second * 2,
                  thumbnails: const [],
                  enabled: true,
                  frameRate: 30,
                  onStart: (_) {},
                  onEnd: (_) {},
                  onSeek: (_) {},
                  onPreviewStart: () {},
                  onPreviewEnd: () {},
                  onStep: (_, _) {},
                  stepPreview: (target, direction, playhead) {
                    if (target == TimelineTarget.playhead) asked.add(playhead);
                    return timelineKeyStep(
                      target,
                      direction,
                      ruler: map,
                      layers: const [],
                      duration: second * 12,
                      minimumRange: second,
                      playhead: playhead,
                      frameRate: 30,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(asked, isNotEmpty);
    expect(asked, everyElement(second * 5));
    expect(
      _marker(_playheadLabel),
      isSemantics(
        value: '00:05.000',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        increasedValue: '00:05.033',
        decreasedValue: '00:04.966',
      ),
    );
  });

  testWidgets('an end after a Replay announces the recording time its step '
      'sets', (tester) async {
    // A cut from 4 to 6.2 s that ends with a Replay at 5-6.2 s. The ruler
    // shows both plays, so the end sits at 7.4 s on it, past the recording
    // time it keeps. The playhead waits at the end of the ruler.
    const second = Duration(seconds: 1);
    const end = Duration(milliseconds: 6200);
    final replay = [
      Caption(
        id: 1,
        text: 'Replay',
        start: second * 5,
        end: end,
        timing: TimeEdit.defaults(TimeKind.replay),
      ),
    ];
    final map = TimeMap(
      layers: replay,
      start: second * 4,
      end: end,
      sourceFrame: testSourceFrame,
    );
    expect(map.timelineEnd, const Duration(milliseconds: 7400));
    final ruler = second * 12 + (map.timelineEnd - map.end);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: ClipTimeline(
                duration: ruler,
                timeMap: map,
                start: map.start,
                end: map.timelineEnd,
                position: ruler,
                thumbnails: const [],
                enabled: true,
                frameRate: 30,
                onStart: (_) {},
                onEnd: (_) {},
                onSeek: (_) {},
                onPreviewStart: () {},
                onPreviewEnd: () {},
                onStep: (_, _) {},
                stepPreview: (target, direction, playhead) => timelineKeyStep(
                  target,
                  direction,
                  ruler: map,
                  layers: replay,
                  duration: second * 12,
                  minimumRange: second,
                  playhead: playhead,
                  frameRate: 30,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      _marker(_endLabel),
      isSemantics(
        value: '00:06.200',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        increasedValue: '00:06.233',
        decreasedValue: '00:05.000',
      ),
    );
    expect(
      _marker(_playheadLabel),
      isSemantics(
        value: '00:12.000',
        hasIncreaseAction: false,
        hasDecreaseAction: true,
        decreasedValue: '00:11.966',
      ),
    );
  });

  testWidgets('a cut that starts on a Reverse reads its start', (tester) async {
    // Reverse at 1-2.2 s and a cut from 1 to 6 s. The video starts with the
    // Reverse's last frame, but the cut keeps the footage from 1 s.
    const second = Duration(seconds: 1);
    final reverse = [
      Caption(
        id: 1,
        text: 'Reverse',
        start: second,
        end: const Duration(milliseconds: 2200),
        timing: TimeEdit.defaults(TimeKind.reverse),
      ),
    ];
    final map = TimeMap(
      layers: reverse,
      start: second,
      end: second * 6,
      sourceFrame: testSourceFrame,
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: ClipTimeline(
                duration: second * 12,
                timeMap: map,
                start: map.start,
                end: map.timelineEnd,
                position: second * 3,
                thumbnails: const [],
                enabled: true,
                frameRate: 30,
                onStart: (_) {},
                onEnd: (_) {},
                onSeek: (_) {},
                onPreviewStart: () {},
                onPreviewEnd: () {},
                onStep: (_, _) {},
                stepPreview: (target, direction, playhead) => timelineKeyStep(
                  target,
                  direction,
                  ruler: map,
                  layers: reverse,
                  duration: second * 12,
                  minimumRange: second,
                  playhead: playhead,
                  frameRate: 30,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      _marker(_startLabel),
      isSemantics(
        value: '00:01.000',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        increasedValue: '00:02.200',
        decreasedValue: '00:00.966',
      ),
    );
    expect(
      find.bySemanticsLabel('Timeline selection from 00:01.000 to 00:06.000'),
      findsOneWidget,
    );
  });
}

Object _marker(String label) => find.semantics.byLabel(label).evaluate().single;

class _TimelineFixture {
  final steps = <(TimelineTarget, int)>[];

  Future<void> mount(
    WidgetTester tester, {
    bool enabled = true,
    double width = 400,
    Duration position = const Duration(seconds: 6),
    Duration minimumRange = const Duration(seconds: 1),
    ValueNotifier<TimelineWindow>? window,
  }) {
    final timeline = ClipTimeline(
      duration: const Duration(seconds: 12),
      start: const Duration(seconds: 3),
      end: const Duration(seconds: 9),
      position: position,
      thumbnails: const [],
      enabled: enabled,
      frameRate: 30,
      minimumRange: minimumRange,
      onStart: (_) {},
      onEnd: (_) {},
      onSeek: (_) {},
      onPreviewStart: () {},
      onPreviewEnd: () {},
      onStep: (target, direction) => steps.add((target, direction)),
    );
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: window == null
                  ? timeline
                  : ValueListenableBuilder(
                      valueListenable: window,
                      builder: (_, view, child) =>
                          TimelineViewport(window: view, child: child!),
                      child: timeline,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
