import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/ripple_icon.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/clip_workspace.dart';
import 'package:pam_punk_studio/src/gallery/clip_tag_filter_bar.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/library_section.dart';
import 'package:pam_punk_studio/src/gallery/library_sidebar.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

void main() {
  testWidgets('filters align with the grid and scroll away with the clips', (
    tester,
  ) async {
    final selection = ValueNotifier<String?>(null);
    addTearDown(selection.dispose);
    await _showGallery(tester, extra: 30, selection: selection);
    await _search(tester, 'untag');
    final scroll = find.byType(CustomScrollView);
    final filters = find.byType(ClipTagFilterBar);
    final filterContent = find
        .descendant(of: filters, matching: find.byType(Column))
        .first;
    final clear = find.descendant(
      of: filters,
      matching: find.byType(CustomButton),
    );
    final search = find.descendant(
      of: filters,
      matching: find.byType(RippleIcon),
    );
    Finder card(int i) => find.byKey(ValueKey('D:\\Videos\\Other $i.mp4'));
    final controller = tester.widget<CustomScrollView>(scroll).controller!;
    expect(find.descendant(of: scroll, matching: filters), findsOneWidget);

    for (final (width, rightmost) in [(300.0, 29), (1250.0, 27)]) {
      tester.view.physicalSize = Size(width, 740);
      await tester.pumpAndSettle();
      final bar = tester.getRect(filters);
      final first = tester.getTopLeft(card(29));
      final right = tester.getTopRight(card(rightmost)).dx;
      expect(tester.getTopLeft(search).dx, closeTo(first.dx, .01));
      if (width == 300) {
        expect(clear, findsNothing);
      } else {
        expect(tester.getTopRight(clear).dx, closeTo(right, .01));
      }
      expect(
        first.dy - tester.getBottomLeft(filterContent).dy,
        closeTo(12, .01),
      );
      expect(
        tester.getTopLeft(find.text('Untagged')).dx,
        tester.getTopLeft(find.text('30 clips')).dx,
      );
      controller.jumpTo(24);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(filters).dy, closeTo(bar.top - 24, .01));
      expect(tester.getTopLeft(card(29)).dy, closeTo(first.dy - 24, .01));
      controller.jumpTo(120);
      await tester.pumpAndSettle();
      expect(filters.hitTestable(), findsNothing);
      expect(clear.hitTestable(), findsNothing);
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.getRect(filters), bar);
      expect(search.hitTestable(), findsOneWidget);
    }
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(card(0));
    await tester.pumpAndSettle();
    expect(find.text('Search'), findsOneWidget);
    expect(
      tester.getTopLeft(card(0)).dy,
      greaterThanOrEqualTo(tester.getTopLeft(scroll).dy),
    );
    expect(card(0).hitTestable(), findsOneWidget);
    expect(clear, findsNothing);
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(card(29)).dy - tester.getBottomLeft(filterContent).dy,
      closeTo(12, .01),
    );
    await tester.tap(find.text('Untagged'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(filters, findsNothing);
    selection.value = null;
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Back restores a scrolled search in a narrow window', (
    tester,
  ) async {
    final selection = ValueNotifier<String?>(null);
    addTearDown(selection.dispose);
    await _showGallery(tester, extra: 30, selection: selection);
    tester.view.physicalSize = const Size(760, 740);
    await tester.pumpAndSettle();
    await _search(tester, 'untag');
    final results = find.byType(CustomScrollView);
    final scroll = tester.widget<CustomScrollView>(results).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final offset = scroll.offset;
    expect(offset, greaterThan(0));
    const path = r'D:\Videos\Other 0.mp4';
    final card = find.byKey(const ValueKey(path));
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(selection.value, path);
    expect(results, findsNothing);
    selection.value = null;
    await tester.pumpAndSettle();
    expect(find.text('Search'), findsOneWidget);
    expect(scroll.offset, closeTo(offset, .01));
    expect(card.hitTestable(), findsOneWidget);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Untagged'), findsOneWidget);
    expect(find.text('30 clips'), findsOneWidget);
  });

  testWidgets(
    'Search spans the whole library and restores its originating section',
    (tester) async {
      final selection = ValueNotifier<String?>(null);
      addTearDown(selection.dispose);
      await _showGallery(tester, selection: selection);
      final sidebar = find.byType(LibrarySidebar);
      LibrarySection selected() =>
          tester.widget<LibrarySidebar>(sidebar).selected;
      await tester.tap(
        find.descendant(of: sidebar, matching: find.text('Rated')),
      );
      await tester.pumpAndSettle();
      expect(selected(), LibrarySection.rated);
      expect(find.text(_duo.name), findsNothing);
      await _search(tester, 'duo');
      expect(selected(), LibrarySection.search);
      expect(find.text('Search'), findsOneWidget);
      expect(
        find.descendant(of: sidebar, matching: find.text('Search')),
        findsNothing,
      );
      expect(find.text(_duo.name), findsOneWidget);
      expect(find.text(_both.name), findsOneWidget);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(selected(), LibrarySection.rated);
      expect(find.text(_duo.name), findsNothing);
      await _search(tester, 'duo');
      await tester.tap(
        find.descendant(of: sidebar, matching: find.text('Sources')),
      );
      await tester.pumpAndSettle();
      expect(selected(), LibrarySection.sources);
      expect(find.byType(ClipTagFilterBar), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Untagged finds every recording in an unannotated library', (
    tester,
  ) async {
    final tags = await _showGallery(tester, annotated: false);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.text('Untagged'), findsOneWidget);
    expect(find.text('3 clips'), findsOneWidget);
    await tester.tap(find.text('Untagged'));
    await tester.pumpAndSettle();
    expect(find.text('3 clips'), findsOneWidget);
    expect(find.text('Games'), findsNothing);
    expect(find.text('Both.mp4'), findsOneWidget);
    expect(find.text('Duo.mp4'), findsOneWidget);
    expect(find.text('Solo.mp4'), findsOneWidget);
    expect(tags.value, isEmpty);
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.text('Games'), findsOneWidget);
    expect(find.text('Clear all'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a single tag uses the section heading and opens the picker', (
    tester,
  ) async {
    await _showGallery(tester);
    final rated = find.text('Rated clips');
    final titleX = tester.getTopLeft(rated).dx;
    final countX = tester.getTopLeft(find.text('1 video').first).dx;
    await _search(tester, 'duo');
    final header = find.byType(ClipTagFilterBar);
    final title = find.descendant(of: header, matching: find.text('Duo'));
    expect(tester.getTopLeft(title).dx, closeTo(titleX, .01));
    expect(tester.getTopLeft(find.text('2 clips')).dx, closeTo(countX, .01));
    expect(
      tester.getCenter(title).dy,
      lessThan(tester.getCenter(find.text('2 clips')).dy),
    );
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.text('Frequently used'), findsOneWidget);
    await tester.tap(find.text('Untagged'));
    await tester.pumpAndSettle();
    expect(find.text('No untagged clips'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Untagged replaces a tag selection and updates as clips are tagged',
    (tester) async {
      final selection = ValueNotifier<String?>(null);
      addTearDown(selection.dispose);
      final tags = await _showGallery(tester, selection: selection, extra: 1);
      final untagged = _clip('Videos', 'Other 0.mp4', 1);
      tags.value = {...tags.value}..remove(_key(_both));
      await tester.pumpAndSettle();

      await _search(tester, 'duo');
      await _search(tester, 'untag');
      expect(find.text('Untagged'), findsOneWidget);
      expect(find.text('2 clips'), findsOneWidget);
      expect(find.text('Match all'), findsNothing);
      expect(find.text('Duo.mp4'), findsNothing);
      expect(find.text(_both.name), findsOneWidget);
      expect(find.text(untagged.name), findsOneWidget);
      await tester.tap(find.byKey(ValueKey(_both.path)));
      await tester.pumpAndSettle();
      expect(selection.value, _both.path);
      expect(find.text('Search'), findsOneWidget);

      tags.value = {
        ...tags.value,
        _key(_both): ['Reviewed'],
      };
      await tester.pumpAndSettle();
      expect(find.text(_both.name), findsNothing);
      expect(find.text('1 clip'), findsOneWidget);
      expect(selection.value, _both.path);
      tags.value = {
        ...tags.value,
        _key(untagged): ['Reviewed'],
      };
      await tester.pumpAndSettle();
      expect(find.text('No untagged clips'), findsOneWidget);
      expect(find.text('Match any'), findsNothing);
      await _search(tester, 'reviewed');
      expect(find.text('Untagged'), findsNothing);
      expect(find.text('2 clips'), findsOneWidget);
      expect(find.text(_both.name), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Ctrl+F searches available clips once across folders and ratings',
    (tester) async {
      final tags = await _showGallery(tester);
      await tester.tap(find.bySemanticsLabel('Expand section'));
      await tester.pumpAndSettle();
      expect(find.text('Both.mp4'), findsNWidgets(2));

      await _search(tester, 'duo');
      expect(find.text('2 clips'), findsOneWidget);
      expect(find.text('Both.mp4'), findsOneWidget);
      expect(find.text('Duo.mp4'), findsOneWidget);
      expect(find.text('Solo.mp4'), findsNothing);
      expect(find.text('Rated clips'), findsNothing);
      expect(find.textContaining('Games · '), findsOneWidget);
      expect(find.text('Match all'), findsNothing);

      await _search(tester, 'clut');
      expect(find.text('1 clip'), findsOneWidget);
      expect(find.text('Both.mp4'), findsOneWidget);
      expect(find.text('Solo.mp4'), findsNothing);
      await tester.tap(find.text('Match any'));
      await tester.pumpAndSettle();
      expect(find.text('3 clips'), findsOneWidget);
      expect(find.text('Both.mp4'), findsOneWidget);
      expect(find.text('Solo.mp4'), findsOneWidget);

      await tester.tap(find.text('Match all'));
      await tester.pumpAndSettle();
      tags.value = {
        ...tags.value,
        _key(_both): ['Duo'],
      };
      await tester.pumpAndSettle();
      expect(find.text('No clips match the selected tags'), findsOneWidget);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(find.text('Rated clips'), findsOneWidget);
      expect(find.text('Both.mp4'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Ctrl+F closes the match menu before opening tag search', (
    tester,
  ) async {
    await _showGallery(tester);
    tester.view.physicalSize = const Size(300, 740);
    await tester.pumpAndSettle();
    await _search(tester, 'duo');
    await _search(tester, 'clutch');
    await tester.tap(find.text('Match all'));
    await tester.pumpAndSettle();
    expect(find.text('Match any'), findsOneWidget);

    await _openSearch(tester);
    expect(find.text('Match any'), findsNothing);
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.byType(ClipTagFilterBar), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a compact search preserves active filters and the unfiltered scroll position',
    (tester) async {
      await _showGallery(tester, extra: 24);
      final scroll = find.byType(CustomScrollView);
      await tester.drag(scroll, const Offset(0, -375));
      await tester.pumpAndSettle();
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      final position = controller.offset;
      expect(position, greaterThan(0));
      await _search(tester, 'duo');
      expect(controller.offset, 0);
      tester.view.physicalSize = const Size(300, 740);
      await tester.pumpAndSettle();
      expect(find.text('2 clips'), findsOneWidget);
      await _search(tester, 'clutch');
      expect(find.text('1 clip'), findsOneWidget);
      expect(find.text('Both.mp4'), findsOneWidget);
      expect(find.text('Duo, Clutch'), findsOneWidget);
      expect(find.text('Clear all'), findsNothing);
      expect(find.text('Match any'), findsNothing);
      await tester.tap(find.text('Match all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Match any'));
      await tester.pumpAndSettle();
      expect(find.text('3 clips'), findsOneWidget);
      expect(find.text('Match all'), findsNothing);
      tester.view.physicalSize = const Size(1250, 960);
      await tester.pumpAndSettle();
      expect(find.text('Duo, Clutch'), findsOneWidget);
      expect(find.text('Match all'), findsOneWidget);
      expect(find.text('Match any'), findsOneWidget);
      expect(find.text('3 clips'), findsOneWidget);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(position, .01));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'missing files leave the results and their collapsed section stays closed',
    (tester) async {
      CatalogClip missingClip(GameplayRecordingClip clip) => (
        id: clip.modified.day,
        key: _key(clip),
        path: clip.path,
        rating: null,
        tags: const ['Duo'],
        createdAtUs: null,
        recycledAt: null,
      );
      final missing = ValueNotifier([
        missingClip(_clip('Gone', 'Lost.mp4', 7)),
      ]);
      addTearDown(missing.dispose);
      await _showGallery(tester, missing: missing);
      await tester.tap(find.bySemanticsLabel('Collapse section').first);
      await tester.pumpAndSettle();
      expect(find.text('Lost.mp4'), findsNothing);
      await _search(tester, 'duo');
      expect(find.text('2 clips'), findsOneWidget);
      missing.value = [...missing.value, missingClip(_duo)];
      await tester.pumpAndSettle();
      expect(find.text('1 clip'), findsOneWidget);
      expect(find.text('Duo.mp4'), findsNothing);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(find.text('Missing clips'), findsOneWidget);
      expect(find.text('Lost.mp4'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'clearing a filter in the editor reveals the selection and preserves the home offset',
    (tester) async {
      final selection = ValueNotifier<String?>(null);
      addTearDown(selection.dispose);
      final tags = await _showGallery(tester, extra: 24, selection: selection);
      final last = _clip('Videos', 'Other 23.mp4', 24);
      tags.value = {
        ...tags.value,
        _key(last): ['Favorite'],
      };
      await tester.pumpAndSettle();
      final scroll = find.byType(CustomScrollView);
      await tester.drag(scroll, const Offset(0, -350));
      await tester.pumpAndSettle();
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      final home = controller.offset;
      await _search(tester, 'favorite');
      final card = find.byKey(ValueKey(last.path));
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(selection.value, last.path);
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('1 clip'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(ClipTagFilterBar),
          matching: find.text('Favorite'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(card.hitTestable(), findsOneWidget);
      selection.value = null;
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(home, .01));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _openSearch(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
  expect(find.text('Frequently used'), findsOneWidget);
}

Future<void> _search(WidgetTester tester, String query) async {
  await _openSearch(tester);
  await tester.enterText(find.byType(TextField), query);
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

GameplayRecordingClip _clip(String folder, String name, int day) => (
  name: name,
  path: 'D:\\$folder\\$name',
  game: '',
  created: DateTime(2026, 10, day),
  modified: DateTime(2026, 10, day),
  size: 123,
);

final _both = _clip('Games', 'Both.mp4', 1);
final _solo = _clip('Games', 'Solo.mp4', 2);
final _duo = _clip('Videos', 'Duo.mp4', 3);

ClipFileKey _key(GameplayRecordingClip c) =>
    clipFileKey(c.path, c.size, c.modified);

Future<ValueNotifier<Map<ClipFileKey, List<String>>>> _showGallery(
  WidgetTester tester, {
  int extra = 0,
  bool annotated = true,
  ValueNotifier<String?>? selection,
  ValueNotifier<List<CatalogClip>>? missing,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1250, 960);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = _GalleryController()
    ..value = GameplayRecordingScan(
      folders: [
        GameplayRecordingFolder(
          path: r'D:\Games',
          kinds: const [GameplayRecordingSourceKind.custom],
          clips: [_solo, _both],
        ),
        GameplayRecordingFolder(
          path: r'D:\Videos',
          kinds: const [GameplayRecordingSourceKind.custom],
          clips: [
            _duo,
            for (var i = 0; i < extra; i++)
              _clip('Videos', 'Other $i.mp4', i + 1),
          ],
        ),
      ],
      hasUnreadableFolders: false,
    );
  final ratings = ValueNotifier(<ClipFileKey, int>{
    if (annotated) _key(_both): 8,
  });
  final tags = ValueNotifier(<ClipFileKey, List<String>>{
    if (annotated) ...{
      _key(_both): ['Duo', 'Clutch'],
      _key(_duo): ['duo'],
      _key(_solo): ['Clutch', 'Solo'],
      _key(_clip('Missing', 'Offline.mp4', 2)): ['Duo', 'Clutch'],
    },
  });
  addTearDown(controller.dispose);
  addTearDown(tags.dispose);
  addTearDown(ratings.dispose);
  final gallery = HighlightsGallery(
    controller: controller,
    missingClips: missing,
    tags: tags,
    ratings: ratings,
    onOpen: (path) => selection?.value = path,
    selection: selection,
    onPickVideo: () {},
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Focus(
          autofocus: true,
          child: selection == null
              ? gallery
              : ValueListenableBuilder<String?>(
                  valueListenable: selection,
                  builder: (context, path, _) => ClipWorkspace(
                    gallery: gallery,
                    editorBuilder: path == null
                        ? null
                        : (_) => const SizedBox.expand(),
                  ),
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tags;
}

class _GalleryController extends HighlightsGalleryController {
  _GalleryController() : super(library: RecordingLibrary());
  @override
  void start() {}
}
