import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

void main() {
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

    expect(find.byTooltip('Open in File Explorer'), findsNothing);
    await tester.tap(find.text('Open in File Explorer').first);
    expect(openedPath, obsPath);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'shows recording folders together and refreshes without jumping',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 1600);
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
      final explorer = find.text('Open in File Explorer');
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
                showGrid: true,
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
        expect(explorer, findsNothing);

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

      expect(explorer, findsNWidgets(2));
      await tester.tap(explorer.first);
      await tester.tap(explorer.last);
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
      expect(explorer, findsNWidgets(2));

      tester.view.physicalSize = const Size(500, 650);
      await tester.pump();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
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
      expect(top(nvidiaTitle), lessThan(top(newestHighlight)));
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
