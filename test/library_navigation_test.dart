import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/catalog/project_summary.dart';
import 'package:pam_punk_studio/src/editor/clip_workspace.dart';
import 'package:pam_punk_studio/src/export/export_plan_summary.dart';
import 'package:pam_punk_studio/src/export/export_preview.dart';
import 'package:pam_punk_studio/src/gallery/clip_cover_badge.dart';
import 'package:pam_punk_studio/src/gallery/clip_rating_badge.dart';
import 'package:pam_punk_studio/src/gallery/export_recording_card.dart';
import 'package:pam_punk_studio/src/gallery/gallery_hover_playback.dart';
import 'package:pam_punk_studio/src/gallery/gallery_section_header.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/library_history.dart';
import 'package:pam_punk_studio/src/gallery/library_sidebar.dart';
import 'package:pam_punk_studio/src/gallery/library_section.dart';
import 'package:pam_punk_studio/src/gallery/rated_clip_sort_toggle.dart';
import 'package:pam_punk_studio/src/gallery/recording_card_frame.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

import 'gallery_navigation.dart';

class _Scan extends HighlightsGalleryController {
  _Scan() : super(library: RecordingLibrary());
  @override
  void start() {}
}

class _HoverPlayback extends GalleryHoverPlayback {
  final entered = <String>[];

  @override
  void enter(String path) => entered.add(path);
}

class _Catalog extends ClipRatingStore {
  final viewed = <ClipFileKey>{};

  @override
  Future<Set<ClipFileKey>> readViewed(List<ClipFileKey> keys) async =>
      viewed.intersection(keys.toSet());

  @override
  Future<void> markViewed(ClipRatingSource source) async {
    viewed.add(source.fileKey);
  }
}

