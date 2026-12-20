import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/timecode.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_timecodes.dart';
import 'package:pam_punk_studio/src/editor/video_clock.dart';

void main() {
  testWidgets('Tab traverses the times and each edit applies once', (
    tester,
  ) async {
    final edits = <(String, Duration)>[];
    var playbackToggles = 0;
    await tester.pumpWidget(
      _host(
        _timecodes(
          onStart: (value) => edits.add(('start', value)),
          onSeek: (value) => edits.add(('playhead', value)),
          onEnd: (value) => edits.add(('end', value)),
        ),
        togglePlayback: () => playbackToggles++,
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'Start in recording').hasFocus, isTrue);
    await tester.enterText(_field('Start in recording'), '2.250');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(_input(tester, 'Start in recording').selection.extentOffset, 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(playbackToggles, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_focus(tester, 'Start in recording').hasFocus, isFalse);

    await tester.tap(_field('Start in recording'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'Playhead in recording').hasFocus, isTrue);
    await tester.enterText(_field('Playhead in recording'), '00:09.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'End in recording').hasFocus, isTrue);

    await tester.enterText(_field('End in recording'), '11.500');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(edits, [
      ('start', const Duration(milliseconds: 2250)),
      ('playhead', const Duration(milliseconds: 9500)),
      ('end', const Duration(milliseconds: 11500)),
    ]);
  });

  testWidgets('invalid time edits explain the error and retain focus', (
    tester,
  ) async {
    final edits = <Duration>[];
    await tester.pumpWidget(
      _host(_timecodes(onStart: edits.add, onEnd: edits.add)),
    );
    const invalid = 'Enter a time such as 01:23.456.';
    const startBounds = 'Enter a time between 00:00.000 and 00:09.000.';
    const endBounds = 'Enter a time between 00:03.000 and 00:12.000.';

    await tester.enterText(_field('Start in recording'), 'bad input');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text(invalid), findsOneWidget);
    expect(find.semantics.byHint(invalid), findsOneWidget);
    expect(_focus(tester, 'Start in recording').hasFocus, isTrue);

    await tester.enterText(_field('Start in recording'), '9.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();
    expect(find.text(startBounds), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.text(startBounds), findsNothing);
    expect(_input(tester, 'Start in recording').text, '00:02.000');

    await tester.enterText(_field('End in recording'), '2.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(endBounds), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(endBounds), findsNothing);
    expect(_focus(tester, 'End in recording').hasFocus, isFalse);
    expect(_input(tester, 'End in recording').text, '00:10.000');
    expect(edits, isEmpty);
  });

  testWidgets('incoming playback updates preserve focused drafts', (
    tester,
  ) async {
    final seeks = <Duration>[];
    Future<void> show(int seconds, {bool enabled = true}) => tester.pumpWidget(
      _host(
        _timecodes(
          position: Duration(seconds: seconds),
          enabled: enabled,
          onSeek: seeks.add,
        ),
      ),
    );

    await show(3);
    await tester.enterText(_field('Playhead in recording'), '7.25');
    await show(4);
    expect(_input(tester, 'Playhead in recording').text, '7.25');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(_input(tester, 'Playhead in recording').text, '00:04.000');
    expect(seeks, isEmpty);

    await tester.tap(_field('Playhead in recording'));
    await tester.pump();
    await show(5);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_input(tester, 'Playhead in recording').text, '00:05.000');
    expect(seeks, isEmpty);

    await tester.enterText(_field('Playhead in recording'), '8.5');
    await show(6, enabled: false);
    expect(_focus(tester, 'Playhead in recording').hasFocus, isFalse);
    expect(_input(tester, 'Playhead in recording').text, '00:06.000');
    expect(seeks, isEmpty);
  });

  testWidgets('frame-precision values and validation bounds round trip', (
    tester,
  ) async {
    final edits = <Duration>[];
    await tester.pumpWidget(
      _host(
        _timecodes(
          start: const Duration(microseconds: 2000001),
          minimumRange: const Duration(microseconds: 33367),
          onStart: edits.add,
          onEnd: edits.add,
        ),
      ),
    );

    expect(_input(tester, 'Start in recording').text, '00:02.000');
    await tester.tap(_field('Start in recording'));
    await tester.pump();
    expect(_input(tester, 'Start in recording').text, '00:02.000001');
    expect(
      _input(
        tester,
        'Start in recording',
      ).selection.textInside(_input(tester, 'Start in recording').text),
      '00:02.000001',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_input(tester, 'Start in recording').text, '00:02.000');
    expect(edits, isEmpty);

    await tester.enterText(_field('End in recording'), '2.033367');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a time between 00:02.033 and 00:12.000.'),
      findsOneWidget,
    );

    await tester.enterText(_field('End in recording'), '00:02.033368');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(edits, [const Duration(microseconds: 2033368)]);
    expect(_input(tester, 'End in recording').text, '00:02.033');
  });

  testWidgets('a time typed from a millisecond display snaps to a bound', (
    tester,
  ) async {
    final edits = <Duration>[];
    await tester.pumpWidget(
      _host(
        _timecodes(
          start: const Duration(microseconds: 2000001),
          minimumRange: const Duration(microseconds: 33367),
          onStart: edits.add,
          onEnd: edits.add,
        ),
      ),
    );
    // The earliest end is 00:02.033368, shown as 00:02.033.
    await tester.enterText(_field('End in recording'), '2.033');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(edits, [const Duration(microseconds: 2033368)]);
    expect(find.textContaining('Enter a time between'), findsNothing);
  });

  testWidgets('switching fields never writes a rounded frame time', (
    tester,
  ) async {
    final edits = <Duration>[];
    await tester.pumpWidget(
      _host(
        _timecodes(
          start: const Duration(microseconds: 774060),
          onStart: edits.add,
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_input(tester, 'Start in recording').text, '00:00.774060');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_input(tester, 'Start in recording').text, '00:00.774');
    expect(edits, isEmpty);
    await tester.enterText(_field('Start in recording'), '0.774061');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(_input(tester, 'Start in recording').text, '00:00.774');
    expect(edits, isEmpty);
  });

  testWidgets('the selection duration aligns with the three time fields', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_timecodes(), width: 720));

    final selection = tester.getRect(find.text('Recording 00:08.000'));
    for (final label in [
      'Start in recording',
      'Playhead in recording',
      'End in recording',
    ]) {
      expect(
        tester.getCenter(_field(label)).dy,
        closeTo(selection.center.dy, 1),
      );
    }
    expect(
      selection.left,
      greaterThan(tester.getRect(_field('End in recording')).right),
    );
  });

  testWidgets('disabled timecodes wrap at 452 pixels with double-size text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(_timecodes(enabled: false), textScaler: const TextScaler.linear(2)),
    );

    final bounds = tester.getRect(find.byType(TimelineTimecodes));
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    expect(
      tester.widgetList<TextField>(fields).every((field) => !field.enabled!),
      isTrue,
    );
    expect(
      tester.getTopLeft(_field('End in recording')).dy,
      greaterThan(tester.getTopLeft(_field('Start in recording')).dy),
    );
    for (var index = 0; index < 3; index++) {
      expect(
        tester.getRect(fields.at(index)).right,
        lessThanOrEqualTo(bounds.right),
      );
    }
    final selection = tester.getRect(find.text('Recording 00:08.000'));
    expect(selection.left, greaterThanOrEqualTo(bounds.left));
    expect(selection.right, lessThanOrEqualTo(bounds.right));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'Start in recording').hasFocus, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'trim times stay in the recording while the playhead uses video time',
    (tester) async {
      // A 1:30 recording cut to 1:12-1:30. Slow Motion makes the video 21 s.
      final edits = <(String, Duration)>[];
      await tester.pumpWidget(
        _host(
          TimelineTimecodes(
            duration: const Duration(seconds: 90),
            outputDuration: const Duration(seconds: 21),
            start: const Duration(seconds: 72),
            end: const Duration(seconds: 90),
            position: const Duration(seconds: 77),
            playheadDuration: const Duration(seconds: 93),
            clock: const VideoClock(Duration(seconds: 72)),
            layerEditor: true,
            minimumRange: const Duration(milliseconds: 100),
            enabled: true,
            onStart: (value) => edits.add(('start', value)),
            onEnd: (value) => edits.add(('end', value)),
            onSeek: (value) => edits.add(('playhead', value)),
          ),
          width: 720,
        ),
      );
      expect(_input(tester, 'Start in recording').text, '01:12.000');
      expect(_input(tester, 'End in recording').text, '01:30.000');
      expect(_input(tester, 'Playhead in video').text, '00:05.000');
      expect(find.text('Recording 00:18.000'), findsOneWidget);
      expect(find.text('Video 00:21.000'), findsOneWidget);

      // A timestamp noted from the recording cannot reach past its end.
      await tester.enterText(_field('End in recording'), '1:31');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a time between 01:12.100 and 01:30.000.'),
        findsOneWidget,
      );
      await tester.enterText(_field('End in recording'), '1:29');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.enterText(_field('Start in recording'), '1:13.5');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      // The playhead counts from the start of the cut, also before it.
      await tester.enterText(_field('Playhead in video'), '-2');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.enterText(_field('Playhead in video'), '21');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(edits, [
        ('end', const Duration(seconds: 89)),
        ('start', const Duration(milliseconds: 73500)),
        ('playhead', const Duration(seconds: 70)),
        ('playhead', const Duration(seconds: 93)),
      ]);
      await tester.enterText(_field('Playhead in video'), '22');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a time between -01:12.000 and 00:21.000.'),
        findsOneWidget,
      );
    },
  );

  // The simple trim view shows and types its playhead in recording time and
  // seeks the recording itself, as ClipEditor._timecodes sets it up with
  // timecodePlayhead. A trip through the video clock could not keep a typed
  // time: a Reverse shows its first recording moment last, and Freeze &
  // Skip never shows the footage it skips.
  for (final (kind, typed, video) in [
    (TimeKind.reverse, 1000, const Duration(microseconds: 1999999)),
    (TimeKind.freezeFrame, 1500, const Duration(seconds: 1)),
  ]) {
    testWidgets('Playhead in recording keeps a time typed in ${kind.label}', (
      tester,
    ) async {
      final time = Duration(milliseconds: typed);
      final map = TimeMap(
        layers: [
          Caption(
            id: 1,
            text: '',
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 2),
            timing: TimeEdit.defaults(kind),
          ),
        ],
        start: Duration.zero,
        end: const Duration(seconds: 10),
        sourceFrame: const Duration(microseconds: 33334),
      );
      expect(map.timelineSource(map.timelinePosition(time)), video);
      final videoSeeks = <Duration>[], recordingSeeks = <Duration>[];
      // The player rests on [at] of the recording, which the ruler shows at
      // its own position.
      Widget timecodes(bool layerEditor, Duration at) {
        final playhead = timecodePlayhead(
          layerEditor: layerEditor,
          map: map,
          timeline: map.timelinePosition(at),
          recording: at,
          seekVideo: videoSeeks.add,
          seekRecording: recordingSeeks.add,
        );
        return TimelineTimecodes(
          duration: const Duration(seconds: 12),
          start: Duration.zero,
          end: const Duration(seconds: 10),
          minimumRange: const Duration(seconds: 1),
          position: playhead.position,
          clock: playhead.clock,
          layerEditor: layerEditor,
          enabled: true,
          onStart: (_) {},
          onEnd: (_) {},
          onSeek: playhead.onSeek,
        );
      }

      await tester.pumpWidget(
        _host(timecodes(false, const Duration(seconds: 3))),
      );
      await tester.enterText(_field('Playhead in recording'), timecode(time));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(recordingSeeks, [time]);
      expect(videoSeeks, isEmpty);
      await tester.pumpWidget(_host(timecodes(false, time)));
      expect(_input(tester, 'Playhead in recording').text, timecode(time));

      // The layer editor keeps the playhead on the ruler.
      await tester.pumpWidget(_host(timecodes(true, time)));
      expect(
        _input(tester, 'Playhead in video').text,
        timecode(map.timelinePosition(time)),
      );
    });
  }
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

FocusNode _focus(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).focusNode!;

TextEditingController _input(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!;

TimelineTimecodes _timecodes({
  Duration start = const Duration(seconds: 2),
  Duration minimumRange = const Duration(seconds: 1),
  Duration position = const Duration(seconds: 3),
  bool enabled = true,
  ValueChanged<Duration>? onStart,
  ValueChanged<Duration>? onEnd,
  ValueChanged<Duration>? onSeek,
}) => TimelineTimecodes(
  duration: const Duration(seconds: 12),
  start: start,
  end: const Duration(seconds: 10),
  minimumRange: minimumRange,
  position: position,
  enabled: enabled,
  onStart: onStart ?? (_) {},
  onEnd: onEnd ?? (_) {},
  onSeek: onSeek ?? (_) {},
);

Widget _host(
  Widget timecodes, {
  double width = 452,
  TextScaler textScaler = TextScaler.noScaling,
  VoidCallback? togglePlayback,
}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): ?togglePlayback,
      },
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: Center(
            child: SizedBox(width: width, child: timecodes),
          ),
        ),
      ),
    ),
  ),
);
