import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/clip_tag_chip.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/clip_tag_filter_bar.dart';

void main() {
  testWidgets('wide title opens the picker and keeps match and clear actions', (
    tester,
  ) async {
    final actions = <Object>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () =>
                  actions.add('play'),
            },
            child: ClipTagFilterBar(
              tags: const ['duo', 'clutch', 'solo'],
              clipCount: 3,
              matchAll: true,
              onSearch: () => actions.add('search'),
              onMatchAllChanged: actions.add,
              onClear: () => actions.add('clear'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('3 clips'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
    expect(find.byType(ClipTagChip), findsNothing);
    await tester.tap(find.bySemanticsLabel('Search tags').first);
    await tester.tap(find.text('duo, clutch, solo'));
    expect(
      tester.getSemantics(find.text('Match all')),
      isSemantics(isSelected: true, isInMutuallyExclusiveGroup: true),
    );
    Focus.of(tester.element(find.text('Match any'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.tap(find.text('Clear all'));
    expect(actions, ['search', 'search', false, 'clear']);
  });

  testWidgets('compact matching sits beside the count only for multiple tags', (
    tester,
  ) async {
    final actions = <Object>[];
    await _showCompact(tester, const ['duo'], actions);
    expect(find.text('1 clip'), findsOneWidget);
    expect(find.text('Match any'), findsNothing);
    expect(find.byType(Tooltip), findsNothing);
    expect(find.bySemanticsLabel('Clear all'), findsNothing);
    await tester.tap(find.text('duo'));

    await _showCompact(tester, const ['duo', 'solo'], actions);
    expect(find.bySemanticsLabel('Clear all'), findsNothing);
    expect(find.byTooltip('Show menu'), findsNothing);
    expect(find.text('Match all'), findsNothing);
    expect(
      tester.getCenter(find.text('1 clip')).dy,
      closeTo(tester.getCenter(find.text('Match any')).dy, 1),
    );
    await tester.tap(find.text('duo, solo'));
    await tester.tap(find.text('Match any'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Match any').last),
      isSemantics(isSelected: true, isInMutuallyExclusiveGroup: true),
    );
    expect(
      tester.getSemantics(find.text('Match all')),
      isSemantics(isSelected: false, isInMutuallyExclusiveGroup: true),
    );
    await tester.tap(find.text('Match all'));
    await tester.pumpAndSettle();
    expect(actions, ['search', 'search', true]);
  });

  testWidgets('widening the gallery dismisses the compact match menu', (
    tester,
  ) async {
    final actions = <Object>[];
    const tags = ['duo', 'solo'];
    await _showCompact(tester, tags, actions);
    await tester.tap(find.text('Match any'));
    await tester.pumpAndSettle();
    expect(find.text('Match all'), findsOneWidget);

    await _showCompact(tester, tags, actions, width: 500);
    await tester.pumpAndSettle();
    expect(find.text('Match all'), findsOneWidget);
    expect(find.text('Match any'), findsOneWidget);
    expect(actions, isEmpty);
    await tester.tap(find.text('Match all'));
    expect(actions, [true]);
  });

  testWidgets('compact title preserves the hidden count and full tag names', (
    tester,
  ) async {
    final actions = <Object>[];
    await _showCompact(tester, const ['a', 'b', 'c'], actions);
    expect(find.text('a'), findsOneWidget);
    expect(find.textContaining('+2'), findsOneWidget);
    expect(find.bySemanticsLabel('a, b, c'), findsOneWidget);

    const long = 'The final comeback in a long match';
    await _showCompact(tester, const [long, 'solo'], actions);
    expect(find.textContaining('+1'), findsOneWidget);
    await tester.tap(find.textContaining('+1'));

    await _showCompact(
      tester,
      const [long, 'duo', 'ranked', 'solo'],
      actions,
      scale: 2,
    );
    expect(find.textContaining('+3').hitTestable(), findsOneWidget);
    expect(find.text('Match any').hitTestable(), findsOneWidget);
    await tester.tap(find.text(long));
    expect(actions, ['search', 'search']);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _showCompact(
  WidgetTester tester,
  List<String> tags,
  List<Object> actions, {
  double scale = 1,
  double width = 300,
}) => tester.pumpWidget(
  MaterialApp(
    theme: Themes.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: SizedBox(
          width: width,
          child: ClipTagFilterBar(
            tags: tags,
            clipCount: 1,
            matchAll: false,
            onSearch: () => actions.add('search'),
            onMatchAllChanged: actions.add,
            onClear: () => actions.add('clear'),
          ),
        ),
      ),
    ),
  ),
);
