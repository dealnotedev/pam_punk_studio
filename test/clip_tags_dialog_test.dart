import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/clip_tag_chip.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_tags.dart';
import 'package:pam_punk_studio/src/editor/clip_tags_dialog.dart';

void main() {
  testWidgets('loads saved tags and lists the most frequently used first', (
    tester,
  ) async {
    final suggestions = Completer<List<ClipTagSuggestion>>();
    await tester.pumpWidget(
      _DialogHarness(
        tags: const ['Action'],
        loadSuggestions: () => suggestions.future,
        onSave: (_) async {},
      ),
    );

    await tester.tap(find.text('Open dialog'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(ClipTagChip, 'Action'), findsOneWidget);
    expect(find.text('Clutch'), findsNothing);

    suggestions.complete(const [
      (name: 'Stealth', usageCount: 0),
      (name: 'Night', usageCount: 2),
      (name: 'Clutch', usageCount: 8),
      (name: 'Ambush', usageCount: 0),
    ]);
    await tester.pumpAndSettle();

    expect(find.text('Frequently used'), findsOneWidget);
    expect(find.text('More tags'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Clutch')).dy,
      lessThan(tester.getTopLeft(find.text('Night')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Ambush')).dy,
      lessThan(tester.getTopLeft(find.text('Stealth')).dy),
    );
  });

  testWidgets(
    'matches saved tags by part of the name and prefers exact matches',
    (tester) async {
      final saves = <List<String>>[];
      await tester.pumpWidget(
        _DialogHarness(
          loadSuggestions: () async => const [
            (name: 'Last Clutch', usageCount: 4),
            (name: 'Clutch Save', usageCount: 6),
            (name: 'Clutch', usageCount: 1),
            (name: 'Night', usageCount: 0),
          ],
          onSave: (tags) async => saves.add(tags),
        ),
      );
      await _openDialog(tester);
      expect(find.text('No tags on this video'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );

      final input = find.byType(TextField);
      final searchY = tester.getTopLeft(input).dy;
      await tester.enterText(input, '  CLUTCH  ');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(input).dy, searchY);
      expect(find.textContaining('Create '), findsNothing);
      expect(find.text('Night'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Clutch')).dy,
        lessThan(tester.getTopLeft(find.text('Clutch Save')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Clutch Save')).dy,
        lessThan(tester.getTopLeft(find.text('Last Clutch')).dy),
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Last Clutch'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Last Clutch'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ClipTagChip, 'Clutch'), findsOneWidget);
      expect(find.widgetWithText(ClipTagChip, 'Last Clutch'), findsOneWidget);
      expect(
        tester
            .widget<PunkCheckbox>(find.widgetWithText(PunkCheckbox, 'Clutch'))
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<PunkCheckbox>(
              find.widgetWithText(PunkCheckbox, 'Clutch Save'),
            )
            .value,
        isFalse,
      );

      await tester.tap(find.text('Save tags'));
      await tester.pumpAndSettle();
      expect(saves, [
        ['Clutch', 'Last Clutch'],
      ]);
    },
  );

  testWidgets('saves selected tags without turning search text into a tag', (
    tester,
  ) async {
    final saves = <List<String>>[];
    await tester.pumpWidget(
      _DialogHarness(onSave: (tags) async => saves.add(tags)),
    );
    await _openDialog(tester);
    expect(find.text('No saved tags yet'), findsOneWidget);

    final input = find.byType(TextField);
    await tester.enterText(input, '  Favorite  ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create “Favorite”'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ClipTagChip, 'Favorite'), findsOneWidget);

    await tester.enterText(input, 'Still searching');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Create “Still searching”'), findsOneWidget);
    expect(find.widgetWithText(ClipTagChip, 'Still searching'), findsNothing);
    await tester.tap(find.text('Save tags'));
    await tester.pumpAndSettle();
    expect(saves, [
      ['Favorite'],
    ]);
  });

  testWidgets('keeps the tag draft available after a failed save', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 420);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final saves = <List<String>>[];
    await tester.pumpWidget(
      _DialogHarness(
        tags: const ['Action', 'Night'],
        onSave: (tags) async {
          saves.add(tags);
          if (saves.length == 1) throw StateError('Could not save.');
        },
      ),
    );

    await _openDialog(tester);
    expect(find.text('Edit tags'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Remove Night'));
    await tester.enterText(find.byType(TextField), 'Favorite');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create “Favorite”'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save tags'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save tags. Try again.'), findsOneWidget);
    expect(find.widgetWithText(ClipTagChip, 'Action'), findsOneWidget);
    expect(find.widgetWithText(ClipTagChip, 'Favorite'), findsOneWidget);
    expect(find.widgetWithText(ClipTagChip, 'Night'), findsNothing);
    expect(saves, [
      ['Action', 'Favorite'],
    ]);

    await tester.tap(find.text('Save tags'));
    await tester.pumpAndSettle();
    expect(find.text('Edit tags'), findsNothing);
    expect(saves, [
      ['Action', 'Favorite'],
      ['Action', 'Favorite'],
    ]);
  });

  testWidgets('Escape dismisses a tag draft without saving it', (tester) async {
    var saved = false;
    await tester.pumpWidget(
      _DialogHarness(tags: const ['Action'], onSave: (_) async => saved = true),
    );
    await _openDialog(tester);
    await tester.enterText(find.byType(TextField), 'Unsaved');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create “Unsaved”'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Edit tags'), findsNothing);
    expect(saved, isFalse);
  });

  testWidgets('tag actions stay disabled until saving finishes', (
    tester,
  ) async {
    final saved = Completer<void>();
    await tester.pumpWidget(
      _DialogHarness(tags: const ['Night'], onSave: (_) => saved.future),
    );
    await _openDialog(tester);
    final cancel = find.widgetWithText(CustomButton, 'Cancel');
    final save = find.widgetWithText(CustomButton, 'Save tags');
    expect(
      tester.widget<CustomButton>(cancel).style,
      CustomButtonStyle.outlined,
    );
    expect(tester.widget<CustomButton>(save).style, CustomButtonStyle.primary);
    await tester.tap(find.bySemanticsLabel('Remove Night'));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    expect(tester.widget<CustomButton>(cancel).onTap, isNull);
    expect(tester.widget<CustomButton>(save).onTap, isNull);
    expect(tester.widget<CustomButton>(save).loading, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Edit tags'), findsOneWidget);
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.text('Edit tags'), findsNothing);
  });

  testWidgets('can retry loading saved tags without losing the selection', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      _DialogHarness(
        tags: const ['Action'],
        loadSuggestions: () async {
          if (++attempts == 1) throw StateError('Could not load saved tags.');
          return const [(name: 'Night', usageCount: 2)];
        },
        onSave: (_) async {},
      ),
    );
    await _openDialog(tester);
    expect(find.text('Could not load saved tags.'), findsOneWidget);
    expect(find.widgetWithText(ClipTagChip, 'Action'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load saved tags.'), findsNothing);
    expect(find.widgetWithText(ClipTagChip, 'Action'), findsOneWidget);
    expect(find.widgetWithText(PunkCheckbox, 'Night'), findsOneWidget);
  });
}

Future<void> _openDialog(WidgetTester tester) async {
  await tester.tap(find.text('Open dialog'));
  await tester.pumpAndSettle();
}

Future<List<ClipTagSuggestion>> _noSuggestions() async => const [];

class _DialogHarness extends StatelessWidget {
  const _DialogHarness({
    this.tags = const [],
    this.loadSuggestions = _noSuggestions,
    required this.onSave,
  });

  final List<String> tags;
  final Future<List<ClipTagSuggestion>> Function() loadSuggestions;
  final Future<void> Function(List<String>) onSave;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: Themes.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showClipTagsDialog(
              context,
              tags: tags,
              loadSuggestions: loadSuggestions,
              onSave: onSave,
            ),
            child: const Text('Open dialog'),
          ),
        ),
      ),
    ),
  );
}
