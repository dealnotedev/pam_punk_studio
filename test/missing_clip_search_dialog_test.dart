import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search_dialog.dart';

void main() {
  final folder = Directory('search-folder').absolute;

  MissingClipMatch match(
    String relativePath, {
    bool sameName = true,
    bool sameModifiedTime = true,
  }) {
    final path = File.fromUri(folder.uri.resolve(relativePath)).path;
    return (
      path: path,
      key: clipFileKey(path, 100, DateTime.utc(2026, 12)),
      sameName: sameName,
      sameModifiedTime: sameModifiedTime,
    );
  }

  Future<BuildContext> gallery(WidgetTester tester, ThemeData theme) async {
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

  testWidgets(
    'scrolls relative paths in a narrow window and returns the chosen match',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 440);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final context = await gallery(tester, Themes.dark);
      final last = match('Last/Renamed.mp4', sameName: false);
      final selection = chooseMissingClipMatch(context, folder, [
        match('First/Recording.mp4'),
        for (var i = 0; i < 10; i++)
          match('Backup $i/Recording.mp4', sameModifiedTime: false),
        last,
      ]);
      await tester.pumpAndSettle();

      final cancel = find.widgetWithText(CustomButton, 'Cancel');
      final cancelBounds = tester.getRect(cancel);
      expect(
        find.text('First${Platform.pathSeparator}Recording.mp4'),
        findsOneWidget,
      );
      expect(
        find.text('Same name, size, and modification time'),
        findsOneWidget,
      );
      final lastPath = find.text('Last${Platform.pathSeparator}Renamed.mp4');
      await tester.scrollUntilVisible(
        lastPath,
        120,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(cancel), cancelBounds);
      expect(find.text('Same size and modification time'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(lastPath);
      await tester.pumpAndSettle();
      expect(await selection, last);
    },
  );

  testWidgets('Cancel and Escape dismiss matches without relinking', (
    tester,
  ) async {
    final context = await gallery(tester, Themes.light);
    final matches = [match('Recording.mp4', sameModifiedTime: false)];
    final selection = chooseMissingClipMatch(context, folder, matches);
    await tester.pumpAndSettle();
    expect(find.text('Same name and size'), findsOneWidget);
    final cancel = find.widgetWithText(CustomButton, 'Cancel');
    expect(
      tester.widget<CustomButton>(cancel).style,
      CustomButtonStyle.outlined,
    );
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(await selection, isNull);

    final retry = chooseMissingClipMatch(context, folder, matches);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await retry, isNull);
  });
}