void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day, 12);
  GameplayRecordingClip clip(
    String name,
    int minutes, {
    int? created,
    String game = 'Race',
  }) => (
    path: 'Videos/$name.mp4',
    name: '$name.mp4',
    game: game,
    created: today.add(Duration(minutes: created ?? minutes)),
    modified: today.add(Duration(minutes: minutes)),
    size: 20,
  );
  final first = clip('First', 0);
  final second = clip('Second', -15, created: 5);
  final yesterday = clip('Earlier', -1440);
  ClipFileKey key(GameplayRecordingClip clip) =>
      clipFileKey(clip.path, clip.size, clip.modified);
  ProjectSummary project(String path, {int minutes = 0, int layers = 2}) =>
      ProjectSummary(
        (
          path: path,
          key: clipFileKey(path, 20, today),
          id: null,
          createdAtUs: null,
          rating: null,
          tags: const [],
          recycledAt: null,
        ),
        [
          (
            id: path,
            updatedAtUs: today
                .add(Duration(minutes: minutes))
                .microsecondsSinceEpoch,
            layerCount: layers,
          ),
        ],
      );
  ClipRatingSource source(GameplayRecordingClip clip) => ClipRatingSource(
    video: VideoInfo(
      path: clip.path,
      duration: const Duration(seconds: 10),
      hasAudio: false,
    ),
    sizeBytes: clip.size,
    modifiedAt: clip.modified,
    createdAt: clip.created,
  );
  const player = ValueKey('player');
  final menu = find.byType(LibrarySidebar);
  final gallery = find.byType(HighlightsGallery);
  final list = find.byType(CustomScrollView);
  Finder newBadge(GameplayRecordingClip clip) => find.descendant(
    of: find.byKey(ValueKey(clip.path)),
    matching: find.text('NEW'),
  );

  void expectNewMark(GameplayRecordingClip clip, Matcher matcher) {
    expect(newBadge(clip), matcher);
    expect(
      find.descendant(
        of: find.byKey(ValueKey(clip.path)),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == 'New',
        ),
      ),
      matcher,
    );
  }

  Future<ValueNotifier<String?>> mount(
    WidgetTester tester,
    double width, {
    LibraryHistory? history,
    ValueNotifier<Map<ClipFileKey, ProjectSummary>>? projects,
    GalleryHoverPlayback? hover,
    Future<HighlightCover?> Function(String, {required bool includeMetadata})?
    loadCover,
    List<GameplayRecordingClip> extra = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = _Scan()
      ..value = GameplayRecordingScan(
        folders: [
          GameplayRecordingFolder(
            path: 'Videos',
            kinds: const [GameplayRecordingSourceKind.obs],
            clips: [first, yesterday, ...extra],
          ),
          GameplayRecordingFolder(
            path: 'Other',
            kinds: const [GameplayRecordingSourceKind.custom],
            clips: [second],
          ),
          GameplayRecordingFolder(
            path: 'Videos/Empty',
            kinds: const [GameplayRecordingSourceKind.custom],
            clips: const [],
          ),
        ],
        hasUnreadableFolders: false,
      );
    final selection = ValueNotifier<String?>(null);
    final tags = ValueNotifier(<ClipFileKey, List<String>>{});
    final ratings = ValueNotifier({key(first): 8});
    addTearDown(controller.dispose);
    addTearDown(selection.dispose);
    addTearDown(ratings.dispose);
    addTearDown(tags.dispose);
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
                controller: controller,
                history: history,
                projects: projects,
                loadCover: loadCover,
                createHoverPlayback: hover == null ? null : () => hover,
                selectedPath: path,
                onOpen: (path) => selection.value = path,
                onPickVideo: () {},
                ratings: ratings,
                tags: tags,
              ),
              editorBuilder: path == null
                  ? null
                  : (_) => const SizedBox.expand(key: player),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return selection;
  }

  testWidgets('NEW precedes the title and leaves metadata at full width', (
    tester,
  ) async {
    final recording = clip(
      'A highlight with a filename that is longer than the available width',
      15,
      game: 'A game with a name that exceeds the available metadata width',
    );
    await mount(tester, 480, extra: [recording]);
    final card = find.byKey(ValueKey(recording.path));
    final metadata = find.descendant(
      of: card,
      matching: find.textContaining(recording.game),
    );
    void checkBadge() {
      expectNewMark(recording, findsOneWidget);
      final bounds = tester.getRect(card);
      final title = tester.getRect(find.text(recording.name));
      final label = tester.getRect(metadata);
      final badge = tester.getRect(
        find.ancestor(
          of: newBadge(recording),
          matching: find.byType(ClipCoverBadge),
        ),
      );
      expect(badge.center.dy, closeTo(title.center.dy, 1));
      expect(badge.left, greaterThanOrEqualTo(bounds.left));
      expect(badge.right, lessThan(title.left));
      expect(label.top, greaterThanOrEqualTo(title.bottom));
      final inset = bounds.width < 280 ? 10 : 17;
      expect(label.left, closeTo(bounds.left + inset, .01));
      expect(label.right, closeTo(bounds.right - inset, .01));
      expect(tester.takeException(), isNull);
    }

    checkBadge();
    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(first.path)));
    await tester.pumpAndSettle();
    expect(find.byKey(player), findsOneWidget);
    checkBadge();
  });

  testWidgets(
    'sidebar selection moves the gutter marker without moving clips',
    (tester) async {
      final selection = await mount(tester, 1200);
      Finder card(GameplayRecordingClip clip) =>
          find.byKey(ValueKey(clip.path));
      await tester.tap(card(first));
      await tester.pumpAndSettle();
      expect(find.byKey(player), findsOneWidget);
      final theme = Theme.of(tester.element(gallery));
      final markerDecoration = BoxDecoration(
        color: theme.accentColor,
        borderRadius: BorderRadius.circular(3),
      );
      final firstBounds = tester.getRect(card(first));
      final secondBounds = tester.getRect(card(second));

      void checkCard(GameplayRecordingClip clip, {required bool selected}) {
        final frame = find.descendant(
          of: card(clip),
          matching: find.byType(RecordingCardFrame),
        );
        final title = find.descendant(
          of: frame,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is RichText && widget.text.toPlainText() == clip.name,
          ),
        );
        final surface = tester
            .element(title)
            .findAncestorWidgetOfExactType<Material>()!;
        expect(
          tester.widget<RichText>(title).text.style?.color,
          theme.textColorPrimary,
        );
        final plate = tester
            .element(title)
            .findAncestorWidgetOfExactType<PunkSurface>()!;
        expect(plate.depth, selected ? PunkDepth.pressed : PunkDepth.panel);
        expect(surface.type, MaterialType.transparency);
        expect((surface.shape as RoundedRectangleBorder).side, BorderSide.none);
        final marker = find.descendant(
          of: frame,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox && widget.decoration == markerDecoration,
          ),
        );
        expect(marker, selected ? findsOneWidget : findsNothing);
        if (!selected) return;
        final stack = tester
            .element(marker)
            .findAncestorWidgetOfExactType<Stack>()!;
        expect(stack.clipBehavior, Clip.none);
        expect(
          find.descendant(of: find.byWidget(surface), matching: marker),
          findsNothing,
        );
        expect(marker.hitTestable(), findsNothing);
        final bounds = tester.getRect(frame);
        expect(
          tester.getRect(marker),
          Rect.fromLTWH(bounds.left - 9, bounds.top + 4, 5, bounds.height - 8),
        );
      }

      checkCard(first, selected: true);
      checkCard(second, selected: false);
      await tester.tap(card(second));
      await tester.pumpAndSettle();
      expect(selection.value, second.path);
      checkCard(first, selected: false);
      checkCard(second, selected: true);
      expect(tester.getRect(card(first)), firstBounds);
      expect(tester.getRect(card(second)), secondBounds);
    },
  );

  for (final width in [999.0, 760.0, 480.0]) {
    testWidgets('narrow playback replaces the entire library at width $width', (
      tester,
    ) async {
      final selection = await mount(tester, width);
      final state = tester.state(gallery);
      expect(tester.getSize(menu).width, 96);
      await selectLibrarySection(tester, 'New recordings');
      await tester.tap(find.byKey(ValueKey(second.path)));
      await tester.pumpAndSettle();
      expect(selection.value, second.path);
      expect(menu, findsNothing);
      expect(gallery, findsNothing);
      expect(list, findsNothing);
      expect(
        tester.getRect(find.byKey(player)),
        Rect.fromLTWH(0, 0, width, 800),
      );
      selection.value = null;
      await tester.pumpAndSettle();
      expect(tester.state(gallery), same(state));
      expect(
        tester.widget<LibrarySidebar>(menu).selected,
        LibrarySection.unseen,
      );
      expect(tester.getSize(menu).width, 96);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [1440.0, 1000.0]) {
    testWidgets('menu and clip list share a boundary at width $width', (
      tester,
    ) async {
      final selection = await mount(tester, width);
      final boundary = tester.getTopRight(menu).dx;
      expect(boundary, 248);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey(first.path)));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(tester.getTopRight(gallery).dx, boundary);
      expect(tester.getTopLeft(find.byKey(player)).dx, boundary);
      expect(list, findsOneWidget);
      expect(find.byType(ClipRatingBadge), findsOneWidget);
      expect(
        find.descendant(of: list, matching: find.byType(Tooltip)),
        findsNothing,
      );
      expect(find.text('All recordings'), findsOneWidget);
      final card = tester.getRect(find.byKey(ValueKey(first.path)));
      final cardLeft = card.left;
      final rail = find.descendant(
        of: list,
        matching: find.bySubtype<RawScrollbar>(),
      );
      final scrollbar = tester.widget<RawScrollbar>(rail);
      final thumbLeft =
          tester.getTopRight(rail).dx -
          scrollbar.thickness! -
          scrollbar.crossAxisMargin;
      expect(thumbLeft - card.right, greaterThanOrEqualTo(7));
      final titleLeft = tester.getTopLeft(find.text('All recordings')).dx;
      expect(cardLeft, titleLeft);
      expect(tester.getTopLeft(find.text('Yesterday')).dx, titleLeft);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.byTooltip('Open video (Ctrl+O)'), findsNothing);
      expect(
        find.descendant(of: list, matching: find.byType(Text)),
        findsWidgets,
      );
      await tester.tap(find.byKey(ValueKey(second.path)));
      await tester.pumpAndSettle();
      expect(selection.value, second.path);
      expect(tester.getTopLeft(find.byKey(player)).dx, boundary);
      selection.value = null;
      await tester.pumpAndSettle();
      expect(tester.getTopRight(menu).dx, boundary);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('All and New show the same creation dates and order', (
    tester,
  ) async {
    final revised = clip('Revised', 30, created: -2880);
    await mount(tester, 1300, extra: [revised]);
    tester.view.physicalSize = const Size(1300, 1200);
    await tester.pumpAndSettle();

    void checkDates() {
      final context = tester.element(gallery);
      final date = MaterialLocalizations.of(context)
          .formatShortDate(revised.created);
      final time = TimeOfDay.fromDateTime(revised.created).format(context);
      expect(
        tester.getTopLeft(find.text(second.name)).dx,
        lessThan(tester.getTopLeft(find.text(first.name)).dx),
      );
      expect(
        tester.getTopLeft(find.text(date)).dy,
        greaterThan(tester.getBottomLeft(find.text(yesterday.name)).dy),
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey(revised.path)),
          matching: find.textContaining(
            AppLocalizations.of(context)!.highlightsRecordedAt(date, time),
          ),
        ),
        findsOneWidget,
      );
    }

    checkDates();
    await selectLibrarySection(tester, 'New recordings');
    checkDates();
  });

  for (final editor in [false, true]) {
    final view = editor ? 'editor' : 'home';
    testWidgets('date and session title gaps match in the $view gallery', (
      tester,
    ) async {
      final short = clip('Short', 60, game: '');
      const game =
          'International endurance championship qualifying round with a '
          'second stage and an extended sprint to the finish line';
      final long = clip('Long', 50, game: game, created: 70);
      final selection = await mount(tester, 1000, extra: [short, long]);
      tester.view.physicalSize = const Size(1000, 1200);
      Finder card(GameplayRecordingClip clip) =>
          find.byKey(ValueKey(clip.path));
      double gap(Finder title, GameplayRecordingClip clip) =>
          tester.getTopLeft(card(clip)).dy - tester.getBottomLeft(title).dy;

      Future<void> show(String section, GameplayRecordingClip firstClip) async {
        if (selection.value != null) {
          selection.value = null;
          await tester.pumpAndSettle();
        }
        await selectLibrarySection(tester, section);
        if (editor) {
          await tester.tap(card(firstClip));
          await tester.pumpAndSettle();
          expect(find.byKey(player), findsOneWidget);
        }
      }

      await show('All recordings', long);
      final dateGap = gap(find.text('Today'), long);
      final beforeDate =
          tester.getTopLeft(find.text('Yesterday')).dy -
          tester.getBottomLeft(card(first)).dy;
      final firstRowTop = tester.getTopLeft(card(long)).dy;
      await show('New recordings', long);
      final newGap = gap(find.text('Today'), long);
      await show('Sessions', short);
      final singleLine = find.textContaining(RegExp(r'^Today ·'));
      final wrapped = find.textContaining('$game · Today');
      final beforeSession =
          tester.getTopLeft(wrapped).dy - tester.getBottomLeft(card(short)).dy;
      expect([
        beforeDate,
        beforeSession,
      ], everyElement(greaterThanOrEqualTo(editor ? 24 : 28)));
      expect(tester.getTopLeft(card(short)).dy, closeTo(firstRowTop, .01));
      expect(
        tester.getSize(wrapped).height,
        greaterThan(tester.getSize(singleLine).height),
      );
      expect([
        dateGap,
        newGap,
        gap(singleLine, short),
        gap(wrapped, long),
      ], everyElement(closeTo(12, 0.01)));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('returning from a later date restores the same row', (
    tester,
  ) async {
    final older = [for (var i = 2; i < 50; i++) clip('Older $i', -1440 * i)];
    final selection = await mount(tester, 1200, extra: older);
    final target = find.byKey(ValueKey(older[13].path));
    await tester.scrollUntilVisible(
      target,
      290,
      scrollable: find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    final position = tester.getTopLeft(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(selection.value, older[13].path);
    expect(target.hitTestable(), findsOneWidget);
    selection.value = null;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(target).dy, closeTo(position.dy, .1));
  });

  testWidgets('the queue reveals a clip in a distant multi-clip session', (
    tester,
  ) async {
    final older = [
      for (var i = 1; i <= 20; i++) ...[
        clip('Start $i', -60 * i),
        clip('End $i', -60 * i + 15),
      ],
    ];
    final selection = await mount(tester, 1200, extra: older);
    await selectLibrarySection(tester, 'Sessions');
    // The first session has two clips. Each older pair is newest first.
    final target = find.byKey(ValueKey(older[30].path));
    expect(target, findsNothing);
    selection.value = older[30].path;
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    final index = find.ancestor(
      of: target,
      matching: find.byType(IndexedSemantics),
    );
    expect(tester.widget<IndexedSemantics>(index).index, 2 + 30 + 1);
  });

  testWidgets('a manual source added from results is visible while scrolled', (
    tester,
  ) async {
    final older = [for (var i = 2; i < 45; i++) clip('Old $i', -1440 * i)];
    await mount(tester, 1200, extra: older);
    final scan = tester.widget<HighlightsGallery>(gallery).controller;
    final scroll = tester.widget<CustomScrollView>(list).controller!;
    scroll.jumpTo(500);
    await tester.pumpAndSettle();
    final before = tester
        .widget<LibrarySidebar>(menu)
        .counts[LibrarySection.all]!;
    scan.value = GameplayRecordingScan(
      folders: [
        ...scan.value!.folders,
        GameplayRecordingFolder(
          path: 'Archive',
          kinds: const [GameplayRecordingSourceKind.custom],
          clips: [clip('Relinked', 30)],
        ),
      ],
      hasUnreadableFolders: false,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibrarySidebar>(menu).counts[LibrarySection.all],
      before + 1,
    );
    expect(scroll.offset, greaterThan(0));
  });

  testWidgets('a long New list updates away from the top in both views', (
    tester,
  ) async {
    final older = [for (var i = 2; i < 155; i++) clip('Old $i', -1440 * i)];
    final selection = await mount(tester, 1200, extra: older);
    await selectLibrarySection(tester, 'New recordings');
    final scan = tester.widget<HighlightsGallery>(gallery).controller;
    final scroll = tester.widget<CustomScrollView>(list).controller!;
    final last = find.byKey(ValueKey(older.last.path));
    final arrival = clip('Latest', 21);
    final incoming = GameplayRecordingFolder(
      path: 'Added',
      kinds: const [GameplayRecordingSourceKind.custom],
      clips: [arrival],
    );
    final original = scan.value!;
    void publish() {
      scan.value = GameplayRecordingScan(
        folders: [...original.folders, incoming],
        hasUnreadableFolders: false,
      );
    }

    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    publish();
    await tester.pumpAndSettle();
    expect(
      tester.widget<LibrarySidebar>(menu).counts[LibrarySection.unseen],
      older.length + 4,
    );
    expect(scroll.offset, greaterThan(0));
    scan.value = original;
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    final before = scroll.position.maxScrollExtent;
    publish();
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, greaterThan(before));
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text(arrival.name), findsOneWidget);
    expect(find.text(older.last.name), findsNothing);
    selection.value = null;
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('sections use the same scan and preserve the source tree', (
    tester,
  ) async {
    await mount(tester, 1300);
    await selectLibrarySection(tester, 'Rated');
    expect(find.text(first.name), findsOneWidget);
    expect(find.text(second.name), findsNothing);
    expect(find.text('Newest'), findsOneWidget);
    final card = find.byKey(ValueKey(first.path));
    expect(
      tester.getTopLeft(card).dy -
          tester.getBottomLeft(find.byType(RatedClipSortToggle)).dy,
      closeTo(12, .01),
    );
    await selectLibrarySection(tester, 'Sessions');
    expect(find.textContaining('Race · Today'), findsOneWidget);
    expect(find.textContaining('Race · Yesterday'), findsOneWidget);
    await selectLibrarySection(tester, 'Exports');
    expect(
      find.text('Your exported videos and audio files will appear here.'),
      findsOneWidget,
    );
    await selectLibrarySection(tester, 'Sources');
    expect(find.text('OBS Studio'), findsOneWidget);
    final folder = find.ancestor(
      of: find.text('OBS Studio'),
      matching: find.byType(GallerySectionHeader),
    );
    final folderContent = find
        .descendant(of: folder, matching: find.byType(Column))
        .first;
    expect(
      tester.getTopLeft(card).dy - tester.getBottomLeft(folderContent).dy,
      closeTo(12, .01),
    );
    expect(find.text('Rated clips'), findsNothing);
    expect(find.text('Empty'), findsOneWidget);
    expect(find.text('0 videos'), findsOneWidget);
    expect(find.text('Add clips folder'), findsOneWidget);
    await selectLibrarySection(tester, 'New recordings');
    expect(
      tester.getTopLeft(find.text(second.name)).dx,
      lessThan(tester.getTopLeft(find.text(first.name)).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'New retains opened files and admits arrivals until section reentry',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'pam-punk-library-',
      );
      final catalog = _Catalog()..viewed.add(key(yesterday));
      final history = LibraryHistory(
        catalog: catalog,
        exportDirectory: directory,
      );
      addTearDown(() => directory.delete(recursive: true));
      await tester.runAsync(history.refresh);
      final selection = await mount(tester, 1200, history: history);
      expectNewMark(first, findsOneWidget);
      expectNewMark(yesterday, findsNothing);
      await selectLibrarySection(tester, 'New recordings');
      expect(find.text(yesterday.name), findsNothing);
      await tester.tap(find.byKey(ValueKey(first.path)));
      await tester.pumpAndSettle();
      await history.markViewed(source(first));
      await tester.pumpAndSettle();
      expect(find.text(first.name), findsOneWidget);
      expectNewMark(first, findsNothing);
      expectNewMark(second, findsOneWidget);
      final scan = tester.widget<HighlightsGallery>(gallery).controller;
      final added = clip('Arrived', 10);
      scan.value = GameplayRecordingScan(
        folders: [
          ...scan.value!.folders,
          GameplayRecordingFolder(
            path: 'Added',
            kinds: const [GameplayRecordingSourceKind.custom],
            clips: [added],
          ),
        ],
        hasUnreadableFolders: false,
      );
      await tester.pumpAndSettle();
      expectNewMark(added, findsOneWidget);
      expect(find.text(first.name), findsOneWidget);
      selection.value = null;
      await tester.pumpAndSettle();
      expect(find.text(first.name), findsOneWidget);
      expect(find.text(second.name), findsOneWidget);
      expectNewMark(first, findsNothing);
      expectNewMark(added, findsOneWidget);
      expect(
        tester.widget<LibrarySidebar>(menu).counts[LibrarySection.unseen],
        2,
      );
      await selectLibrarySection(tester, 'New recordings');
      expect(find.text(first.name), findsOneWidget);
      expectNewMark(first, findsNothing);
      // A successful open in another window also clears the marker in place.
      catalog.viewed.add(key(second));
      await tester.runAsync(history.refresh);
      await tester.pumpAndSettle();
      expect(find.text(second.name), findsOneWidget);
      expectNewMark(second, findsNothing);
      expectNewMark(added, findsOneWidget);
      await selectLibrarySection(tester, 'Rated');
      await selectLibrarySection(tester, 'New recordings');
      expect(find.text(second.name), findsNothing);
      expect(find.text(first.name), findsNothing);
      expectNewMark(added, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      history.dispose();
      await catalog.close();
    },
  );

  testWidgets('Projects are sorted by the most recent edit to each recording', (
    tester,
  ) async {
    final projects = ValueNotifier({
      key(first): project(first.path, layers: 1),
      key(yesterday): project(yesterday.path, minutes: 5, layers: 3),
      clipFileKey(second.path, second.size + 1, second.modified): project(
        second.path,
      ),
    });
    addTearDown(projects.dispose);
    final selection = await mount(tester, 1200, projects: projects);
    await selectLibrarySection(tester, 'Projects');
    final button = find.descendant(
      of: menu,
      matching: find.bySemanticsLabel('Projects'),
    );
    expect(tester.getSemantics(button).value, '2');
    expect(find.text(second.name), findsNothing);
    expect(
      tester.getTopLeft(find.text(yesterday.name)).dx,
      lessThan(tester.getTopLeft(find.text(first.name)).dx),
    );
    expect(find.textContaining('1 layer · Edited'), findsOneWidget);
    expect(find.textContaining('3 layers · Edited'), findsOneWidget);
    projects.value = {
      ...projects.value,
      key(first): project(first.path, minutes: 10, layers: 4),
    };
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text(first.name)).dx,
      lessThan(tester.getTopLeft(find.text(yesterday.name)).dx),
    );
    expect(find.textContaining('4 layers · Edited'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey(yesterday.path)));
    await tester.pumpAndSettle();
    expect(selection.value, yesterday.path);
    projects.value = {};
    await tester.pumpAndSettle();
    expect(find.byKey(player), findsOneWidget);
    expect(find.text(yesterday.name), findsNothing);
    selection.value = null;
    await tester.pumpAndSettle();
    expect(tester.getSemantics(button).value, '0');
    expect(find.text('Add a layer to a video to see it here.'), findsOneWidget);
  });

  testWidgets('Projects include recordings opened outside the source folders', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('pam-punk-projects-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('Direct.mp4'))
      ..writeAsBytesSync([1, 2, 3]);
    final stat = file.statSync();
    final projects = ValueNotifier(<ClipFileKey, ProjectSummary>{});
    addTearDown(projects.dispose);
    final selection = await mount(tester, 1200, projects: projects);
    await selectLibrarySection(tester, 'Projects');
    final card = find.byKey(ValueKey(file.path));
    await tester.runAsync(() async {
      projects.value = {
        clipFileKey(file.path, stat.size, stat.modified): project(file.path),
      };
      for (var i = 0; i < 50 && card.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(selection.value, file.path);
  });

  testWidgets('a replaced export ignores late metadata for the previous file', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('pam-punk-replaced-');
    addTearDown(() => directory.delete(recursive: true));
    final catalog = _Catalog();
    final history = LibraryHistory(
      catalog: catalog,
      exportDirectory: directory,
    );
    final file = File.fromUri(directory.uri.resolve('published.mp4'))
      ..writeAsBytesSync([1]);
    await tester.runAsync(history.refreshExports);
    final pending = Completer<HighlightCover>();
    var requests = 0;
    HighlightCover details(int seconds) => (
      image: null,
      video: VideoInfo(
        path: file.path,
        duration: Duration(seconds: seconds),
        hasAudio: false,
      ),
    );
    await mount(
      tester,
      1200,
      history: history,
      loadCover: (path, {required includeMetadata}) async {
        if (!includeMetadata) return null;
        requests++;
        if (requests == 1) return pending.future;
        return details(25);
      },
    );
    await selectLibrarySection(tester, 'Exports');
    expect(requests, 1);
    file.writeAsBytesSync([1, 2]);
    await tester.runAsync(history.refreshExports);
    await tester.pump();
    pending.complete(details(55));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('00:55'), findsNothing);
    expect(find.text('00:25'), findsOneWidget);
    await selectLibrarySection(tester, 'All recordings');
    await selectLibrarySection(tester, 'Exports');
    expect(requests, 2);
    expect(find.text('00:25'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    history.dispose();
    await catalog.close();
  });

  testWidgets('audio exports skip video covers and open local file actions', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('pam-punk-audio-');
    addTearDown(() => directory.delete(recursive: true));
    final catalog = _Catalog();
    final history = LibraryHistory(
      catalog: catalog,
      exportDirectory: directory,
    );
    const filename = 'published.WAV';
    File.fromUri(directory.uri.resolve(filename))
        .writeAsBytesSync(List.filled(1000, 0));
    await tester.runAsync(history.refreshExports);
    final requests = <String>[];
    final selection = await mount(
      tester,
      1200,
      history: history,
      loadCover: (path, {required includeMetadata}) async {
        requests.add(path);
        return null;
      },
    );
    await selectLibrarySection(tester, 'Exports');
    expect(requests.where((path) => path.endsWith(filename)), isEmpty);
    expect(find.text('WAV · 1 kB'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text(filename)));
    await tester.pumpAndSettle();
    expect(selection.value, isNull);
    expect(find.byType(ExportPreview), findsNothing);
    expect(find.text('Audio only'), findsOneWidget);
    expect(find.text('Open in default player'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    history.dispose();
    await catalog.close();
  });

  testWidgets('exports scale on hover and open the player only on click', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('pam-punk-exports-');
    addTearDown(() => directory.delete(recursive: true));
    final catalog = _Catalog();
    final history = LibraryHistory(
      catalog: catalog,
      exportDirectory: directory,
    );
    const filename = 'published.mp4';
    final output = File.fromUri(directory.uri.resolve(filename))
      ..writeAsBytesSync([1]);
    await tester.runAsync(history.refresh);
    final hover = _HoverPlayback();
    final selection = await mount(tester, 1200, history: history, hover: hover);
    await selectLibrarySection(tester, 'Exports');
    expect(find.byTooltip('Open video (Ctrl+O)'), findsNothing);
    final row = find.byType(ExportRecordingCard);
    final dialog = find.byType(Dialog);
    expect(find.text('Preview'), findsNothing);
    expect(find.byTooltip('Preview'), findsNothing);
    final original = tester.getRect(row);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text(filename)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    final enlarged = tester.getRect(row);
    expect(enlarged.width, greaterThan(original.width));
    expect(enlarged.center.dx, closeTo(original.center.dx, .01));
    expect(hover.entered, isEmpty);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(tester.getRect(row), original);
    await mouse.removePointer();
    expect(selection.value, isNull);
    expect(find.byKey(player), findsNothing);
    expect(dialog, findsNothing);

    await tester.tapAt(tester.getCenter(find.text(filename)));
    // Check the preview's first frame without starting the native decoder.
    await IOOverrides.runZoned(
      () async {
        await tester.pump();
        expect(
          find.descendant(of: dialog, matching: find.byType(ExportPreview)),
          findsOneWidget,
        );
        await tester.pumpAndSettle();
      },
      createFile: (path) => path == output.path
          ? output
          : throw FileSystemException('Unavailable', path),
    );
    expect(selection.value, isNull);
    expect(find.byKey(player), findsNothing);
    for (final label in ['Preview', filename, 'Show in File Explorer']) {
      expect(
        find.descendant(of: dialog, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(find.byType(ExportPlanSummary), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(selection.value, isNull);
    expect(
      tester.widget<LibrarySidebar>(menu).selected,
      LibrarySection.exports,
    );
    expect(row.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    history.dispose();
    await catalog.close();
  });
}
