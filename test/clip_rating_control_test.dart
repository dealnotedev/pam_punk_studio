import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/clip_rating_control.dart';

void main() {
  testWidgets(
    'Shows only tightly spaced stars when setting and clearing ratings',
    (tester) async {
      final rating = ValueNotifier<int?>(null);
      addTearDown(rating.dispose);
      final enteredStars = <int>[];

      await tester.pumpWidget(
        _EditorHarness(
          child: ValueListenableBuilder<int?>(
            valueListenable: rating,
            builder: (context, value, child) => ClipRatingControl(
              rating: value,
              onRate: (stars) {
                enteredStars.add(stars);
                rating.value = rating.value == stars ? null : stars;
              },
            ),
          ),
        ),
      );

      final labels = _ratingDescendant(Text);
      expect(labels, findsNothing);
      expect(_ratingDescendant(Tooltip), findsNothing);
      for (var stars = 1; stars <= 10; stars++) {
        expect(_star('Rate $stars out of 10'), findsOneWidget);
      }
      final seven = _star('Rate 7 out of 10');
      final starCenter = tester.getCenter(seven);
      final eighthCenter = tester.getCenter(_star('Rate 8 out of 10'));
      expect(eighthCenter.dx - starCenter.dx, closeTo(16, 0.01));
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: starCenter);
      await tester.pump();
      expect(labels, findsNothing);
      expect(enteredStars, isEmpty);

      await pointer.down(starCenter);
      await pointer.up();
      await tester.pump();
      expect(labels, findsNothing);
      expect(tester.getCenter(_star('Clear rating')), starCenter);

      await pointer.moveTo(eighthCenter);
      await tester.pump();
      expect(labels, findsNothing);
      await pointer.moveTo(starCenter);

      await pointer.down(starCenter);
      await pointer.up();
      await tester.pump();
      expect(labels, findsNothing);
      expect(tester.getCenter(seven), starCenter);
      expect(enteredStars, [7, 7]);
      await pointer.removePointer();
    },
  );

  testWidgets('Filled stars preview the hovered rating color', (tester) async {
    const lowColor = Color(0xFFFF8088);
    const middleColor = Color(0xFFFFCC66);
    final highColor = Themes.dark.positiveColor;
    final outlineColor = Themes.dark.textColorSecondary;
    final enteredStars = <int>[];

    await tester.pumpWidget(
      _EditorHarness(
        child: ClipRatingControl(rating: 5, onRate: enteredStars.add),
      ),
    );

    final first = _paintedStar('Rate 1 out of 10');
    final fifth = _paintedStar('Clear rating');
    final tenth = _paintedStar('Rate 10 out of 10');
    expect(first, paints..path(color: middleColor, style: PaintingStyle.fill));
    expect(fifth, paints..path(color: middleColor, style: PaintingStyle.fill));
    expect(
      tenth,
      paints..path(color: outlineColor, style: PaintingStyle.stroke),
    );

    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: tester.getCenter(first));
    await tester.pump();
    expect(first, paints..path(color: lowColor, style: PaintingStyle.fill));
    expect(
      fifth,
      paints..path(color: outlineColor, style: PaintingStyle.stroke),
    );

    await pointer.moveTo(tester.getCenter(tenth));
    await tester.pump();
    expect(first, paints..path(color: highColor, style: PaintingStyle.fill));
    expect(tenth, paints..path(color: highColor, style: PaintingStyle.fill));

    await pointer.removePointer();
    await tester.pump();
    expect(first, paints..path(color: middleColor, style: PaintingStyle.fill));
    expect(
      tenth,
      paints..path(color: outlineColor, style: PaintingStyle.stroke),
    );
    expect(enteredStars, isEmpty);
  });

  testWidgets('Shows only disabled stars while the rating loads', (
    tester,
  ) async {
    final enteredStars = <int>[];
    await tester.pumpWidget(
      _EditorHarness(
        child: ClipRatingControl(
          rating: null,
          loading: true,
          onRate: enteredStars.add,
        ),
      ),
    );

    expect(_ratingDescendant(Text), findsNothing);
    expect(_ratingDescendant(CircularProgressIndicator), findsNothing);
    final first = _star('Rate 1 out of 10');
    expect(tester.widget<Semantics>(first).properties.enabled, isFalse);
    await tester.tapAt(tester.getCenter(first));
    expect(enteredStars, isEmpty);
  });

  testWidgets('Space activates a focused star inside the editor shortcut', (
    tester,
  ) async {
    var playbackShortcuts = 0;
    final enteredStars = <int>[];
    await tester.pumpWidget(
      _EditorHarness(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                playbackShortcuts++,
          },
          child: ClipRatingControl(rating: null, onRate: enteredStars.add),
        ),
      ),
    );

    final eight = _star('Rate 8 out of 10');
    final icon = find.descendant(of: eight, matching: find.byType(CustomPaint));
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);

    expect(enteredStars, [8]);
    expect(playbackShortcuts, 0);
  });
}

Finder _ratingDescendant(Type type) => find.descendant(
  of: find.byType(ClipRatingControl),
  matching: find.byType(type),
);

Finder _star(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      widget.properties.button == true &&
      widget.properties.label == label,
);

Finder _paintedStar(String label) =>
    find.descendant(of: _star(label), matching: find.byType(CustomPaint));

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
