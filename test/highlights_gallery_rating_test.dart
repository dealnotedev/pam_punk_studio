import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/gallery/clip_rating_badge.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('covers follow ratings and tags for the current file version', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(396, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const folderPath = r'D:\Recordings\OBS';
    const clipName = 'Recording.mp4';
    const clipPath = '$folderPath\\$clipName';
    const currentTag = 'Main objective';
    const secondTag = 'Late extraction';
    const size = 200;
    final modified = DateTime(2026, 1, 2, 17, 5);
    final key = clipFileKey(clipPath, size, modified);
    final oldSize = clipFileKey(clipPath, size - 1, modified);
    final oldDate = clipFileKey(
      clipPath,
      size,
      modified.subtract(const Duration(minutes: 1)),
    );

    GameplayRecordingScan scan(DateTime date) => GameplayRecordingScan(
      folders: [
        GameplayRecordingFolder(
          path: folderPath,
          kinds: const [GameplayRecordingSourceKind.obs],
          clips: [
            (
              path: clipPath,
              name: clipName,
              game: '',
              created: date,
              modified: date,
              size: size,
            ),
          ],
        ),
      ],
      hasUnreadableFolders: false,
    );

    final controller = _StaticGalleryController()..value = scan(modified);
    final ratings = ValueNotifier<Map<ClipFileKey, int>>({
      oldSize: 4,
      oldDate: 6,
    });
    final tags = ValueNotifier<Map<ClipFileKey, List<String>>>({
      oldSize: ['Previous size'],
      oldDate: ['Previous date'],
    });
    addTearDown(controller.dispose);
    addTearDown(ratings.dispose);
    addTearDown(tags.dispose);
    final opened = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: HighlightsGallery(
            controller: controller,
            onOpen: opened.add,
            ratings: ratings,
            tags: tags,
          ),
        ),
      ),
    );

    final badge = find.byType(ClipRatingBadge);
    expect(badge, findsNothing);
    expect(find.text('Previous size'), findsNothing);
    expect(find.text('Previous date'), findsNothing);

    ratings.value = {...ratings.value, key: 7};
    tags.value = {
      ...tags.value,
      key: [currentTag],
    };
    await tester.pump();
    expect(
      find.descendant(of: badge, matching: find.text('7')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'\bRated 7 out of 10\b')),
      findsOneWidget,
    );

    final cover = find.ancestor(
      of: findPunkGlyph(PunkGlyph.movie),
      matching: find.descendant(
        of: find.byKey(const ValueKey(clipPath)),
        matching: find.byType(ColoredBox),
      ),
    );
    final coverBounds = tester.getRect(cover);
    final badgeBounds = tester.getRect(badge);
    expect(badgeBounds.left, greaterThan(coverBounds.center.dx));
    expect(badgeBounds.top, greaterThanOrEqualTo(coverBounds.top));
    expect(badgeBounds.right, lessThanOrEqualTo(coverBounds.right));
    expect(badgeBounds.bottom, lessThan(coverBounds.center.dy));

    final tag = find.text(currentTag);
    final singleTagBounds = tester.getRect(tag);
    expect(singleTagBounds.left, greaterThanOrEqualTo(coverBounds.left));
    expect(singleTagBounds.left, lessThan(coverBounds.center.dx));
    expect(singleTagBounds.top, greaterThan(coverBounds.center.dy));
    expect(singleTagBounds.bottom, lessThanOrEqualTo(coverBounds.bottom));

    tags.value = {
      ...tags.value,
      key: [currentTag, secondTag],
    };
    await tester.pump();

    final addedTagBounds = tester.getRect(find.text(secondTag));
    final wrappedTagBounds = tester.getRect(tag);
    expect(addedTagBounds.left, closeTo(wrappedTagBounds.left, 0.01));
    expect(addedTagBounds.bottom, lessThan(wrappedTagBounds.top));
    expect(wrappedTagBounds.bottom, closeTo(singleTagBounds.bottom, 0.01));

    await tester.tapAt(badgeBounds.center);
    expect(opened, [clipPath]);

    ratings.value = {key: 10};
    await tester.pump();
    expect(
      find.descendant(of: badge, matching: find.text('10')),
      findsOneWidget,
    );
    expect(find.descendant(of: badge, matching: find.text('7')), findsNothing);

    ratings.value = {};
    tags.value = {
      oldSize: ['Previous size'],
      oldDate: ['Previous date'],
    };
    await tester.pump();
    expect(badge, findsNothing);
    expect(tag, findsNothing);
    expect(find.text(secondTag), findsNothing);

    ratings.value = {key: 7};
    tags.value = {
      key: [currentTag],
    };
    await tester.pump();
    expect(badge, findsOneWidget);
    expect(tag, findsOneWidget);
    controller.value = scan(modified.add(const Duration(minutes: 1)));
    await tester.pump();
    expect(find.text(clipName), findsOneWidget);
    expect(badge, findsNothing);
    expect(tag, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _StaticGalleryController extends HighlightsGalleryController {
  _StaticGalleryController() : super(library: RecordingLibrary());

  @override
  void start() {}
}
