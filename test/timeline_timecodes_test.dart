import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/timeline_timecodes.dart';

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
    expect(_focus(tester, 'Start').hasFocus, isTrue);
    await tester.enterText(_field('Start'), '2.250');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(_input(tester, 'Start').selection.extentOffset, 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(playbackToggles, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_focus(tester, 'Start').hasFocus, isFalse);

    await tester.tap(_field('Start'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'Playhead').hasFocus, isTrue);
    await tester.enterText(_field('Playhead'), '00:09.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'End').hasFocus, isTrue);

    await tester.enterText(_field('End'), '11.500');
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

    await tester.enterText(_field('Start'), 'bad input');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text(invalid), findsOneWidget);
    expect(find.semantics.byHint(invalid), findsOneWidget);
    expect(_focus(tester, 'Start').hasFocus, isTrue);

    await tester.enterText(_field('Start'), '9.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();
    expect(find.text(startBounds), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.text(startBounds), findsNothing);
    expect(_input(tester, 'Start').text, '00:02.000');

    await tester.enterText(_field('End'), '2.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(endBounds), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(endBounds), findsNothing);
    expect(_focus(tester, 'End').hasFocus, isFalse);
    expect(_input(tester, 'End').text, '00:10.000');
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
    await tester.enterText(_field('Playhead'), '7.25');
    await show(4);
    expect(_input(tester, 'Playhead').text, '7.25');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(_input(tester, 'Playhead').text, '00:04.000');
    expect(seeks, isEmpty);

    await tester.tap(_field('Playhead'));
    await tester.pump();
    await show(5);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_input(tester, 'Playhead').text, '00:05.000');
    expect(seeks, isEmpty);

    await tester.enterText(_field('Playhead'), '8.5');
    await show(6, enabled: false);
    expect(_focus(tester, 'Playhead').hasFocus, isFalse);
    expect(_input(tester, 'Playhead').text, '00:06.000');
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

    expect(_input(tester, 'Start').text, '00:02.000');
    await tester.tap(_field('Start'));
    await tester.pump();
    expect(_input(tester, 'Start').text, '00:02.000001');
    expect(
      _input(
        tester,
        'Start',
      ).selection.textInside(_input(tester, 'Start').text),
      '00:02.000001',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_input(tester, 'Start').text, '00:02.000');
    expect(edits, isEmpty);

    await tester.enterText(_field('End'), '2.033367');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a time between 00:02.033368 and 00:12.000.'),
      findsOneWidget,
    );

    await tester.enterText(_field('End'), '00:02.033368');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(edits, [const Duration(microseconds: 2033368)]);
    expect(_input(tester, 'End').text, '00:02.033');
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
    expect(_input(tester, 'Start').text, '00:00.774060');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_input(tester, 'Start').text, '00:00.774');
    expect(edits, isEmpty);
    await tester.enterText(_field('Start'), '0.774061');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(_input(tester, 'Start').text, '00:00.774');
    expect(edits, isEmpty);
  });

  testWidgets('the selection duration aligns with the three time fields', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_timecodes(), width: 720));

    final selection = tester.getRect(find.text('Selection 00:08.000'));
    for (final label in ['Start', 'Playhead', 'End']) {
      expect(
        tester.getCenter(_field(label)).dy,
        closeTo(selection.center.dy, 1),
      );
    }
    expect(selection.left, greaterThan(tester.getRect(_field('End')).right));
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
      tester.getTopLeft(_field('End')).dy,
      greaterThan(tester.getTopLeft(_field('Start')).dy),
    );
    for (var index = 0; index < 3; index++) {
      expect(
        tester.getRect(fields.at(index)).right,
        lessThanOrEqualTo(bounds.right),
      );
    }
    final selection = tester.getRect(find.text('Selection 00:08.000'));
    expect(selection.left, greaterThanOrEqualTo(bounds.left));
    expect(selection.right, lessThanOrEqualTo(bounds.right));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focus(tester, 'Start').hasFocus, isFalse);
    expect(tester.takeException(), isNull);
  });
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
