import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/preview_volume_control.dart';
import 'package:pam_punk_studio/src/app/ui/video_recycle_drag.dart';
import 'package:pam_punk_studio/src/app/ui/workspace_toolbar.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_workspace.dart';
import 'package:pam_punk_studio/src/gallery/clip_cover_badge.dart';
import 'package:pam_punk_studio/src/gallery/clip_rating_badge.dart';
import 'package:pam_punk_studio/src/gallery/gallery_hover_playback.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

import 'gallery_navigation.dart';
import 'punk_glyph_finder.dart';

void main() {
  final binding = _GallerySemanticsBinding();

  for (final width in [1200.0, 1000.0]) {
    testWidgets('editor sidebar hover previews another clip at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final date = DateTime(2026, 1, 2);
      GameplayRecordingClip clip(String name) => (
        path: 'Videos/$name.mp4',
        name: '$name.mp4',
        game: '',
        created: date,
        modified: date,
        size: 10,
      );
      final first = clip('First');
      final second = clip('Second');
      final scan = _StaticGalleryController()
        ..value = GameplayRecordingScan(
          folders: [
            GameplayRecordingFolder(
              path: 'Videos',
              kinds: const [GameplayRecordingSourceKind.obs],
              clips: [first, second],
            ),
          ],
          hasUnreadableFolders: false,
        );
      final selection = ValueNotifier<String?>(first.path);
      final edited = <GameplayRecordingClip>[];
      addTearDown(scan.dispose);
      addTearDown(selection.dispose);
      final preview = _FakeGalleryHoverPlayback();
      const player = ValueKey('editor-player');
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ClipWorkspace(
              editorBuilder: (_) => const SizedBox.expand(key: player),
              gallery: HighlightsGallery(
                controller: scan,
                selectedPath: selection.value,
                onEditClipTags: edited.add,
                onOpen: (path) => selection.value = path,
                createHoverPlayback: () => preview,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey(second.path));
      final frame = find.byKey(_FakeGalleryHoverPlayback.frameKey);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byKey(player)));
      await mouse.moveTo(tester.getCenter(card));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(preview.visiblePath.value, second.path);
      expect(find.descendant(of: card, matching: frame), findsOneWidget);
      final initialFrame = find.byKey(
        ValueKey(preview.progress.value.position),
      );
      expect(initialFrame, findsOneWidget);
      const next = Duration(seconds: 3);
      preview.progress.value = (
        position: next,
        duration: preview.progress.value.duration,
      );
      await tester.pump();
      expect(initialFrame, findsNothing);
      expect(find.byKey(const ValueKey(next)), findsOneWidget);
      expect(find.byType(PreviewVolumeControl), findsOneWidget);
      expect(_findPreviewSeek(), findsOneWidget);
      expect(selection.value, first.path);
      if (width == 1000) {
        tester.view.physicalSize = const Size(999, 720);
      } else {
        await mouse.moveTo(tester.getCenter(find.byKey(player)));
      }
      await tester.pumpAndSettle();
      expect(preview.visiblePath.value, isNull);
      expect(frame, findsNothing);
      expect(find.byType(PreviewVolumeControl), findsNothing);
      expect(_findPreviewSeek(), findsNothing);
      expect(selection.value, first.path);
      if (width == 1200) {
        await tester.tap(
          card,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit tags…'));
        await tester.pumpAndSettle();
        expect(edited, [second]);
        expect(selection.value, first.path);
      }
      expect(tester.takeException(), isNull);
      await mouse.removePointer();
    });
  }

  testWidgets('hover preview updates keep controls in the semantics tree', (
    tester,
  ) async {
    final tree = <int, List<int>>{};
    final unreachable = <int>{};
    binding.observeUpdate = (update) {
      // The Windows bridge retains unchanged nodes and follows traversal order.
      tree.addAll(update);
      final reachable = <int>{};
      void visit(int id) {
        if (!reachable.add(id)) return;
        tree[id]?.forEach(visit);
      }

      visit(0);
      unreachable.addAll(update.keys.where((id) => !reachable.contains(id)));
      tree.removeWhere((id, _) => !reachable.contains(id));
    };
    addTearDown(() => binding.observeUpdate = null);

    final folder = Directory.systemTemp.createTempSync('pam-punk-preview-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final clip = File.fromUri(folder.uri.resolve('Clip.mp4'))
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 1)),
      );
    final card = find.byKey(ValueKey(clip.path));
    final controller = _folderController(folder);
    await tester.runAsync(() async {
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
              onOpen: (_) {},
              loadCover: (_, {required includeMetadata}) async => null,
              createHoverPlayback: _FakeGalleryHoverPlayback.new,
            ),
          ),
        ),
      );
      for (var i = 0; i < 100 && card.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });

    expect(tree, contains(0));
    expect(unreachable, isEmpty, reason: 'Before hovering the clip');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(card));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byType(PreviewVolumeControl), findsOneWidget);
    expect(_findPreviewSeek(), findsOneWidget);
    expect(unreachable, isEmpty, reason: 'While the hover controls appear');

    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(unreachable, isEmpty, reason: 'After the hover controls disappear');
  });

  testWidgets('empty home gallery keeps a single scroll surface', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 260);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final folder = Directory.systemTemp.createTempSync('pam-punk-empty-home-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final empty = find.text('No clips yet');
    final controller = HighlightsGalleryController(
      library: RecordingLibrary(
        discoverSources: () async => [
          GameplayRecordingSource(
            path: folder.path,
            kind: GameplayRecordingSourceKind.obs,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: HighlightsGallery(
              controller: controller,
              onOpen: (_) {},
              onPickVideo: () {},
            ),
          ),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 && empty.evaluate().isEmpty;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });

    expect(_galleryScroll, findsOneWidget);
    expect(find.text('All recordings'), findsOneWidget);
    expect(empty, findsOneWidget);
    expect(find.text(folder.path), findsNothing);
    expect(find.text('0 videos'), findsNothing);
    expect(find.byTooltip('Open in File Explorer'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'home gallery restores its scroll position after opening a clip',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 420);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final folder = Directory.systemTemp.createTempSync(
        'pam-punk-scroll-home-',
      );
      addTearDown(() => folder.deleteSync(recursive: true));
      final modified = DateTime.now().subtract(const Duration(minutes: 1));
      // Create the oldest first. Names keep the same order on timestamp ties.
      for (var index = 11; index >= 0; index--) {
        final number = index.toString().padLeft(2, '0');
        File.fromUri(folder.uri.resolve('Clip $number.mp4'))
          ..writeAsBytesSync([1])
          ..setLastModifiedSync(modified);
      }

      final grid = find.byType(SliverGrid);
      Future<void> waitForGrid() async {
        await tester.runAsync(() async {
          for (
            var attempt = 0;
            attempt < 100 && grid.evaluate().isEmpty;
            attempt++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        expect(grid, findsOneWidget);
      }

      final controller = _folderController(folder);
      var editing = false;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => editing
                  ? Center(
                      child: TextButton(
                        onPressed: () => setState(() => editing = false),
                        child: const Text('Back to gallery'),
                      ),
                    )
                  : HighlightsGallery(
                      controller: controller,
                      onOpen: (_) => setState(() => editing = true),
                    ),
            ),
          ),
        ),
      );
      await waitForGrid();

      final scrollable = _galleryScroll;
      ScrollPosition position() =>
          tester.state<ScrollableState>(scrollable).position;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(scrollable),
          scrollDelta: const Offset(0, 860),
        ),
      );
      await tester.pumpAndSettle();
      final offset = position().pixels;
      expect(offset, greaterThan(0));
      final clip = find.text('Clip 06.mp4');
      final clipTop = tester.getTopLeft(clip).dy;
      final card = find.byKey(
        ValueKey(File.fromUri(folder.uri.resolve('Clip 06.mp4')).path),
      );
      await tester.tap(
        find.descendant(of: card, matching: find.byType(InkWell)),
      );
      await tester.pumpAndSettle();
      expect(grid, findsNothing);

      await tester.tap(find.text('Back to gallery'));
      await tester.pump();
      await waitForGrid();

      expect(position().pixels, closeTo(offset, 0.01));
      expect(tester.getTopLeft(clip).dy, closeTo(clipTop, 0.01));
    },
  );

  testWidgets('hover video hides badges but keeps tag filters clickable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 620);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final root = Directory.systemTemp.createTempSync('pam-punk-hunt-stickers-');
    addTearDown(() => root.deleteSync(recursive: true));
    final folder = Directory.fromUri(root.uri.resolve('Hunt Showdown/'))
      ..createSync();
    final modified = DateTime.now().subtract(const Duration(minutes: 1));
    File clip(String timestamp, String event) =>
        File.fromUri(
            folder.uri.resolve(
              'Hunt  Showdown 2026.12.04 - $timestamp.$event.DVR.mp4',
            ),
          )
          ..writeAsBytesSync([1])
          ..setLastModifiedSync(modified);

    final hunter = clip('16.41.11.01', 'противник убит');
    final player = clip('16.41.22.02', 'Player downed');
    final unknown = clip('16.41.33.03', 'Unknown event');
    ClipFileKey keyFor(File source) {
      final stat = source.statSync();
      return clipFileKey(source.path, stat.size, stat.modified);
    }

    const hunterTag = 'Clean shot';
    const playerTag = 'Final round';
    final ratings = ValueNotifier({keyFor(hunter): 7, keyFor(player): 10});
    final tags = ValueNotifier({
      keyFor(hunter): [hunterTag],
      keyFor(player): [playerTag],
    });
    addTearDown(ratings.dispose);
    addTearDown(tags.dispose);
    Finder card(File source) => find.byKey(ValueKey(source.path));
    Finder sticker(File source) => find.descendant(
      of: card(source),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text && (widget.data == 'KILL' || widget.data == 'DEATH'),
      ),
    );
    Finder rating(File source) => find.descendant(
      of: card(source),
      matching: find.byType(ClipRatingBadge),
    );
    Finder badgeFor(Finder child) =>
        find.ancestor(of: child, matching: find.byType(ClipCoverBadge));
    final controller = _folderController(root);
    final preview = _FakeGalleryHoverPlayback(showOnEnter: false);
    String? openedPath;
    await tester.runAsync(() async {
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
              onOpen: (path) => openedPath = path,
              ratings: ratings,
              tags: tags,
              createHoverPlayback: () => preview,
            ),
          ),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 && card(unknown).evaluate().isEmpty;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });

    expect(find.text('KILL'), findsOneWidget);
    expect(find.text('DEATH'), findsOneWidget);
    expect(
      find.descendant(of: card(hunter), matching: find.text('KILL')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card(player), matching: find.text('DEATH')),
      findsOneWidget,
    );
    expect(card(unknown), findsOneWidget);
    expect(sticker(unknown), findsNothing);

    final event = sticker(hunter);
    final eventBounds = tester.getRect(badgeFor(event));
    final ratingBounds = tester.getRect(rating(hunter));
    expect(eventBounds.height, ClipCoverBadge.iconSize + 6);
    expect(eventBounds.height, ratingBounds.height);
    expect(ratingBounds.width, lessThan(eventBounds.width));
    expect(eventBounds.top, ratingBounds.top);
    expect(eventBounds.right, lessThan(ratingBounds.left));
    expect(ratingBounds.top, lessThan(tester.getCenter(card(hunter)).dy));
    expect(ratingBounds.left, greaterThan(tester.getCenter(card(hunter)).dx));
    final deathSize = tester.getSize(badgeFor(sticker(player)));
    final playerRatingSize = tester.getSize(rating(player));
    expect(deathSize.height, playerRatingSize.height);
    expect(playerRatingSize.width, lessThan(deathSize.width));
    expect(find.text(hunterTag), findsOneWidget);
    expect(find.text(playerTag), findsOneWidget);

    await tester.ensureVisible(card(hunter));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(event));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final frame = find.descendant(
      of: card(hunter),
      matching: find.byKey(_FakeGalleryHoverPlayback.frameKey),
    );
    expect(frame, findsNothing);
    expect(event, findsOneWidget);
    expect(rating(hunter), findsOneWidget);
    expect(find.text(hunterTag), findsOneWidget);

    final clickPosition = tester.getCenter(event);
    preview.visiblePath.value = hunter.path;
    await tester.pump();

    expect(frame, findsOneWidget);
    expect(event, findsNothing);
    expect(rating(hunter), findsNothing);
    expect(find.text(hunterTag), findsOneWidget);
    expect(sticker(player), findsOneWidget);
    expect(rating(player), findsOneWidget);
    expect(find.text(playerTag), findsOneWidget);
    final volume = find.descendant(
      of: card(hunter),
      matching: find.byType(PreviewVolumeControl),
    );
    expect(volume, findsOneWidget);

    await mouse.moveTo(clickPosition);
    await mouse.down(clickPosition);
    await mouse.up();
    await tester.pump();
    expect(openedPath, hunter.path);
    expect(frame, findsNothing);
    expect(event, findsOneWidget);
    expect(rating(hunter), findsOneWidget);
    expect(find.text(hunterTag), findsOneWidget);
    openedPath = null;
    await mouse.moveTo(tester.getCenter(find.text(hunterTag)));
    preview.visiblePath.value = hunter.path;
    await tester.pump();
    expect(frame, findsOneWidget);
    await mouse.down(tester.getCenter(find.text(hunterTag)));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(openedPath, isNull);
    expect(find.text('1 clip'), findsOneWidget);
    expect(card(hunter), findsOneWidget);
    expect(card(player), findsNothing);
    expect(card(unknown), findsNothing);
    await mouse.removePointer();
  });

  Future<void> moveClip(
    WidgetTester tester, {
    required bool undo,
    bool menu = false,
  }) async {
    final home = Directory('Recordings').absolute;
    final archive = Directory('Archive').absolute;
    final date = DateTime(2026, 1, 2);
    final controller = _StaticGalleryController();
    addTearDown(controller.dispose);
    final preview = _FakeGalleryHoverPlayback();
    final calls = <(String, String)>[];
    GameplayRecordingClip publish(Directory folder) {
      final clip = (
        path: File.fromUri(folder.uri.resolve('Clip.mp4')).path,
        name: 'Clip.mp4',
        game: '',
        created: date,
        modified: date.add(Duration(seconds: calls.length)),
        size: 10,
      );
      controller.value = GameplayRecordingScan(
        folders: [
          for (final source in [home, archive])
            GameplayRecordingFolder(
              path: source.path,
              kinds: const [GameplayRecordingSourceKind.custom],
              clips: [if (source.path == folder.path) clip],
            ),
        ],
        hasUnreadableFolders: false,
      );
      return clip;
    }

    var current = publish(home);
    final original = current.path;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: VideoRecycleArea(
          binLabel: 'Recycle Bin',
          releaseLabel: 'Release to recycle',
          child: Scaffold(
            body: HighlightsGallery(
              controller: controller,
              onOpen: (_) => fail('Moving must not open the video'),
              loadCover: (_, {required includeMetadata}) async => null,
              onRecycleClip: (_, _, {replacementPath}) async =>
                  fail('Unexpected recycle'),
              onMoveClip: (source, folder, release) async {
                expect(source, (path: current.path, key: current.fileKey));
                await release();
                calls.add((source.path, folder));
                current = publish(Directory(folder));
                return (path: current.path, key: current.fileKey);
              },
              createHoverPlayback: () => preview,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byWidgetPredicate(
      (widget) =>
          widget is VideoRecycleSource && widget.key == ValueKey(original),
    );
    final center = tester.getCenter(card);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: center);
    await tester.pump();
    if (menu) {
      expect(preview.visiblePath.value, original);
      await tester.tapAt(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(preview.held, original);
      expect(find.text('NEW'), findsOneWidget);
      expect(find.text('Move to…'), findsNothing);
      await mouse.moveTo(tester.getCenter(find.text('Copy path')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(preview.visiblePath.value, original);
      expect(find.text('Archive'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(preview.held, isNull);
      expect(find.text('Copy path'), findsNothing);
      expect(calls, isEmpty);
      expect(preview.recycleReleases, 0);
      await mouse.removePointer();
      return;
    } else {
      await mouse.down(center);
      await mouse.moveBy(const Offset(42, 10));
      await tester.pump();
      expect(find.text('Recycle Bin'), findsOneWidget);
      expect(find.text('Recordings'), findsNothing);
      await mouse.moveTo(tester.getCenter(find.text('Archive')));
      await tester.pump();
      await mouse.up();
    }
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(calls, [(original, archive.path)]);
    expect(preview.recycleReleases, 1);
    expect(card, findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Undo'), findsOneWidget);
    if (!undo) {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(calls, [(original, archive.path)]);
      return;
    }
    final moved = current.path;
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(calls, [(original, archive.path), (moved, home.path)]);
    expect(card, findsOneWidget);
    expect(find.text('Undo'), findsNothing);
  }

  testWidgets(
    'drag to an empty source and undo use the current file version',
    (tester) => moveClip(tester, undo: true),
  );
  testWidgets(
    'the card menu holds hover playback and leaves moving to drag and drop',
    (tester) => moveClip(tester, undo: true, menu: true),
  );
  testWidgets(
    'the move snackbar disappears without pressing Undo',
    (tester) => moveClip(tester, undo: false),
  );

  for (final (width, hasNextClip) in [(800.0, true), (300.0, false)]) {
    final neighbor = hasNextClip ? 'next' : 'previous';
    testWidgets(
      'recycling after cover release passes the $neighbor clip at width $width',
      (tester) =>
          _testGalleryRecycle(tester, width: width, hasNextClip: hasNextClip),
    );
  }
  testWidgets(
    'resizing the gallery keeps the decoded highlight cover on screen',
    _testGalleryResize,
  );
}

Future<void> _testGalleryRecycle(
  WidgetTester tester, {
  required double width,
  required bool hasNextClip,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 850);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final folder = Directory.systemTemp.createTempSync('pam-punk-recycle-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final now = DateTime.now();
  File addClip(String name, int ageInMinutes) =>
      File.fromUri(folder.uri.resolve(name))
        ..writeAsBytesSync([1])
        ..setLastModifiedSync(now.subtract(Duration(minutes: ageInMinutes)));

  // Creation order and the path tiebreaker agree, even on a coarse clock.
  // Write times run the other way to check the gallery's replacement order.
  final nextClip = hasNextClip ? addClip('3 Next clip.mp4', 1) : null;
  final clip = addClip('2 Clip.mp4', 2);
  final previousClip = addClip('1 Previous clip.mp4', 3);
  final replacement = nextClip ?? previousClip;
  final preview = _FakeGalleryHoverPlayback();
  final cover = Completer<File?>();
  final controller = HighlightsGalleryController(
    library: RecordingLibrary(initialFolder: folder.path),
  );
  addTearDown(controller.dispose);
  final opened = <String>[];
  final recycled = <({String path, String? replacementPath})>[];
  final source = find.byWidgetPredicate(
    (widget) =>
        widget is VideoRecycleSource && widget.key == ValueKey(clip.path),
  );
  final bin = find.text('Recycle Bin');
  var coverStarted = false;

  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: VideoRecycleArea(
          binLabel: 'Recycle Bin',
          releaseLabel: 'Release to recycle',
          child: Scaffold(
            body: HighlightsGallery(
              controller: controller,
              onOpen: opened.add,
              loadCover: (path, {required includeMetadata}) async {
                if (path != clip.path) return null;
                coverStarted = true;
                return (image: await cover.future, video: null);
              },
              onRecycleClip: (path, releasePreview, {replacementPath}) async {
                await releasePreview();
                recycled.add((path: path, replacementPath: replacementPath));
                clip.renameSync('${clip.path}.recycled');
                controller.removeRecycledClip(path);
              },
              createHoverPlayback: () => preview,
            ),
          ),
        ),
      ),
    );
    for (var attempt = 0; attempt < 100 && !coverStarted; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });

  expect(coverStarted, isTrue);
  final center = tester.getCenter(source);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: center);
  await tester.pump();
  final volumeControl = find.byType(PreviewVolumeControl);
  expect(volumeControl, findsOneWidget);
  final seek = tester.getCenter(_findPreviewSeek());
  await mouse.moveTo(seek);
  await mouse.down(seek);
  await mouse.moveBy(const Offset(40, 0));
  await mouse.up();
  await tester.pump();
  expect(preview.seeks, isNotEmpty);
  expect(bin, findsNothing);

  await mouse.moveTo(center);
  await mouse.down(center);
  await mouse.moveBy(const Offset(42, 10));
  await tester.pump();
  expect(bin, findsOneWidget);
  expect(volumeControl, findsNothing);
  await mouse.moveTo(tester.getCenter(bin));
  await mouse.up();
  await tester.pump();
  expect(recycled, isEmpty);

  await tester.runAsync(() async {
    cover.complete(null);
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pump();
  expect(recycled, [(path: clip.path, replacementPath: replacement.path)]);
  expect(source, findsNothing);
  expect(opened, isEmpty);
  expect(preview.recycleReleases, 1);
  await mouse.removePointer();
}

Future<void> _testGalleryResize(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 600);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final folder = Directory.systemTemp.createTempSync(
    'pam-punk-studio-gallery-',
  );
  addTearDown(() => folder.deleteSync(recursive: true));
  final video = File.fromUri(folder.uri.resolve('Clíp.mp4'));
  video.writeAsBytesSync([1]);
  video.setLastModifiedSync(
    DateTime.now().subtract(const Duration(minutes: 1)),
  );
  final cover = File.fromUri(folder.uri.resolve('cover.png'));
  cover.writeAsBytesSync(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAAXNSR0IArs4c6QAAAARnQU1BAACx'
      'jwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAUSURBVBhXY2hgaPjPAAP/lzL8BwAk7gSjjjGe'
      'ywAAAABJRU5ErkJggg==',
    ),
  );
  var coverRequests = 0;
  var videoPickerRequests = 0;
  String? openedPath;
  final controller = _folderController(folder);
  final preview = _FakeGalleryHoverPlayback();

  final image = find.byType(Image);
  final rawImage = find.descendant(of: image, matching: find.byType(RawImage));
  await tester.runAsync(() async {
    await controller.refresh();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => VideoRecycleArea(
          binLabel: 'Recycle Bin',
          releaseLabel: 'Release to recycle',
          child: child!,
        ),
        home: Scaffold(
          body: HighlightsGallery(
            controller: controller,
            loadCover: (_, {required includeMetadata}) async {
              coverRequests++;
              expect(includeMetadata, isFalse);
              return (image: cover, video: null);
            },
            onOpen: (path) => openedPath = path,
            onRecycleClip: (_, _, {replacementPath}) async {},
            openFolder: (_) async {},
            onPickVideo: () => videoPickerRequests++,
            createHoverPlayback: () => preview,
          ),
        ),
      ),
    );
    await selectLibrarySection(tester, 'Sources');
    for (var attempt = 0; attempt < 100; attempt++) {
      if (rawImage.evaluate().isNotEmpty &&
          tester.widget<RawImage>(rawImage).image != null) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });

  final provider = tester.widget<Image>(image).image;
  final decoded = tester.widget<RawImage>(rawImage).image;
  expect(decoded, isNotNull);
  expect(coverRequests, 1);
  final openVideo = find.byTooltip('Open video (Ctrl+O)');
  final explorerButton = find.text('1 video');
  final compactExplorerButton = find.descendant(
    of: find.byType(CustomButton),
    matching: find.text('1'),
  );
  final removeFolderButton = find.bySemanticsLabel(
    'Remove folder from gallery',
  );
  final removeFolderIcon = find.descendant(
    of: removeFolderButton,
    matching: findPunkGlyph(PunkGlyph.close),
  );
  expect(openVideo, findsOneWidget);
  final card = find.byKey(ValueKey(video.path));
  final cardShell = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (widget) => widget is Material && widget.shape is RoundedRectangleBorder,
    ),
  );
  for (final width in [
    801.0,
    802.0,
    855.0,
    576.0,
    396.0,
    1280.0,
    1920.0,
    800.0,
  ]) {
    tester.view.physicalSize = Size(width, 600);
    await tester.pump();
    expect(
      rawImage,
      findsOneWidget,
      reason: 'the cover disappeared during resize to width $width',
    );
    expect(
      tester.widget<RawImage>(rawImage).image,
      decoded,
      reason: 'the visible cover changed during resize to width $width',
    );
    final thumbnail = tester.widget<Image>(image);
    expect(thumbnail.image, provider);
    expect(thumbnail.fit, BoxFit.cover);
    final imageBounds = tester.getRect(image);
    final cardBounds = tester.getRect(cardShell);
    if (width == 1280) {
      expect(cardBounds.width, closeTo((972 - 2 * 28) / 3, 0.01));
    }
    if (width == 1920) {
      expect(cardBounds.width, closeTo((1612 - 3 * 28) / 4, 0.01));
    }
    expect(imageBounds.size.aspectRatio, closeTo(16 / 9, 0.001));
    final coverInset = cardBounds.width < 280 ? 9.0 : 13.0;
    expect(
      imageBounds.topLeft,
      cardBounds.topLeft + Offset(coverInset, coverInset),
    );
    expect(imageBounds.right, closeTo(cardBounds.right - coverInset, .01));
    expect(coverRequests, 1);
    expect(openVideo, findsOneWidget);
    final compact = width == 396;
    expect(explorerButton, compact ? findsNothing : findsOneWidget);
    expect(compactExplorerButton, compact ? findsOneWidget : findsNothing);
    expect(find.byTooltip('Remove folder from gallery'), findsNothing);
    expect(removeFolderButton, findsOneWidget);
    expect(removeFolderIcon, findsOneWidget);
    final folderButton = find.ancestor(
      of: compact ? compactExplorerButton : explorerButton,
      matching: find.byType(CustomButton),
    );
    final folderIcon = find.descendant(
      of: folderButton,
      matching: findPunkGlyph(PunkGlyph.folderOpen),
    );
    expect(folderIcon, compact ? findsNothing : findsOneWidget);
    if (!compact) {
      expect(
        tester.getRect(removeFolderButton).left,
        greaterThan(tester.getRect(folderButton).right),
      );
    }
  }

  final sectionArrow = findPunkGlyph(PunkGlyph.chevronDown);
  final toggle = Focus.of(tester.element(sectionArrow));
  for (var step = 0; step < 12 && !toggle.hasPrimaryFocus; step++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(toggle.hasPrimaryFocus, isTrue);

  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  expect(Focus.of(tester.element(explorerButton)).hasPrimaryFocus, isTrue);

  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  expect(Focus.of(tester.element(removeFolderIcon)).hasPrimaryFocus, isTrue);

  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  expect(openedPath, video.path);
  final testPlayback = preview;
  await tester.tap(openVideo);
  expect(videoPickerRequests, 1);

  openedPath = null;
  final cardSize = tester.getSize(cardShell);
  final idleTrack = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is SizedBox &&
          widget.height == 2 &&
          widget.child is ColoredBox,
    ),
  );
  final seekSlider = _findPreviewSeek();
  final volumeControl = find.byType(PreviewVolumeControl);
  final volumeSlider = find.descendant(
    of: volumeControl,
    matching: find.byType(Slider),
  );
  final volumeTooltips = find.descendant(
    of: volumeControl,
    matching: find.byType(Tooltip),
  );
  Finder volumeAction(String label) => find.descendant(
    of: volumeControl,
    matching: find.byWidgetPredicate(
      (widget) => widget is PunkIcon && widget.semanticLabel == label,
    ),
  );
  final mute = volumeAction('Mute preview');
  final unmute = volumeAction('Unmute preview');
  expect(idleTrack, findsNothing);
  expect(seekSlider, findsNothing);
  expect(volumeControl, findsNothing);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: tester.getCenter(image));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 160));
  expect(seekSlider, findsOneWidget);
  expect(volumeSlider, findsOneWidget);
  final slider = tester.widget<Slider>(volumeSlider);
  expect(slider.value, 0);
  expect(slider.label, isNull);
  expect(slider.semanticFormatterCallback?.call(50), '50%');
  expect(volumeTooltips, findsNothing);
  expect(unmute, findsOneWidget);
  expect(tester.getSize(cardShell), cardSize);
  final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
  expect(scale.scale, closeTo(1.02, 0.002));
  final track = tester.getRect(seekSlider);
  expect(track.center.dy, closeTo(tester.getBottomLeft(image).dy, 0.01));
  final previewRect = tester.getRect(image);
  final volumeRect = tester.getRect(volumeControl);
  expect(volumeRect.left - previewRect.left, inInclusiveRange(0, 12));
  expect(volumeRect.top - previewRect.top, inInclusiveRange(0, 12));

  Future<void> clickPreviewControl(Finder control) async {
    final center = tester.getCenter(control);
    await mouse.moveTo(center);
    await mouse.down(center);
    await mouse.up();
    await tester.pump();
  }

  await clickPreviewControl(volumeSlider);
  final chosenVolume = testPlayback.audio.value;
  expect(chosenVolume, closeTo(50, 10));
  expect(tester.widget<Slider>(volumeSlider).value, chosenVolume);
  expect(volumeTooltips, findsNothing);
  await clickPreviewControl(mute);
  expect(testPlayback.audio.value, 0);
  await clickPreviewControl(unmute);
  expect(testPlayback.audio.value, chosenVolume);
  expect(openedPath, isNull);

  final previewCenter = tester.getCenter(image);
  await mouse.moveTo(previewCenter);
  await tester.pump(const Duration(seconds: 1));
  await mouse.moveBy(const Offset(18, 0));
  await tester.pump(const Duration(milliseconds: 1999));
  expect(volumeControl, findsOneWidget);
  await tester.pump(const Duration(milliseconds: 1));
  expect(volumeControl, findsNothing);
  expect(seekSlider, findsOneWidget);
  expect(testPlayback.visiblePath.value, video.path);
  expect(testPlayback.audio.value, chosenVolume);

  await mouse.moveTo(previewCenter);
  await tester.pump();
  expect(tester.widget<Slider>(volumeSlider).value, chosenVolume);

  final volumeCenter = tester.getCenter(volumeSlider);
  await mouse.moveTo(volumeCenter);
  await mouse.down(volumeCenter);
  await mouse.moveBy(const Offset(24, 0));
  await tester.pump(const Duration(seconds: 3));
  expect(volumeControl, findsOneWidget);
  await mouse.up();
  await tester.pump(const Duration(seconds: 2));
  expect(volumeControl, findsNothing);

  final start = Offset(track.left + track.width * 0.25, track.center.dy);
  final outside = Offset(track.left + track.width * 0.75, track.bottom + 85);
  await mouse.moveTo(start);
  await mouse.down(start);
  await mouse.moveTo(Offset(outside.dx, start.dy));
  await mouse.moveTo(outside);
  await tester.pump();
  expect(seekSlider, findsOneWidget, reason: 'A held drag keeps its preview.');
  expect(testPlayback.seeks, isEmpty);
  await mouse.up();
  await tester.pumpAndSettle();
  expect(testPlayback.seeks.single.inMilliseconds, closeTo(7500, 300));
  expect(openedPath, isNull, reason: 'Scrubbing must not open the editor.');
  expect(seekSlider, findsNothing);
  expect(volumeControl, findsNothing);
  expect(idleTrack, findsNothing);
  expect(tester.getSize(cardShell), cardSize);
  await mouse.removePointer();

  tester.view.physicalSize = const Size(800, 230);
  await tester.pump();
  final title = find.text('Sources');
  final header = find.ancestor(
    of: title,
    matching: find.byType(WorkspaceToolbar),
  );
  final grid = find.byType(SliverGrid);
  final scroll = find.byType(CustomScrollView);
  expect(scroll, findsOneWidget);
  expect(find.ancestor(of: title, matching: scroll), findsNothing);
  expect(
    tester.getRect(header),
    Rect.fromLTRB(96, 0, 800, tester.getTopLeft(scroll).dy),
  );
  final titleBefore = tester.getRect(title);
  final openVideoBefore = tester.getRect(openVideo);
  final gridBefore = tester.getTopLeft(image).dy;
  await tester.drag(scroll, const Offset(0, -80));
  await tester.pumpAndSettle();
  expect(grid, findsOneWidget);
  expect(tester.getRect(title), titleBefore);
  expect(tester.getRect(openVideo), openVideoBefore);
  expect(tester.getTopLeft(image).dy, lessThan(gridBefore));
}

