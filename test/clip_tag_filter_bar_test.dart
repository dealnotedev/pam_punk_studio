import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/clip_tag_filter_bar.dart';

void main() {
  testWidgets('filter controls change matching, remove a tag and clear all', (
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
              tags: const ['duo', 'clutch'],
              clipCount: 3,
              matchAll: true,
              onSearch: () => actions.add('search'),
              onMatchAllChanged: actions.add,
              onRemove: actions.add,
              onClear: () => actions.add('clear'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('3 clips'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
    await tester.tap(find.bySemanticsLabel('Search tags').first);
    expect(
      tester.getSemantics(find.text('Match all')),
      isSemantics(isSelected: true, isInMutuallyExclusiveGroup: true),
    );
    Focus.of(tester.element(find.text('Match any'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.tap(find.bySemanticsLabel('Remove duo filter'));
    await tester.tap(find.text('Clear all'));
    expect(actions, ['search', false, 'duo', 'clear']);
  });

  testWidgets('the compact bar keeps actions visible as long tags scroll', (
    tester,
  ) async {
    final removed = <String>[];
    Future<void> show(
      List<String> tags, {
      double width = 300,
      double scale = 2,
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
                onSearch: () {},
                onMatchAllChanged: (_) {},
                onRemove: removed.add,
                onClear: () {},
              ),
            ),
          ),
        ),
      ),
    );
    const long = 'The final comeback in a long match';
    await show(const [long]);
    expect(find.text('Match all'), findsNothing);
    expect(find.text('1 clip'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
    expect(
      find.bySemanticsLabel('Remove $long filter').hitTestable(),
      findsOneWidget,
    );

    await show(const [long, 'duo', 'ranked', 'solo']);
    expect(find.byType(Tooltip), findsNothing);
    final clear = find.bySemanticsLabel('Clear all');
    final clearPosition = tester.getCenter(clear);
    await tester.drag(
      find.text(long),
      const Offset(-700, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(clear), clearPosition);
    expect(find.text('Match any').hitTestable(), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Remove solo filter'));
    expect(removed, ['solo']);
    expect(tester.takeException(), isNull);

    await show(const ['duo', 'solo'], width: 640, scale: 1.25);
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('Remove duo filter').hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
