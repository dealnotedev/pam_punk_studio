import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/punk_dialog.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_removal_dialog.dart';

Future<BuildContext> _gallery(WidgetTester tester, ThemeData theme) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

void main() {
  for (final count in [1, 2]) {
    testWidgets('text-only deletion confirmation for a selection of $count', (
      tester,
    ) async {
      final context = await _gallery(tester, Themes.light);
      final result = confirmMissingClipsRemoval(
        context,
        clipCount: count,
        projectsWithLayers: 0,
      );
      await tester.pumpAndSettle();
      expect(find.byType(PunkDialog), findsOneWidget);
      expect(find.byType(PunkDialogItem), findsNothing);
      expect(find.byType(ListView), findsNothing);
      expect(
        find.text(
          count == 1 ? 'Delete saved clip data?' : 'Delete data for 2 clips?',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('permanently deletes'), findsOneWidget);
      expect(
        find.textContaining(
          count == 1
              ? 'edits, rating, tags and viewing history'
              : 'edits, ratings, tags and viewing history',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          count == 1
              ? 'Your video file stays intact.'
              : 'Your video files stay intact.',
        ),
        findsOneWidget,
      );
      final cancel = find.widgetWithText(CustomButton, 'Cancel');
      final delete = find.widgetWithText(CustomButton, 'Delete data');
      expect(
        tester.widget<CustomButton>(cancel).style,
        CustomButtonStyle.primary,
      );
      expect(
        tester.widget<CustomButton>(delete).style,
        CustomButtonStyle.outlined,
      );
      expect(tester.getSize(cancel), tester.getSize(delete));
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(await result, isTrue);
    });

    testWidgets('warns about merged projects for a selection of $count', (
      tester,
    ) async {
      final context = await _gallery(tester, Themes.light);
      final result = confirmMissingClipsRemoval(
        context,
        clipCount: count,
        projectsWithLayers: 1,
        hasMultipleProjects: true,
        totalProjects: 3,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('All 3 saved projects will be deleted.'),
        findsOneWidget,
      );
      expect(find.textContaining('saved layers'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    });
  }

  testWidgets('batch actions stay visible for 500 clips in a small window', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final context = await _gallery(tester, Themes.dark);
    final result = confirmMissingClipsRemoval(
      context,
      clipCount: 500,
      projectsWithLayers: 2,
    );
    await tester.pumpAndSettle();
    expect(find.text('Delete data for 500 clips?'), findsOneWidget);
    expect(find.textContaining('2 clips have saved layers.'), findsOneWidget);
    expect(find.byType(ListView), findsNothing);
    await tester.tap(find.text('Delete data'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('Cancel, Escape and outside clicks keep saved clip data', (
    tester,
  ) async {
    for (final dismiss in <Future<void> Function()>[
      () => tester.tap(find.text('Cancel')),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => tester.tapAt(const Offset(4, 4)),
    ]) {
      final context = await _gallery(tester, Themes.dark);
      final result = confirmMissingClipsRemoval(
        context,
        clipCount: 1,
        projectsWithLayers: 0,
      );
      await tester.pumpAndSettle();
      await dismiss();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(await result, isFalse);
    }
  });
}