Finder get _galleryScroll => find.descendant(
  of: find.byType(CustomScrollView),
  matching: find.byType(Scrollable),
);

HighlightsGalleryController _folderController(Directory folder) {
  final controller = HighlightsGalleryController(
    library: RecordingLibrary(initialFolder: folder.path),
  );
  addTearDown(controller.dispose);
  return controller;
}

Finder _findPreviewSeek() => find.byWidgetPredicate(
  (widget) => widget is Slider && widget.label == 'Preview position',
);

class _GallerySemanticsBinding extends AutomatedTestWidgetsFlutterBinding {
  void Function(Map<int, List<int>>)? observeUpdate;

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() {
    final observe = observeUpdate;
    return observe == null
        ? super.createSemanticsUpdateBuilder()
        : _TraversalUpdateBuilder(observe);
  }
}

class _TraversalUpdateBuilder extends Fake
    implements ui.SemanticsUpdateBuilder {
  _TraversalUpdateBuilder(this.onUpdate);

  final void Function(Map<int, List<int>>) onUpdate;
  final _childrenByNode = <int, List<int>>{};

  @override
  ui.SemanticsUpdate build() {
    onUpdate(_childrenByNode);
    return ui.SemanticsUpdateBuilder().build();
  }

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {}

  @override
  void updateNode({
    required int id,
    required ui.SemanticsFlags flags,
    required int actions,
    required int maxValueLength,
    required int currentValueLength,
    required int textSelectionBase,
    required int textSelectionExtent,
    required int platformViewId,
    required int scrollChildren,
    required int scrollIndex,
    required int? traversalParent,
    required double scrollPosition,
    required double scrollExtentMax,
    required double scrollExtentMin,
    required Rect rect,
    required String identifier,
    required String label,
    List<ui.StringAttribute>? labelAttributes,
    required String value,
    List<ui.StringAttribute>? valueAttributes,
    required String increasedValue,
    List<ui.StringAttribute>? increasedValueAttributes,
    required String decreasedValue,
    List<ui.StringAttribute>? decreasedValueAttributes,
    required String hint,
    List<ui.StringAttribute>? hintAttributes,
    String? tooltip,
    TextDirection? textDirection,
    required Float64List transform,
    required Float64List hitTestTransform,
    required Int32List childrenInTraversalOrder,
    required Int32List childrenInHitTestOrder,
    required Int32List additionalActions,
    int headingLevel = 0,
    String? linkUrl,
    ui.SemanticsRole role = ui.SemanticsRole.none,
    required List<String>? controlsNodes,
    ui.SemanticsValidationResult validationResult =
        ui.SemanticsValidationResult.none,
    ui.SemanticsHitTestBehavior hitTestBehavior =
        ui.SemanticsHitTestBehavior.defer,
    required ui.SemanticsInputType inputType,
    required Locale? locale,
    required String minValue,
    required String maxValue,
  }) {
    _childrenByNode[id] = childrenInTraversalOrder;
  }
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  @override
  void start() {}
}

