import 'dart:ui' show SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';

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
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: ClipTimeline(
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
            ),
          ),
        ),
      ),
    ),
  );
}
