import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/clip_tags_dialog.dart';

void main() {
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

    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Edit tags'), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is Tooltip && widget.message == 'Remove Night',
      ),
    );
    final input = find.byType(TextField);
    await tester.enterText(input, '  action  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('Night'), findsNothing);

    await tester.enterText(input, '  Favorite  ');
    await tester.tap(find.text('Save tags'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save tags. Try again.'), findsOneWidget);
    expect(find.text('  Favorite  '), findsOneWidget);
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
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Unsaved');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Edit tags'), findsNothing);
    expect(saved, isFalse);
  });
}

class _DialogHarness extends StatelessWidget {
  const _DialogHarness({required this.tags, required this.onSave});

  final List<String> tags;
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
            onPressed: () =>
                showClipTagsDialog(context, tags: tags, onSave: onSave),
            child: const Text('Open dialog'),
          ),
        ),
      ),
    ),
  );
}