class _FakeGalleryHoverPlayback implements GalleryHoverPlayback {
  _FakeGalleryHoverPlayback({this.showOnEnter = true});

  static const frameKey = ValueKey('gallery-test-preview-frame');

  final bool showOnEnter;

  @override
  final ValueNotifier<String?> visiblePath = ValueNotifier(null);

  @override
  final audio = GalleryPreviewAudio();

  @override
  final ValueNotifier<({Duration position, Duration duration})> progress =
      ValueNotifier((
        position: const Duration(seconds: 2),
        duration: const Duration(seconds: 10),
      ));

  final seeks = <Duration>[];
  int recycleReleases = 0;
  String? held;

  @override
  void enter(String path) {
    if (held == null && showOnEnter) visiblePath.value = path;
  }

  @override
  void leave(String path) {
    if (held == null && visiblePath.value == path) clear();
  }

  @override
  void clear() => visiblePath.value = null;

  @override
  void pauseForMenu(String path) => held = path;

  @override
  void menuClosed() {
    held = null;
    clear();
  }

  @override
  Future<void> releaseForRecycle() async {
    recycleReleases++;
    clear();
  }

  @override
  void seek(String path, Duration position) {
    if (visiblePath.value == path) seeks.add(position);
  }

  @override
  Widget buildVideo() => ValueListenableBuilder(
    key: frameKey,
    valueListenable: progress,
    builder: (context, frame, _) =>
        SizedBox.expand(key: ValueKey(frame.position)),
  );

  @override
  void dispose() {
    audio.dispose();
    visiblePath.dispose();
    progress.dispose();
  }
}
