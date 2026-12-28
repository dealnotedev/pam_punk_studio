import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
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
  CatalogClip missing(int index) {
    final path = File('Folder $index/Clip.mp4').absolute.path;
    return (
      id: null,
      path: path,
      key: clipFileKey(path, 5, DateTime.utc(2026, 12, 11)),
      createdAtUs: null,
      rating: null,
      tags: const [],
      recycledAt: null,
    );
  }

  testWidgets('one batch confirmation distinguishes files with the same name', (
    tester,
  ) async {
    final context = await _gallery(tester, Themes.light);
    final clips = [missing(1), missing(2)];
    final result = confirmMissingClipsRemoval(
      context,
      clips,
      projectsWithLayers: 1,
    );
    await tester.pumpAndSettle();
    expect(find.text('Delete data for 2 clips?'), findsOneWidget);
    expect(find.text('1 clip has saved layers.'), findsOneWidget);
    expect(
      find.textContaining('permanently deletes saved edits'),
      findsOneWidget,
    );
    expect(find.textContaining('video files stay intact'), findsOneWidget);
    expect(find.text('Clip.mp4'), findsNWidgets(2));
    for (final clip in clips) {
      expect(find.text(File(clip.path).parent.path), findsOneWidget);
    }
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
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });

  testWidgets('batch actions stay visible for a long list in a small window', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final context = await _gallery(tester, Themes.dark);
    final clips = List.generate(500, missing);
    final result = confirmMissingClipsRemoval(
      context,
      clips,
      projectsWithLayers: 2,
    );
    await tester.pumpAndSettle();
    expect(find.text('Delete data for 500 clips?'), findsOneWidget);
    expect(find.text('2 clips have saved layers.'), findsOneWidget);
    expect(find.text(File(clips.last.path).parent.path), findsNothing);
    await tester.tap(find.text('Delete data'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('a merged clip warns that every project will be removed', (
    tester,
  ) async {
    final context = await _gallery(tester, Themes.light);
    final result = confirmMissingClipsRemoval(
      context,
      [missing(1)],
      projectsWithLayers: 1,
      hasMultipleProjects: true,
      totalProjects: 2,
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('All 2 saved projects will be deleted.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });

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
