import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/missing_clips_section.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('missing clips explain actions and copy their original folder', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final modified = DateTime(2026, 8, 1);
    final folder = Directory('Recordings').absolute;
    final folderPath = folder.path;
    final ratedPath = File.fromUri(folder.uri.resolve('Rated.mp4')).path;
    final missingPath = File.fromUri(folder.uri.resolve('Lost recording.mp4'))
        .path;
    final CatalogClip missing = (
      id: 1,
      path: missingPath,
      key: clipFileKey(missingPath, 100, modified),
      rating: null,
      tags: const ['Worth keeping'],
      recycledAt: null,
    );
    final missingClips = ValueNotifier<List<CatalogClip>>([missing]);
    final editorMode = ValueNotifier(false);
    final ratings = ValueNotifier({clipFileKey(ratedPath, 100, modified): 8});
    final recordings = _StaticGalleryController()
      ..value = GameplayRecordingScan(
        hasUnreadableFolders: false,
        folders: [
          GameplayRecordingFolder(
            path: folderPath,
            kinds: const [],
            clips: [
              (
                path: ratedPath,
                name: 'Rated.mp4',
                game: '',
                modified: modified,
                size: 100,
              ),
            ],
          ),
        ],
      );
    addTearDown(missingClips.dispose);
    addTearDown(editorMode.dispose);
    addTearDown(ratings.dispose);
    addTearDown(recordings.dispose);
    final located = <int>[];
    final searched = <int>[];
    final removed = <int>[];
    final clipboard = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: editorMode,
              builder: (context, editing, _) => HighlightsGallery(
                controller: recordings,
                ratings: ratings,
                missingClips: missingClips,
                showMissingClipActions: !editing,
                onOpen: (_) {},
                onLocateMissingClip: (clip) => located.add(clip.id),
                onSearchMissingClip: (clip) => searched.add(clip.id),
                onRemoveMissingClip: (clip) {
                  removed.add(clip.id);
                  missingClips.value = [];
                },
              ),
            ),
          ),
        ),
      );

      final missingTitle = find.text('Missing clips');
      final ratedTitle = find.text('Rated clips');
      Finder inMissingSection(Finder matching) => find.descendant(
        of: find.byType(MissingClipsSection),
        matching: matching,
      );
      expect(
        tester.getTopLeft(missingTitle).dy,
        lessThan(tester.getTopLeft(ratedTitle).dy),
      );
      expect(find.text('Lost recording.mp4'), findsOneWidget);
      final originalFolder = inMissingSection(find.text(folderPath));
      expect(originalFolder, findsOneWidget);
      expect(find.text(missingPath), findsNothing);
      expect(
        inMissingSection(find.bySemanticsLabel('Copy folder path $folderPath')),
        findsOneWidget,
      );
      final missingTitleStyle = tester.widget<Text>(missingTitle).style;
      final ratedTitleStyle = tester.widget<Text>(ratedTitle).style;
      expect(missingTitleStyle?.fontWeight, ratedTitleStyle?.fontWeight);
      expect(missingTitleStyle?.fontSize, ratedTitleStyle?.fontSize);
      expect(missingTitleStyle?.color, const Color(0xFFF1CB83));
      expect(find.text('Worth keeping'), findsOneWidget);
      expect(
        inMissingSection(findPunkGlyph(PunkGlyph.warning)),
        findsOneWidget,
      );
      expect(inMissingSection(find.byType(Tooltip)), findsNWidgets(3));
      for (final tooltip in [
        'Choose the video file to relink this clip.',
        'Search a folder and its subfolders for this video.',
        'Remove this catalog entry and its saved rating and tags.',
      ]) {
        expect(inMissingSection(find.byTooltip(tooltip)), findsOneWidget);
      }
      final removeButton = inMissingSection(
        find.bySemanticsLabel('Remove from catalog'),
      );
      expect(removeButton, findsOneWidget);
      expect(inMissingSection(findPunkGlyph(PunkGlyph.close)), findsOneWidget);
      expect(find.text('Remove from catalog'), findsNothing);
      expect(tester.takeException(), isNull);

      editorMode.value = true;
      await tester.pump();
      expect(missingTitle, findsOneWidget);
      expect(originalFolder, findsOneWidget);
      expect(find.text('Locate file'), findsNothing);
      expect(find.text('Find in…'), findsNothing);
      expect(removeButton, findsNothing);
      expect(inMissingSection(find.byType(Tooltip)), findsNothing);

      editorMode.value = false;
      await tester.pump();
      await tester.tap(inMissingSection(findPunkGlyph(PunkGlyph.chevronDown)));
      await tester.pump();
      expect(find.text('Lost recording.mp4'), findsNothing);
      expect(
        inMissingSection(find.bySemanticsLabel('Expand section')),
        findsOneWidget,
      );
      await tester.tap(inMissingSection(findPunkGlyph(PunkGlyph.chevronRight)));
      await tester.pump();
      expect(
        inMissingSection(find.bySemanticsLabel('Collapse section')),
        findsOneWidget,
      );
      await tester.tap(originalFolder);
      await tester.pumpAndSettle();
      expect(clipboard, [folderPath]);
      expect(find.text('Folder path copied.'), findsOneWidget);

      Finder actionInkWell(Finder child) => find.ancestor(
        of: inMissingSection(child),
        matching: find.byType(InkWell),
      );
      final locateSegment = actionInkWell(find.text('Locate file'));
      final findSegment = actionInkWell(find.text('Find in…'));
      final removeIcon = actionInkWell(findPunkGlyph(PunkGlyph.close));
      Material actionMaterial(Finder action) =>
          tester.element(action).findAncestorWidgetOfExactType<Material>()!;

      final searchSurface = actionMaterial(locateSegment);
      expect(actionMaterial(findSegment), same(searchSurface));
      expect(
        searchSurface.shape,
        isA<OutlinedBorder>().having(
          (shape) => shape.side.style,
          'border style',
          BorderStyle.solid,
        ),
      );
      final removeSurface = actionMaterial(removeIcon);
      expect(removeSurface, isNot(same(searchSurface)));
      expect(removeSurface.type, MaterialType.transparency);

      final locateRect = tester.getRect(locateSegment);
      final findRect = tester.getRect(findSegment);
      expect(locateRect.width, closeTo(findRect.width, 0.01));
      expect(locateRect.top, findRect.top);
      expect(locateRect.bottom, findRect.bottom);
      expect(findRect.left - locateRect.right, inInclusiveRange(0, 2));
      await tester.tapAt(locateRect.centerLeft + const Offset(4, 0));
      expect(located, [missing.id]);
      await tester.tapAt(findRect.centerRight - const Offset(4, 0));
      expect(searched, [missing.id]);
      await tester.tap(removeButton);
      await tester.pump();
      expect(removed, [missing.id]);
      expect(missingTitle, findsNothing);
      expect(ratedTitle, findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  @override
  void start() {}
}
