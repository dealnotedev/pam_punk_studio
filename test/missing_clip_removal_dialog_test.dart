import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_removal_dialog.dart';

import 'punk_glyph_finder.dart';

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
  testWidgets('deletion warns about permanent data loss and wraps filenames', (
    tester,
  ) async {
    const name = 'Hunt Showdown 2026.12.11 - 02.34.51.15.Hunter killed.DVR.mp4';
    final context = await _gallery(tester, Themes.light);
    final result = confirmMissingClipRemoval(context, name);
    await tester.pumpAndSettle();

    final title = find.text('Delete saved clip data?');
    final surface = find
        .ancestor(of: title, matching: find.byType(Material))
        .first;
    expect(tester.getSize(surface).width, 432);
    expect(findPunkGlyph(PunkGlyph.movie), findsOneWidget);
    final filename = tester.renderObject<RenderParagraph>(find.text(name));
    expect(filename.didExceedMaxLines, isFalse);
    expect(
      find.textContaining('permanently deletes all saved data'),
      findsOneWidget,
    );
    expect(
      find.textContaining('edits, rating, tags and viewing history'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Your video file stays intact.'),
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

  testWidgets('Cancel, Escape and outside clicks keep saved clip data', (
    tester,
  ) async {
    for (final dismiss in <Future<void> Function()>[
      () => tester.tap(find.text('Cancel')),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => tester.tapAt(const Offset(4, 4)),
    ]) {
      final context = await _gallery(tester, Themes.dark);
      final result = confirmMissingClipRemoval(context, 'Missing.mp4');
      await tester.pumpAndSettle();
      await dismiss();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(await result, isFalse);
    }
  });

  testWidgets('actions stay reachable in a small window with a long filename', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final context = await _gallery(tester, Themes.dark);
    final name = '${'a' * 180}.mp4';
    final result = confirmMissingClipRemoval(context, name);
    await tester.pumpAndSettle();
    final filename = tester.renderObject<RenderParagraph>(find.text(name));
    expect(filename.didExceedMaxLines, isFalse);
    await tester.ensureVisible(find.text('Delete data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete data'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });
}
