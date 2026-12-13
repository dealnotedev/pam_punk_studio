import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/clip_tag_chip.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_tags.dart';
import 'package:pam_punk_studio/src/gallery/clip_tag_search.dart';

void main() {
  testWidgets('searches existing tags and applies the best match on Enter', (
    tester,
  ) async {
    final changes = <String>[];
    await _showSearch(tester, onToggle: changes.add);

    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text('Frequently used'), findsOneWidget);
    expect(find.text('More tags'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Untagged')).dy,
      lessThan(tester.getTopLeft(find.text('Frequently used')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Last clutch')).dy,
      lessThan(tester.getTopLeft(find.text('More tags')).dy),
    );
    expect(find.text('6 clips'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Clutch save')).dy,
      lessThan(tester.getTopLeft(find.text('Duo')).dy),
    );

    await tester.enterText(field, 'unknown');
    await tester.pumpAndSettle();
    expect(find.text('No matching tags'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.selection.baseOffset, 6);
    await tester.enterText(field, '  CLUTCH ');
    await tester.pumpAndSettle();
    expect(find.text('Duo'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Clutch')).dy,
      lessThan(tester.getTopLeft(find.text('Clutch save')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Clutch save')).dy,
      lessThan(tester.getTopLeft(find.text('Last clutch')).dy),
    );
    expect(changes, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, ['Clutch']);
    expect(find.text('Clutch'), findsNothing);
    expect(find.text('  CLUTCH '), findsNothing);
  });

  testWidgets('Untagged is available without any tags or clips', (
    tester,
  ) async {
    var toggles = 0;
    final focus = await _showSearch(
      tester,
      compact: true,
      untagged: true,
      suggestions: const [],
      onToggle: (_) => fail('Untagged must not select a named tag'),
      onToggleUntagged: () => toggles++,
    );
    expect(find.text('1'), findsOneWidget);
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(find.text('Untagged'), findsOneWidget);
    expect(find.text('0 clips'), findsOneWidget);
    expect(find.text('Frequently used'), findsNothing);
    expect(find.byType(ClipTagChip), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(toggles, 1);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('search distinguishes Untagged from a tag with the same name', (
    tester,
  ) async {
    var toggles = 0;
    final changes = <String>[];
    final focus = await _showSearch(
      tester,
      untaggedCount: 7,
      suggestions: const [(name: 'Untagged', usageCount: 3)],
      onToggle: changes.add,
      onToggleUntagged: () => toggles++,
    );
    final field = find.byType(TextField);
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.enterText(field, ' TAggEd ');
    await tester.pumpAndSettle();
    expect(find.text('Untagged'), findsNWidgets(2));
    expect(find.widgetWithText(ClipTagChip, 'Untagged'), findsOneWidget);
    expect(find.text('7 clips'), findsOneWidget);
    expect(find.text('3 clips'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(toggles, 1);
    expect(changes, isEmpty);

    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'UNTAGGED');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, ['Untagged']);
    expect(toggles, 1);
  });

  testWidgets('the compact button and focus shortcut open the same picker', (
    tester,
  ) async {
    final changes = <String>[];
    final focus = await _showSearch(
      tester,
      compact: true,
      onToggle: changes.add,
    );
    final button = find.byTooltip('Search tags (Ctrl+F)');
    expect(find.text('1'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.getRect(find.byType(TextField)).right, lessThan(300));
    await tester.enterText(find.byType(TextField), 'solo');
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(changes, isEmpty);

    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duo'));
    await tester.pumpAndSettle();
    expect(changes, ['Duo']);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(500, 350));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(changes, ['Duo']);
  });

  testWidgets('compact Clear all stays visible while searching and scrolling', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var clears = 0;
    final focus = await _showSearch(
      tester,
      compact: true,
      selectedKeys: const {'duo', 'solo'},
      onClear: () => clears++,
      onToggle: (_) => fail('Clearing should not toggle a tag'),
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    final clear = find.text('Clear all');
    final field = find.byType(TextField);
    final top = tester.getTopLeft(clear);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('Clutch').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(clear), top);
    await tester.enterText(field, 'no matches');
    await tester.pumpAndSettle();
    expect(find.text('No matching tags'), findsOneWidget);
    expect(tester.getTopLeft(clear), top);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(clears, 1);
    expect(field, findsNothing);
  });

  testWidgets('keyboard users can clear Untagged in the compact picker', (
    tester,
  ) async {
    var clears = 0;
    final focus = await _showSearch(
      tester,
      compact: true,
      untagged: true,
      onClear: () => clears++,
      onToggle: (_) => fail('Clearing should not toggle a tag'),
    );
    for (final key in [
      LogicalKeyboardKey.escape,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
    ]) {
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(find.text('Clear all'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      if (key == LogicalKeyboardKey.escape) expect(clears, 0);
    }
    expect(clears, 2);
  });

  testWidgets('keyboard navigation keeps matching tags visible', (
    tester,
  ) async {
    final changes = <String>[];
    final focus = await _showSearch(
      tester,
      onToggle: changes.add,
      suggestions: [
        for (var i = 10; i < 50; i++) (name: 'Tag $i', usageCount: i),
      ],
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.enterText(find.byType(TextField), 'tag ');
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('Tag 29').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, ['Tag 29']);
  });

  testWidgets('the tag list scrolls to the menu edges with inset end rows', (
    tester,
  ) async {
    final focus = await _showSearch(
      tester,
      onToggle: (_) {},
      suggestions: [
        for (var i = 10; i < 50; i++) (name: 'Tag $i', usageCount: i),
      ],
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    final menu = find.ancestor(of: list, matching: find.byType(Material)).first;
    expect(tester.getRect(list), tester.getRect(menu));

    Rect row(String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    );
    final bounds = tester.getRect(list);
    const inset = 8.0;
    final first = row('Untagged');
    expect(first.top - bounds.top, closeTo(inset, .01));
    expect(first.left - bounds.left, closeTo(inset, .01));
    expect(bounds.right - first.right, closeTo(inset, .01));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(bounds.bottom - row('Tag 45').bottom, closeTo(inset, .01));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(row('Untagged').top - bounds.top, closeTo(inset, .01));
  });

  testWidgets('changing the library updates the search while it is open', (
    tester,
  ) async {
    final changes = <String>[];
    final focus = await _showSearch(tester, onToggle: changes.add);
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Duo');
    await tester.pumpAndSettle();
    await _showSearch(
      tester,
      focusNode: focus,
      onToggle: changes.add,
      suggestions: const [(name: 'Duo win', usageCount: 1)],
    );
    await tester.pumpAndSettle();
    expect(find.text('Duo win'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Duo win'), findsNothing);
    expect(changes, isEmpty);
  });

  testWidgets('changing pane width dismisses the active query', (tester) async {
    final changes = <String>[];
    final focus = await _showSearch(tester, onToggle: changes.add);
    for (final compact in [true, false]) {
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Duo');
      await tester.pumpAndSettle();
      await _showSearch(
        tester,
        compact: compact,
        focusNode: focus,
        onToggle: changes.add,
      );
      await tester.pumpAndSettle();
      expect(find.text('Duo'), findsNothing);
      expect(changes, isEmpty);
    }
  });
}

Future<FocusNode> _showSearch(
  WidgetTester tester, {
  required ValueChanged<String> onToggle,
  bool compact = false,
  Set<String> selectedKeys = const {'duo'},
  VoidCallback? onClear,
  bool untagged = false,
  int untaggedCount = 0,
  VoidCallback? onToggleUntagged,
  FocusNode? focusNode,
  List<ClipTagSuggestion> suggestions = const [
    (name: 'Clutch', usageCount: 1),
    (name: 'Last clutch', usageCount: 3),
    (name: 'Duo', usageCount: 5),
    (name: 'Clutch save', usageCount: 6),
    (name: 'Solo', usageCount: 4),
  ],
}) async {
  final focus = focusNode ?? FocusNode();
  if (focusNode == null) addTearDown(focus.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                fail('Space must not start playback while searching tags'),
          },
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: compact ? 300 : 240,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: compact ? null : 240,
                    child: ClipTagSearch(
                      compact: compact,
                      focusNode: focus,
                      suggestions: suggestions,
                      selectedKeys: untagged ? const {} : selectedKeys,
                      onClear: onClear,
                      untagged: untagged,
                      untaggedCount: untaggedCount,
                      onToggleUntagged: onToggleUntagged ?? () {},
                      onToggle: onToggle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return focus;
}
