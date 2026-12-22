import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/ripple_icon.dart';
import 'package:pam_punk_studio/src/gallery/gallery_section_header.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

import 'gallery_navigation.dart';
import 'punk_glyph_finder.dart';

void main() {
  testWidgets('formats clip times using the system clock preference', (
    tester,
  ) async {
    const folder = r'D:\Recordings\OBS';
    final controller = _StaticGalleryController()
      ..value = GameplayRecordingScan(
        folders: [
          GameplayRecordingFolder(
            path: folder,
            kinds: const [GameplayRecordingSourceKind.obs],
            clips: [
              (
                path: '$folder\\Recording.mp4',
                name: 'Recording.mp4',
                game: '',
                created: DateTime(2026, 1, 2, 17, 5),
                modified: DateTime(2026, 1, 2, 17, 5),
                size: 1,
              ),
            ],
          ),
        ],
        hasUnreadableFolders: false,
      );
    addTearDown(controller.dispose);
    for (final (use24HourFormat, expectedTime) in [
      (false, '5:05 PM'),
      (true, '17:05'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(alwaysUse24HourFormat: use24HourFormat),
            child: child!,
          ),
          home: Scaffold(
            body: HighlightsGallery(controller: controller, onOpen: (_) {}),
          ),
        ),
      );
      expect(find.textContaining(expectedTime), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final (width, countLabel) in [(696.0, '1 video'), (396.0, '1')]) {
    testWidgets('collapses each video section independently at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      const obsPath = r'D:\Recordings\OBS';
      const nvidiaPath = r'D:\Recordings\NVIDIA';
      const obsRecording = 'OBS recording.mp4';
      const nvidiaRecording = 'NVIDIA recording.mp4';
      final modified = DateTime(2026);
      final controller = _StaticGalleryController()
        ..value = GameplayRecordingScan(
          folders: [
            GameplayRecordingFolder(
              path: obsPath,
              kinds: const [GameplayRecordingSourceKind.obs],
              clips: [
                (
                  path: '$obsPath\\$obsRecording',
                  name: obsRecording,
                  game: '',
                  created: modified,
                  modified: modified,
                  size: 1,
                ),
              ],
            ),
            GameplayRecordingFolder(
              path: nvidiaPath,
              kinds: const [GameplayRecordingSourceKind.nvidiaHighlights],
              clips: [
                (
                  path: '$nvidiaPath\\$nvidiaRecording',
                  name: nvidiaRecording,
                  game: '',
                  created: modified,
                  modified: modified,
                  size: 1,
                ),
              ],
            ),
          ],
          hasUnreadableFolders: false,
        );
      addTearDown(controller.dispose);
      final showGallery = ValueNotifier(true);
      addTearDown(showGallery.dispose);
      String? openedPath;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: showGallery,
              builder: (context, show, _) => show
                  ? HighlightsGallery(
                      controller: controller,
                      openFolder: (path) async => openedPath = path,
                      onOpen: (_) {},
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      );

      await selectLibrarySection(tester, 'Sources');
      Finder sectionButton(PunkGlyph icon) => find.ancestor(
        of: findPunkGlyph(icon),
        matching: find.byType(RippleIcon),
      );

      final collapse = sectionButton(PunkGlyph.chevronDown);
      final expand = sectionButton(PunkGlyph.chevronRight);
      final obsTitle = find.text('OBS Studio');
      final obsPathText = find.text(obsPath);
      final nvidiaTitle = find.text('NVIDIA Highlights');
      final obsClip = find.text(obsRecording);
      final nvidiaClip = find.text(nvidiaRecording);
      final folderCounts = find.descendant(
        of: find.byType(GallerySectionHeader),
        matching: find.text(countLabel),
      );
      expect(collapse, findsNWidgets(2));
      expect(expand, findsNothing);
      expect(
        find.ancestor(
          of: findPunkGlyph(PunkGlyph.chevronDown),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );
      expect(obsClip, findsOneWidget);
      expect(nvidiaClip, findsOneWidget);
      expect(folderCounts, findsNWidgets(2));
      final toggleRight = tester.getRect(collapse.first).right;
      expect(toggleRight, lessThan(tester.getTopLeft(obsTitle).dx));
      expect(toggleRight, lessThan(tester.getTopLeft(obsPathText).dx));
      final expandedNvidiaTop = tester.getTopLeft(nvidiaTitle).dy;

      await tester.tap(collapse.first);
      await tester.pumpAndSettle();
      expect(expand, findsOneWidget);
      expect(
        find.ancestor(
          of: findPunkGlyph(PunkGlyph.chevronRight),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );
      expect(obsTitle, findsOneWidget);
      expect(obsPathText, findsOneWidget);
      expect(obsClip, findsNothing);
      expect(nvidiaClip, findsOneWidget);
      expect(folderCounts, findsNWidgets(2));
      expect(
        find.bySemanticsLabel(RegExp('Open in File Explorer')),
        findsNWidgets(2),
      );
      expect(tester.getTopLeft(nvidiaTitle).dy, lessThan(expandedNvidiaTop));
      await tester.tap(folderCounts.first);
      expect(openedPath, obsPath);

      showGallery.value = false;
      await tester.pump();
      showGallery.value = true;
      await tester.pumpAndSettle();
      await selectLibrarySection(tester, 'Sources');
      expect(expand, findsOneWidget);
      expect(obsClip, findsNothing);

      await tester.tap(collapse);
      await tester.pumpAndSettle();
      expect(expand, findsNWidgets(2));
      expect(nvidiaClip, findsNothing);

      await tester.tap(expand.first);
      await tester.pumpAndSettle();
      expect(obsClip, findsOneWidget);
      expect(nvidiaClip, findsNothing);

      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(nvidiaClip, findsOneWidget);
      expect(expand, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('masks the Windows profile name and omits wide folder tooltips', (
    tester,
  ) async {
    const obsPath = r'C:\Users\Example User\Videos';
    const displayPath = r'C:\Users\[User]\Videos';
    const publicPath = r'C:\Users\Public\Videos';
    const externalPath = r'D:\Recordings\Users\Videos';
    final controller = _StaticGalleryController()
      ..value = const GameplayRecordingScan(
        folders: [
          GameplayRecordingFolder(
            path: obsPath,
            kinds: [GameplayRecordingSourceKind.obs],
            clips: [],
          ),
          GameplayRecordingFolder(
            path: publicPath,
            kinds: [GameplayRecordingSourceKind.xboxGameBar],
            clips: [],
          ),
          GameplayRecordingFolder(
            path: externalPath,
            kinds: [GameplayRecordingSourceKind.nvidiaGallery],
            clips: [],
          ),
        ],
        hasUnreadableFolders: false,
      );
    addTearDown(controller.dispose);
    String? openedPath;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: HighlightsGallery(
            controller: controller,
            openFolder: (path) async => openedPath = path,
            onOpen: (_) {},
          ),
        ),
      ),
    );

    await selectLibrarySection(tester, 'Sources');
    final pathText = tester.widget<Text>(find.text(displayPath));
    final pathSpan = pathText.textSpan! as TextSpan;
    final userSpan = pathSpan.children!.whereType<TextSpan>().singleWhere(
      (span) => span.text == '[User]',
    );
    expect(userSpan.style?.backgroundColor, isNotNull);
    expect(find.textContaining('Example User'), findsNothing);
    expect(find.byTooltip(displayPath), findsNothing);
    expect(find.byTooltip(obsPath), findsNothing);
    expect(find.text(publicPath), findsOneWidget);
    expect(find.text(externalPath), findsOneWidget);

    final folderCounts = find.text('0 videos');
    expect(folderCounts, findsNWidgets(3));
    expect(
      find.bySemanticsLabel(RegExp('Open in File Explorer')),
      findsNWidgets(3),
    );
    expect(find.byTooltip('Open in File Explorer'), findsNothing);
    await tester.tap(folderCounts.first);
    expect(openedPath, obsPath);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'shows, refreshes, and undoes removing recording folders while scrolled',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(596, 1600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final root = Directory.systemTemp.createTempSync(
        'gameplay-folders-test-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final obs = Directory.fromUri(root.uri.resolve('first directory/'))
        ..createSync();
      final nvidia = Directory.fromUri(root.uri.resolve('second directory/'))
        ..createSync();
      final empty = Directory.fromUri(root.uri.resolve('empty/'))..createSync();
      final exports = Directory.fromUri(obs.uri.resolve('Exports/'));
      final nestedExports = Directory.fromUri(exports.uri.resolve('Review/'))
        ..createSync(recursive: true);
      final otherRecordings = Directory.fromUri(obs.uri.resolve('Exports old/'))
        ..createSync();
      final baseTime = DateTime.now().subtract(const Duration(minutes: 10));
      void writeClip(Directory folder, String name, int minutesAfterBase) {
        File.fromUri(folder.uri.resolve(name))
          ..writeAsBytesSync([1])
          ..setLastModifiedSync(
            baseTime.add(Duration(minutes: minutesAfterBase)),
          );
      }

      writeClip(otherRecordings, 'OBS recording.mp4', 1);
      writeClip(nvidia, 'First highlight.mp4', 0);
      writeClip(nvidia, 'Latest highlight.mp4', 2);
      writeClip(exports, 'Studio export.mp4', 7);
      writeClip(nestedExports, 'Nested studio export.mp4', 8);
      final sources = [
        GameplayRecordingSource(
          path: obs.path,
          kind: GameplayRecordingSourceKind.obs,
        ),
        GameplayRecordingSource(
          path: nvidia.path,
          kind: GameplayRecordingSourceKind.nvidiaHighlights,
        ),
        GameplayRecordingSource(
          path: nvidia.path,
          kind: GameplayRecordingSourceKind.nvidiaGallery,
        ),
        GameplayRecordingSource(
          path: empty.path,
          kind: GameplayRecordingSourceKind.amdReLive,
        ),
      ];

      final loading = find.byType(CircularProgressIndicator);
      final obsTitle = find.text('OBS Studio');
      final nvidiaTitle = find.textContaining('NVIDIA Highlights');
      final obsClip = find.text('OBS recording.mp4');
      final oldHighlight = find.text('First highlight.mp4');
      final newHighlight = find.text('Latest highlight.mp4');
      final singleVideo = find.text('1 video');
      final twoVideos = find.text('2 videos');
      final openedFolders = <String>[];
      late Completer<List<GameplayRecordingSource>> refresh;
      late HighlightsGalleryController controller;
      var discoveryCount = 0;

      await tester.runAsync(() async {
        final discovery = Completer<List<GameplayRecordingSource>>();
        refresh = Completer<List<GameplayRecordingSource>>();
        controller = HighlightsGalleryController(
          library: RecordingLibrary(
            exportDirectory: exports,
            discoverSources: () =>
                discoveryCount++ == 0 ? discovery.future : refresh.future,
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: HighlightsGallery(
                controller: controller,
                openFolder: (path) async => openedFolders.add(path),
                onOpen: (_) {},
              ),
            ),
          ),
        );
        expect(loading, findsOneWidget);
        expect(nvidiaTitle, findsNothing);
        expect(obsTitle, findsNothing);
        expect(newHighlight, findsNothing);
        expect(obsClip, findsNothing);
        expect(singleVideo, findsNothing);
        expect(twoVideos, findsNothing);

        discovery.complete(sources);
        for (
          var attempt = 0;
          attempt < 100 && loading.evaluate().isNotEmpty;
          attempt++
        ) {
          expect(nvidiaTitle, findsNothing);
          expect(obsTitle, findsNothing);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });

      expect(loading, findsNothing);
      await selectLibrarySection(tester, 'Sources');
      expect(nvidiaTitle, findsOneWidget);
      expect(find.textContaining('NVIDIA Gallery'), findsOneWidget);
      expect(obsTitle, findsOneWidget);
      expect(find.textContaining('second directory'), findsOneWidget);
      expect(find.textContaining('first directory'), findsOneWidget);
      expect(newHighlight, findsOneWidget);
      expect(oldHighlight, findsOneWidget);
      expect(obsClip, findsOneWidget);
      expect(find.text('Studio export.mp4'), findsNothing);
      expect(find.text('Nested studio export.mp4'), findsNothing);
      expect(find.text('AMD Radeon ReLive'), findsNothing);
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      expect(top(nvidiaTitle), lessThan(top(newHighlight)));
      expect(top(newHighlight), lessThan(top(oldHighlight)));
      expect(top(oldHighlight), lessThan(top(obsTitle)));
      expect(top(obsTitle), lessThan(top(obsClip)));

      expect(singleVideo, findsOneWidget);
      expect(twoVideos, findsOneWidget);
      await tester.tap(twoVideos);
      await tester.tap(singleVideo);
      expect(openedFolders, [nvidia.path, obs.path]);

      final updatedObsClip = find.text('New OBS recording.mp4');
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Refresh clips'));
        await tester.pump();
        expect(discoveryCount, 2);
        expect(top(nvidiaTitle), lessThan(top(obsTitle)));
        expect(updatedObsClip, findsNothing);

        writeClip(obs, 'New OBS recording.mp4', 3);
        refresh.complete([
          ...sources,
          GameplayRecordingSource(
            path: exports.path,
            kind: GameplayRecordingSourceKind.xboxGameBar,
          ),
          GameplayRecordingSource(
            path: nestedExports.path,
            kind: GameplayRecordingSourceKind.outplayed,
          ),
        ]);
        for (
          var attempt = 0;
          attempt < 100 && updatedObsClip.evaluate().isEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      expect(updatedObsClip, findsOneWidget);
      expect(top(obsTitle), lessThan(top(updatedObsClip)));
      expect(top(updatedObsClip), lessThan(top(obsClip)));
      expect(top(obsClip), lessThan(top(nvidiaTitle)));
      expect(find.text('Xbox Game Bar'), findsNothing);
      expect(find.text('Outplayed'), findsNothing);
      expect(singleVideo, findsNothing);
      expect(twoVideos, findsNWidgets(2));

      tester.view.physicalSize = const Size(596, 650);
      await tester.pump();
      final scrollable = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(350);
      await tester.pumpAndSettle();
      final offset = position.pixels;
      final visibleClipTop = top(obsClip);
      expect(offset, greaterThan(0));

      final newestHighlight = find.text('Newest highlight.mp4');
      writeClip(nvidia, 'Newest highlight.mp4', 4);
      await tester.runAsync(() => controller.refresh());
      await tester.pump();
      expect(controller.value!.folders.first.path, nvidia.path);
      expect(position.pixels, offset);
      expect(top(obsClip), visibleClipTop);
      expect(newestHighlight, findsNothing);

      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(newestHighlight, findsOneWidget);
      expect(find.text('3 videos'), findsOneWidget);
      expect(top(nvidiaTitle), lessThan(top(newestHighlight)));

      final obsSection = find.byKey(ValueKey(obs.path), skipOffstage: false);
      final removeObs = find.descendant(
        of: obsSection,
        matching: find.bySemanticsLabel(
          'Remove folder from gallery',
          skipOffstage: false,
        ),
        skipOffstage: false,
      );
      await tester.scrollUntilVisible(
        removeObs.hitTestable(),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(removeObs.hitTestable(), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(removeObs);
        for (
          var attempt = 0;
          attempt < 50 && obsSection.evaluate().isNotEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      expect(obsSection, findsNothing);
      expect(
        find.byKey(ValueKey(nvidia.path), skipOffstage: false),
        findsOneWidget,
      );
      expect(position.pixels, greaterThan(0));
      expect(
        File.fromUri(obs.uri.resolve('New OBS recording.mp4')).existsSync(),
        isTrue,
      );

      await tester.pumpAndSettle();
      expect(find.text('Folder removed from gallery.'), findsOneWidget);
      final undo = find.widgetWithText(SnackBarAction, 'Undo');
      expect(undo, findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(undo);
        for (
          var attempt = 0;
          attempt < 100 && obsSection.evaluate().isEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      expect(obsSection, findsOneWidget);
      expect(
        controller.value!.folders
            .singleWhere((folder) => folder.path == obs.path)
            .kinds,
        [GameplayRecordingSourceKind.obs],
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  @override
  void start() {}
}
