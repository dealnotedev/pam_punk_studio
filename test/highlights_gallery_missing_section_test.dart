import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/catalog/project_summary.dart';
import 'package:pam_punk_studio/src/editor/clip_workspace.dart';
import 'package:pam_punk_studio/src/gallery/gallery_section_header.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/missing_clips_section.dart';

import 'gallery_navigation.dart';
import 'punk_glyph_finder.dart';

void main() {
  testWidgets('missing clips explain actions and copy their original folder', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(396, 820);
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
      createdAtUs: null,
      rating: null,
      tags: const ['Worth keeping'],
      recycledAt: null,
    );
    final missingClips = ValueNotifier<List<CatalogClip>>([missing]);
    final selection = ValueNotifier<String?>(null);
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
                created: modified,
                modified: modified,
                size: 100,
              ),
            ],
          ),
        ],
      );
    addTearDown(missingClips.dispose);
    addTearDown(selection.dispose);
    addTearDown(ratings.dispose);
    addTearDown(recordings.dispose);
    final located = <ClipFileKey>[];
    final searched = <ClipFileKey>[];
    final removed = <ClipFileKey>[];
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
            body: ValueListenableBuilder(
              valueListenable: selection,
              builder: (context, path, _) => ClipWorkspace(
                gallery: HighlightsGallery(
                  controller: recordings,
                  ratings: ratings,
                  missingClips: missingClips,
                  selectedPath: path,
                  onOpen: (path) => selection.value = path,
                  onLocateMissingClip: (clip) => located.add(clip.key),
                  onSearchMissingClip: (clip) => searched.add(clip.key),
                  onRemoveMissingClip: (clip) {
                    removed.add(clip.key);
                    missingClips.value = [];
                  },
                ),
                editorBuilder: path == null
                    ? null
                    : (_) => const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );

      final missingTitle = find.text('Missing clips');
      final recording = find.byKey(ValueKey(ratedPath));
      Finder inMissingSection(Finder matching) => find.descendant(
        of: find.byType(MissingClipsSection),
        matching: matching,
      );
      expect(
        tester.getTopLeft(missingTitle).dy,
        lessThan(tester.getTopLeft(recording).dy),
      );
      expect(find.text('Lost recording.mp4'), findsOneWidget);
      final header = inMissingSection(find.byType(GallerySectionHeader));
      final content = find
          .descendant(of: header, matching: find.byType(Column))
          .first;
      final card = inMissingSection(find.byKey(ValueKey(missing.key)));
      expect(
        tester.getTopLeft(card).dy - tester.getBottomLeft(content).dy,
        closeTo(12, .01),
      );
      final originalFolder = inMissingSection(find.text(folderPath));
      expect(originalFolder, findsOneWidget);
      expect(find.text(missingPath), findsNothing);
      expect(
        inMissingSection(find.bySemanticsLabel('Copy folder path $folderPath')),
        findsOneWidget,
      );
      final missingTitleStyle = tester
          .widget<RichText>(
            find.descendant(of: missingTitle, matching: find.byType(RichText)),
          )
          .text
          .style!;
      expect(missingTitleStyle.fontWeight, FontWeight.w700);
      expect(missingTitleStyle.fontSize, 15);
      expect(missingTitleStyle.color, const Color(0xFFF1CB83));
      expect(find.text('Worth keeping'), findsOneWidget);
      expect(
        inMissingSection(findPunkGlyph(PunkGlyph.warning)),
        findsOneWidget,
      );
      expect(inMissingSection(find.byType(Tooltip)), findsNWidgets(3));
      for (final tooltip in [
        'Choose the video file to relink this clip.',
        'Search a folder and its subfolders for this video.',
        'Delete all saved data for this clip.',
      ]) {
        expect(inMissingSection(find.byTooltip(tooltip)), findsOneWidget);
      }
      final removeButton = inMissingSection(
        find.bySemanticsLabel('Delete saved clip data'),
      );
      expect(removeButton, findsOneWidget);
      expect(inMissingSection(findPunkGlyph(PunkGlyph.close)), findsOneWidget);
      expect(find.text('Delete saved clip data'), findsNothing);
      expect(tester.takeException(), isNull);

      await selectLibrarySection(tester, 'Rated');
      expect(recording, findsOneWidget);
      expect(missingTitle, findsNothing);
      expect(originalFolder, findsNothing);
      expect(find.text('Locate file'), findsNothing);
      expect(find.text('Find in…'), findsNothing);
      expect(removeButton, findsNothing);
      expect(inMissingSection(find.byType(Tooltip)), findsNothing);

      await selectLibrarySection(tester, 'All recordings');
      await tester.tap(inMissingSection(findPunkGlyph(PunkGlyph.chevronDown)));
      await tester.pumpAndSettle();
      expect(find.text('Lost recording.mp4'), findsNothing);

      // The wide editor hides Missing clips without changing its expansion.
      tester.view.physicalSize = const Size(1200, 820);
      await tester.pumpAndSettle();
      final position = tester.getTopLeft(recording);
      await tester.tap(recording);
      await tester.pumpAndSettle();
      expect(selection.value, ratedPath);
      expect(missingTitle, findsNothing);
      expect(recording, findsOneWidget);
      selection.value = null;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(recording), position);
      expect(missingTitle, findsOneWidget);
      expect(find.text('Lost recording.mp4'), findsNothing);
      expect(
        inMissingSection(find.bySemanticsLabel('Expand section')),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(396, 820);
      await tester.pumpAndSettle();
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
      expect(located, [missing.key]);
      await tester.tapAt(findRect.centerRight - const Offset(4, 0));
      expect(searched, [missing.key]);
      await tester.tap(removeButton);
      await tester.pump();
      expect(removed, [missing.key]);
      expect(missingTitle, findsNothing);
      expect(recording, findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('missing projects can be relinked or deleted without tags', (
    tester,
  ) async {
    CatalogClip missing(String name) {
      final path = File(name).absolute.path;
      return (
        id: null,
        path: path,
        key: clipFileKey(path, 100, DateTime(2026, 8, 1)),
        createdAtUs: null,
        rating: null,
        tags: const [],
        recycledAt: null,
      );
    }

    final first = missing('Intro.mp4');
    final second = missing('Outro.mp4');
    final missingClips = ValueNotifier([first, second]);
    final projects = ValueNotifier(<ClipFileKey, ProjectSummary>{
      for (final (index, clip) in missingClips.value.indexed)
        clip.key: (path: clip.path, updatedAtUs: 1, layerCount: index + 1),
    });
    final recordings = _StaticGalleryController()
      ..value = const GameplayRecordingScan(
        hasUnreadableFolders: false,
        folders: [],
      );
    addTearDown(recordings.dispose);
    addTearDown(missingClips.dispose);
    addTearDown(projects.dispose);
    final located = <ClipFileKey>[];
    final searched = <ClipFileKey>[];
    final removed = <ClipFileKey>[];
    Future<void> show({ClipFileKey? busy}) => tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: HighlightsGallery(
            controller: recordings,
            projects: projects,
            missingClips: missingClips,
            busyMissingClipKey: busy,
            onOpen: (_) => fail('A missing recording cannot be opened'),
            onLocateMissingClip: (clip) => located.add(clip.key),
            onSearchMissingClip: (clip) => searched.add(clip.key),
            onRemoveMissingClip: (clip) {
              removed.add(clip.key);
              missingClips.value = [
                for (final item in missingClips.value)
                  if (item.key != clip.key) item,
              ];
            },
          ),
        ),
      ),
    );

    await show();
    Finder inCard(CatalogClip clip, Finder matching) =>
        find.descendant(of: find.byKey(ValueKey(clip.key)), matching: matching);
    expect(inCard(first, find.text('1 layer')), findsOneWidget);
    expect(inCard(second, find.text('2 layers')), findsOneWidget);
    final remove = find.bySemanticsLabel('Delete saved clip data');
    for (final clip in [first, second]) {
      expect(inCard(clip, remove), findsOneWidget);
      expect(inCard(clip, findPunkGlyph(PunkGlyph.close)), findsOneWidget);
      expect(
        inCard(clip, find.byTooltip('Delete all saved data for this clip.')),
        findsOneWidget,
      );
    }
    final updating = find.byType(CircularProgressIndicator);
    expect(updating, findsNothing);
    await tester.tap(inCard(first, find.text('Locate file')));
    await tester.tap(inCard(second, find.text('Find in…')));
    expect(located, [first.key]);
    expect(searched, [second.key]);

    await show(busy: second.key);
    missingClips.value = [second, first];
    await tester.pump();
    expect(inCard(first, updating), findsNothing);
    expect(
      tester.getSemantics(inCard(second, updating)).label,
      contains('Updating catalog entry'),
    );
    await tester.tap(inCard(first, remove));
    expect(removed, isEmpty);
    await show();
    await tester.tap(inCard(first, remove));
    await tester.pump();
    expect(removed, [first.key]);
    expect(find.text('Intro.mp4'), findsNothing);
    expect(inCard(second, remove), findsOneWidget);
    await selectLibrarySection(tester, 'Projects');
    expect(find.text('Add a layer to a video to see it here.'), findsOneWidget);
  });

  testWidgets('a fresh gallery shows an existing cover for a missing clip', (
    tester,
  ) async {
    final cache = Directory.systemTemp.createTempSync('missing-clip-cover-');
    final source = File.fromUri(cache.uri.resolve('Lost%20recording.mp4'));
    final modified = DateTime.utc(2026, 8, 2);
    final createdAtUs = DateTime.utc(2026, 8, 1).microsecondsSinceEpoch;
    const size = 100;
    final id = sha256.convert(
      utf8.encode(
        jsonEncode([
          'cover-v1',
          source.absolute.uri.normalizePath().toString(),
          size,
          modified.microsecondsSinceEpoch,
          createdAtUs,
        ]),
      ),
    );
    final cover = File.fromUri(cache.uri.resolve('$id.jpg'));
    cover.writeAsBytesSync(base64Decode(_coverJpeg));
    addTearDown(() {
      cover.deleteSync();
      cache.deleteSync();
    });

    final missingClips = ValueNotifier<List<CatalogClip>>([
      (
        id: 1,
        path: source.path,
        key: clipFileKey(source.path, size, modified),
        createdAtUs: createdAtUs,
        rating: 1,
        tags: const [],
        recycledAt: null,
      ),
    ]);
    final recordings = _StaticGalleryController()
      ..value = const GameplayRecordingScan(
        hasUnreadableFolders: false,
        folders: [],
      );
    addTearDown(missingClips.dispose);
    addTearDown(recordings.dispose);

    final image = find.descendant(
      of: find.byType(MissingClipsSection),
      matching: find.byType(Image),
    );
    final decoded = find.descendant(
      of: image,
      matching: find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      ),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: HighlightsGallery(
              controller: recordings,
              missingClips: missingClips,
              missingCoverCacheDirectory: cache,
              onOpen: (_) {},
            ),
          ),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 && decoded.evaluate().isEmpty;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });

    expect(source.existsSync(), isFalse);
    expect(decoded, findsOneWidget);
    expect(
      (tester.widget<Image>(image).image as FileImage).file.path,
      cover.path,
    );
  });
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  @override
  void start() {}
}

const _coverJpeg =
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoM'
    'DAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsN'
    'FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAAR'
    'CAACAAIDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAA'
    'AgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkK'
    'FhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWG'
    'h4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl'
    '5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREA'
    'AgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYk'
    'NOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOE'
    'hYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk'
    '5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==';
