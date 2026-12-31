import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/clip_rating_star.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/clip_rating_control.dart';

void main() {
  testWidgets(
    'One star opens a row of ten numbers and shows the saved rating',
    (tester) async {
      final rating = ValueNotifier<int?>(null);
      addTearDown(rating.dispose);
      final changes = <int>[];
      await tester.pumpWidget(
        _EditorHarness(
          child: ValueListenableBuilder<int?>(
            valueListenable: rating,
            builder: (context, value, child) => ClipRatingControl(
              rating: value,
              onRate: (stars) {
                changes.add(stars);
                rating.value = rating.value == stars ? null : stars;
              },
            ),
          ),
        ),
      );

      final trigger = find.bySemanticsLabel('Clip rating');
      final star = find.byType(ClipRatingStar);
      expect(star, findsOneWidget);
      expect(tester.widget<ClipRatingStar>(star).filled, isFalse);
      expect(tester.getSize(trigger).width, lessThan(100));
      expect(find.text('1'), findsNothing);

      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(find.text('Clear rating'), findsNothing);
      final top = tester.getCenter(find.text('1')).dy;
      for (var n = 1; n <= 10; n++) {
        expect(find.bySemanticsLabel('Rate $n out of 10'), findsOneWidget);
        expect(tester.getCenter(find.text('$n')).dy, closeTo(top, 1));
      }
      await tester.tap(find.text('10'));
      await tester.pumpAndSettle();
      expect(find.text('Rating'), findsNothing);
      expect(find.text('10'), findsOneWidget);
      expect(tester.widget<ClipRatingStar>(star).filled, isTrue);
      expect(
        tester.widget<ClipRatingStar>(star).color,
        Themes.dark.positiveColor,
      );
      expect(changes, [10]);

      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Clear rating of 10'));
      await tester.pumpAndSettle();
      expect(changes, [10, 10]);
      expect(find.text('10'), findsNothing);
      expect(tester.widget<ClipRatingStar>(star).filled, isFalse);
    },
  );

  testWidgets('Hover previews a number and leaving cancels the preview', (
    tester,
  ) async {
    final changes = <int>[];
    await tester.pumpWidget(
      _EditorHarness(child: ClipRatingControl(rating: 5, onRate: changes.add)),
    );
    final trigger = find.bySemanticsLabel('Clip rating');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(trigger));
    await tester.pump();
    expect(find.text('Rating'), findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('5/10'), findsOneWidget);

    await mouse.moveTo(
      tester.getRect(trigger).bottomCenter + const Offset(0, 3),
    );
    await tester.pump(const Duration(milliseconds: 60));
    await mouse.moveTo(tester.getCenter(find.text('8')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('8/10'), findsOneWidget);
    expect(
      tester.widget<ClipRatingStar>(find.byType(ClipRatingStar)).color,
      clipRatingColor(Themes.dark, 5),
    );

    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsNothing);
    expect(find.text('5'), findsOneWidget);
    expect(changes, isEmpty);
    await mouse.removePointer();
  });

  testWidgets('An outside tap dismisses and Clear rating toggles the score', (
    tester,
  ) async {
    final changes = <int>[];
    await tester.pumpWidget(
      _EditorHarness(child: ClipRatingControl(rating: 7, onRate: changes.add)),
    );
    final trigger = find.bySemanticsLabel('Clip rating');
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.text('Clear rating'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsNothing);
    expect(changes, isEmpty);

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear rating'));
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsNothing);
    expect(changes, [7]);
  });

  testWidgets('Hover keeps focus in the editor and never blocks Export', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var exports = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _EditorHarness(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRatingControl(rating: 4, onRate: changes.add),
            TextButton(
              focusNode: focus,
              autofocus: true,
              onPressed: () => exports++,
              child: const Text('Export'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final trigger = tester.getCenter(find.bySemanticsLabel('Clip rating'));
    final export = tester.getCenter(find.text('Export'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: trigger);
    await tester.pump(const Duration(milliseconds: 60));
    await mouse.moveTo(export);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Rating'), findsNothing);

    await mouse.moveTo(trigger);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Rating'), findsOneWidget);
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsNothing);
    expect(focus.hasPrimaryFocus, isTrue);

    await mouse.moveTo(export);
    await mouse.moveTo(trigger);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Rating'), findsOneWidget);
    await mouse.moveTo(export);
    await mouse.down(export);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(exports, 1);
    expect(find.text('Rating'), findsNothing);
    expect(changes, isEmpty);
    await mouse.removePointer();
  });

  testWidgets('The number row fits at the window edge with large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(480, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = <int>[];
    await tester.pumpWidget(
      _EditorHarness(
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(480, 420),
            textScaler: TextScaler.linear(2),
          ),
          child: ClipRatingControl(rating: 9, onRate: changes.add),
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Clip rating'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('1')).left, greaterThan(0));
    expect(tester.getRect(find.text('10')).right, lessThan(480));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('10'));
    await tester.pumpAndSettle();
    expect(changes, [10]);
  });

  testWidgets('Loading disables the trigger and closes an open picker', (
    tester,
  ) async {
    final changes = <int>[];
    Widget editor({required bool loading}) => _EditorHarness(
      child: ClipRatingControl(
        rating: null,
        loading: loading,
        onRate: changes.add,
      ),
    );
    await tester.pumpWidget(editor(loading: false));
    final trigger = find.byType(ClipRatingStar);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsOneWidget);

    await tester.pumpWidget(editor(loading: true));
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsNothing);
    expect(
      tester.getSemantics(trigger),
      isSemantics(isEnabled: false, hasTapAction: false),
    );
    await tester.tapAt(tester.getCenter(trigger));
    await tester.pumpAndSettle();
    expect(find.text('Rating'), findsNothing);
    expect(changes, isEmpty);
  });

  testWidgets('Space and arrows rate a clip without toggling playback', (
    tester,
  ) async {
    var playbackShortcuts = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _EditorHarness(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                playbackShortcuts++,
          },
          child: ClipRatingControl(rating: 7, onRate: changes.add),
        ),
      ),
    );

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.tab);
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(find.text('6/10'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(find.text('Rating'), findsNothing);
    expect(changes, isEmpty);

    await press(LogicalKeyboardKey.space);
    await press(LogicalKeyboardKey.arrowRight);
    expect(find.text('8/10'), findsOneWidget);
    await press(LogicalKeyboardKey.space);
    expect(changes, [8]);
    expect(playbackShortcuts, 0);
    expect(find.text('Rating'), findsNothing);
  });
}

class _EditorHarness extends StatelessWidget {
  const _EditorHarness({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: Themes.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 420,
          child: Row(children: [const Spacer(), child]),
        ),
      ),
    ),
  );
}
