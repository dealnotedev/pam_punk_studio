import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/gallery/clip_rating_badge.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/rated_clip_sort_toggle.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

const _folder = r'D:\Recordings\OBS';

final _older = _clip('Bravo.mp4', 1);
final _newer = _clip('Alpha.mp4', 2);
final _latest = _clip('Charlie.mp4', 3);
final _folderClips = [_latest, _newer, _older];

void main() {
  testWidgets('keeps a collapsed rated section above the recording folders', (
    tester,
  ) async {
    final ratings = await _pumpGallery(tester, {
      _fileKey(_older): 9,
      clipFileKey(_latest.path, _latest.size + 1, _latest.modified): 10,
    });
    final ratedHeading = find.text('Rated clips');
    final folderHeading = find.text('OBS Studio');
    final older = find.text(_older.name);
    final newer = find.text(_newer.name);
    final unrated = find.text(_latest.name);

    expect(ratedHeading, findsOneWidget);
    expect(
      tester.getTopLeft(ratedHeading).dy,
      lessThan(tester.getTopLeft(folderHeading).dy),
    );
    expect(older, findsOneWidget);
    expect(newer, findsOneWidget);
    expect(unrated, findsOneWidget);
    expect(find.text('Rating'), findsNothing);

    await tester.tap(ratedHeading);
    await tester.pumpAndSettle();
    expect(older, findsOneWidget);
    expect(find.text('Rating'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Expand section'));
    await tester.pumpAndSettle();
    expect(older, findsNWidgets(2));
    expect(newer, findsOneWidget);
    expect(unrated, findsOneWidget);

    ratings.value = {_fileKey(_newer): 8};
    await tester.pumpAndSettle();
    expect(older, findsOneWidget);
    expect(newer, findsNWidgets(2));
    expect(unrated, findsOneWidget);

    ratings.value = {};
    await tester.pumpAndSettle();
    expect(ratedHeading, findsNothing);
    expect(newer, findsOneWidget);
    expect(find.text('Rating'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hides the rated section when the scan finds no matching clips', (
    tester,
  ) async {
    await _pumpGallery(tester, {_fileKey(_older): 9}, hasFolders: false);
    expect(find.text('Rated clips'), findsNothing);
    expect(find.text(_older.name), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'keeps rated and tagged clips from removed folders after reopening the gallery',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1500, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final root = Directory.systemTemp.createTempSync('rated-gallery-test-');
      addTearDown(() => root.deleteSync(recursive: true));
      final folder = Directory.fromUri(root.uri.resolve('recordings/'))
        ..createSync();
      final clip = File.fromUri(folder.uri.resolve('Rated recording.mp4'))
        ..writeAsBytesSync([1, 2, 3])
        ..setLastModifiedSync(DateTime(2025));
      final tagged = File.fromUri(folder.uri.resolve('Unrated recording.mp4'))
        ..writeAsBytesSync([4, 5, 6])
        ..setLastModifiedSync(DateTime(2025));
      final settings = AppSettings.inMemory();
      final databasePath = File.fromUri(root.uri.resolve('catalog.sqlite'))
          .path;
      final opened = <String>[];

      HighlightsGalleryController createController() {
        final controller = HighlightsGalleryController(
          library: RecordingLibrary(
            settings: settings,
            discoverSources: () async => [
              GameplayRecordingSource(
                path: folder.path,
                kind: GameplayRecordingSourceKind.obs,
              ),
            ],
          ),
        );
        addTearDown(controller.dispose);
        return controller;
      }

      ClipRatingStore openStore() {
        final store = ClipRatingStore(databasePath: databasePath);
        addTearDown(store.close);
        return store;
      }

      Future<void> mount(
        HighlightsGalleryController controller,
        ClipRatingStore store,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: HighlightsGallery(
                controller: controller,
                onOpen: opened.add,
                ratings: store.ratings,
                catalogClipPaths: store.catalogClipPaths,
                tags: store.tags,
              ),
            ),
          ),
        );
      }

      Future<void> pumpUntil(bool Function() isReady) async {
        for (var attempt = 0; attempt < 50 && !isReady(); attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      }

      late final HighlightsGalleryController controller;
      late final ClipRatingStore store;
      await tester.runAsync(() async {
        controller = createController();
        store = openStore();
        final source = await ClipRatingSource.fromVideo(
          VideoInfo(
            path: clip.path,
            duration: const Duration(seconds: 20),
            hasAudio: true,
          ),
        );
        await store.toggleRating(source, 9);
        await store.saveTags(
          await ClipRatingSource.fromVideo(
            VideoInfo(
              path: tagged.path,
              duration: const Duration(seconds: 20),
              hasAudio: true,
            ),
          ),
          ['Archive'],
        );
        await controller.refresh();
        await mount(controller, store);
      });
      await tester.pumpAndSettle();

      final rated = find.text('Rated recording.mp4');
      final ratedHeading = find.text('Rated clips');
      final unrated = find.text('Unrated recording.mp4');
      final folderHeading = find.text('OBS Studio');
      final expand = find.bySemanticsLabel('Expand section');
      final remove = find.bySemanticsLabel('Remove folder from gallery');
      final badge = find.descendant(
        of: find.byType(ClipRatingBadge),
        matching: find.text('9'),
      );
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(rated, findsNWidgets(2));
      expect(unrated, findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(remove);
        await pumpUntil(() => folderHeading.evaluate().isEmpty);
      });
      await tester.pumpAndSettle();
      expect(folderHeading, findsNothing);
      expect(unrated, findsNothing);
      expect(rated, findsOneWidget);
      expect(badge, findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      late final ClipRatingStore reopenedStore;
      await tester.runAsync(() async {
        final reopenedController = createController();
        reopenedStore = openStore();
        await store.close();
        await reopenedStore.ensureOpen();
        await reopenedController.refresh();
        await mount(reopenedController, reopenedStore);
        await pumpUntil(() => ratedHeading.evaluate().isNotEmpty);
      });
      await tester.pumpAndSettle();
      expect(ratedHeading, findsOneWidget);
      await tester.tap(expand);
      await tester.pumpAndSettle();

      expect(folderHeading, findsNothing);
      expect(unrated, findsNothing);
      expect(rated, findsOneWidget);
      expect(badge, findsOneWidget);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsOneWidget);
      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();
      expect(unrated, findsOneWidget);
      expect(rated, findsNothing);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(rated));
      expect(opened, [clip.path]);

      clip.writeAsBytesSync([5, 6, 7, 8]);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Refresh clips'));
        await pumpUntil(() => ratedHeading.evaluate().isEmpty);
      });
      expect(ratedHeading, findsNothing);
      expect(reopenedStore.ratings.value.values, [9]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('sorts rated clips independently of the recording folder', (
    tester,
  ) async {
    await _pumpGallery(tester, {
      _fileKey(_older): 9,
      _fileKey(_newer): 7,
      _fileKey(_latest): 8,
    });
    await tester.tap(find.bySemanticsLabel('Expand section'));
    await tester.pumpAndSettle();

    List<String> displayedNames({required bool ratedSection}) {
      final positions = <(String, double)>[];
      for (final clip in _folderClips) {
        final titles = find.text(clip.name);
        expect(titles, findsNWidgets(2));
        final title = ratedSection ? titles.first : titles.last;
        positions.add((clip.name, tester.getTopLeft(title).dx));
      }
      positions.sort((a, b) => a.$2.compareTo(b.$2));
      return [for (final (name, _) in positions) name];
    }

    void expectOrder(List<GameplayRecordingClip> ratedOrder) {
      expect(displayedNames(ratedSection: true), [
        for (final clip in ratedOrder) clip.name,
      ]);
      expect(displayedNames(ratedSection: false), [
        for (final clip in _folderClips) clip.name,
      ]);
    }

    Future<void> sortBy(String label) async {
      final option = find.text(label).hitTestable();
      expect(option, findsOneWidget);
      await tester.tap(option);
      await tester.pumpAndSettle();
    }

    expectOrder([_older, _latest, _newer]);
    expect(
      find.descendant(
        of: find.byType(RatedClipSortToggle),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );
    await sortBy('Newest');
    expectOrder([_latest, _newer, _older]);
    await sortBy('Oldest');
    expectOrder([_older, _newer, _latest]);
    await sortBy('A–Z');
    expectOrder([_newer, _older, _latest]);
    await sortBy('Rating');
    expectOrder([_older, _latest, _newer]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sort options stay reachable in a narrow gallery', (
    tester,
  ) async {
    var playbackShortcuts = 0;
    await _pumpGallery(
      tester,
      {_fileKey(_older): 9, _fileKey(_newer): 8},
      size: const Size(300, 1000),
      textScaler: const TextScaler.linear(1.5),
      onPlaybackShortcut: () => playbackShortcuts++,
    );

    await tester.tap(find.bySemanticsLabel('Expand section'));
    await tester.pumpAndSettle();

    for (final label in ['Rating', 'Newest', 'Oldest', 'A–Z']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Sort rated clips'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Rating')),
      isSemantics(
        label: 'Highest rated',
        isButton: true,
        isSelected: true,
        isInMutuallyExclusiveGroup: true,
      ),
    );

    Focus.of(tester.element(find.text('Newest'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(playbackShortcuts, 0);
    expect(
      tester.getSemantics(find.text('Newest')),
      isSemantics(isSelected: true, isFocused: true),
    );
    expect(
      tester.getTopLeft(find.text(_newer.name).first).dy,
      lessThan(tester.getTopLeft(find.text(_older.name).first).dy),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shows rated clips without sort controls in the editor pane', (
    tester,
  ) async {
    await _pumpGallery(
      tester,
      {_fileKey(_older): 9},
      size: const Size(300, 1000),
      showRatedSort: false,
    );

    await tester.tap(find.bySemanticsLabel('Expand section'));
    await tester.pumpAndSettle();

    expect(find.text(_older.name), findsNWidgets(2));
    expect(find.byType(RatedClipSortToggle), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

GameplayRecordingClip _clip(String name, int day) => (
  path: '$_folder\\$name',
  name: name,
  game: 'Arena',
  created: DateTime(2026, 1, day),
  modified: DateTime(2026, 1, day),
  size: 100,
);

ClipFileKey _fileKey(GameplayRecordingClip clip) =>
    clipFileKey(clip.path, clip.size, clip.modified);

Future<ValueNotifier<Map<ClipFileKey, int>>> _pumpGallery(
  WidgetTester tester,
  Map<ClipFileKey, int> initialRatings, {
  bool hasFolders = true,
  bool showRatedSort = true,
  Size size = const Size(1500, 1000),
  TextScaler textScaler = TextScaler.noScaling,
  VoidCallback? onPlaybackShortcut,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final controller = _StaticGalleryController()
    ..value = GameplayRecordingScan(
      folders: [
        if (hasFolders)
          GameplayRecordingFolder(
            path: _folder,
            kinds: const [GameplayRecordingSourceKind.obs],
            clips: _folderClips,
          ),
      ],
      hasUnreadableFolders: false,
    );
  final ratings = ValueNotifier(initialRatings);
  addTearDown(controller.dispose);
  addTearDown(ratings.dispose);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: Scaffold(
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space):
                ?onPlaybackShortcut,
          },
          child: HighlightsGallery(
            controller: controller,
            onOpen: (_) {},
            ratings: ratings,
            showRatedSort: showRatedSort,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ratings;
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  @override
  void start() {}
}
