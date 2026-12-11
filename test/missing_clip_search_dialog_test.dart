import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search_dialog.dart';

void main() {
  testWidgets(
    'lists matching files by relative path and returns the chosen match',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 440);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final folder = Directory('search-folder').absolute;
      MissingClipMatch match(String relativePath, {required bool sameName}) {
        final path = File.fromUri(folder.uri.resolve(relativePath)).path;
        return (
          path: path,
          key: clipFileKey(path, 100, DateTime.utc(2026, 12)),
          sameName: sameName,
          sameModifiedTime: true,
        );
      }

      final first = match('First/Recording.mp4', sameName: true);
      final second = match('Second/Renamed.mp4', sameName: false);
      Future<MissingClipMatch?>? selection;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => selection = chooseMissingClipMatch(
                  context,
                  folder,
                  [first, second],
                ),
                child: const Text('Search folder'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Search folder'));
      await tester.pumpAndSettle();

      final firstPath = find.text(
        'First${Platform.pathSeparator}Recording.mp4',
      );
      final secondPath = find.text(
        'Second${Platform.pathSeparator}Renamed.mp4',
      );
      expect(firstPath, findsOneWidget);
      expect(
        find.text('Same name, size, and modification time'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        secondPath,
        64,
        scrollable: find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Scrollable),
        ),
      );
      expect(secondPath, findsOneWidget);
      expect(find.text('Same size and modification time'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(secondPath);
      await tester.pumpAndSettle();
      expect(await selection, second);
    },
  );
}
