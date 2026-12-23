import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/gallery/library_history.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_files.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  late Directory folder;
  late ClipRatingStore catalog;
  late DateTime now;

  ClipRatingStore openCatalog() {
    final store = ClipRatingStore(
      databasePath: File.fromUri(folder.uri.resolve('catalog.sqlite')).path,
    );
    addTearDown(store.close);
    return store;
  }

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('pam-punk-cleanup-');
    addTearDown(() => folder.delete(recursive: true));
    catalog = openCatalog();
    now = DateTime.utc(2026, 1, 1);
  });

  Future<ClipRatingSource> view(String name) async {
    final file = await File.fromUri(folder.uri.resolve(name))
        .writeAsBytes([1, 2, 3]);
    final source = await ClipRatingSource.fromVideo(
      VideoInfo(
        path: file.path,
        duration: const Duration(seconds: 5),
        hasAudio: false,
      ),
    );
    await catalog.markViewed(source);
    return source;
  }

  Future<Set<ClipFileKey>> checkAfter(
    int days, {
    Set<ClipFileKey> found = const {},
  }) async {
    now = now.add(Duration(days: days));
    final snapshot = await catalog.loadSnapshot();
    await catalog.cleanUpHistory(snapshot, found, now);
    return found.where((key) => catalog.wasViewed(key)!).toSet();
  }

  test('the history scan returns every viewed gallery version including protected clips', () async {
    final viewed = await view('viewed.mp4');
    final rated = await view('rated.mp4');
    final tagged = await view('tagged.mp4');
    final edited = await view('edited.mp4');
    await view('outside.mp4');
    await catalog.toggleRating(rated, 5);
    await catalog.saveTags(tagged, ['Keep']);
    final projects = CaptionStore(database: catalog.database);
    await projects.writeProject(
      edited.fileKey,
      CaptionProject(layers: const [], sourceMuted: true),
    );
    final otherVersion = clipFileKey(viewed.path, 10, viewed.modifiedAt);
    await projects.writeProject(otherVersion, CaptionProject(layers: const []));
    final known = {
      viewed.fileKey,
      rated.fileKey,
      tagged.fileKey,
      edited.fileKey,
    };
    final result = await checkAfter(0, found: {...known, otherVersion});
    expect(result, known);
  });

  test(
    'a scan confirms restorations and other paths are checked separately',
    () async {
      final restored = await view('restored.mp4');
      final outside = await view('outside.mp4');
      final removed = await view('removed.mp4');
      final keys = [restored.fileKey, outside.fileKey, removed.fileKey];
      await File(restored.path).delete();
      await File(removed.path).delete();
      await checkAfter(0);

      // The restored recording was present in the scan but moved again
      // before cleanup. That observation still cancels the old deadline.
      await checkAfter(30, found: {restored.fileKey});
      expect(await catalog.readViewed(keys), {
        restored.fileKey,
        outside.fileKey,
      });
      await checkAfter(1);
      expect(await catalog.readViewed(keys), {
        restored.fileKey,
        outside.fileKey,
      });
      await checkAfter(30);
      expect(await catalog.readViewed(keys), {outside.fileKey});
    },
  );

  test('external deletion expires after 30 days of observed absence', () async {
    final clip = await view('gone.mp4');
    final present = await view('kept.mp4');
    final keys = [clip.fileKey, present.fileKey];
    await File(clip.path).delete();
    await checkAfter(0);
    await catalog.close();
    catalog = openCatalog();
    await checkAfter(29);
    expect(await catalog.readViewed(keys), keys.toSet());
    await checkAfter(1);
    expect(await catalog.readViewed(keys), {present.fileKey});
    expect(await File(present.path).exists(), isTrue);
  });

  test('a scan cannot undo a more recent move to the Recycle Bin', () async {
    final clip = await view('recycled-during-scan.mp4');
    now = DateTime.now().subtract(const Duration(minutes: 1));
    await File(clip.path).delete();
    await catalog.markRecycled(clip.fileKey);
    await checkAfter(0, found: {clip.fileKey});

    await checkAfter(31);
    expect(await catalog.readViewed([clip.fileKey]), isEmpty);
  });

  test(
    'a rating, tag or project without layers protects viewed history',
    () async {
      final rated = await view('rated.mp4');
      final tagged = await view('tagged.mp4');
      final edited = await view('edited.mp4');
      final clips = [rated, tagged, edited];
      for (final clip in clips) {
        await File(clip.path).delete();
      }
      await checkAfter(0);
      final otherWindow = openCatalog();
      await otherWindow.toggleRating(rated, 4);
      await otherWindow.saveTags(tagged, ['Keep']);
      await CaptionStore(database: otherWindow.database).writeProject(
        edited.fileKey,
        CaptionProject(layers: const [], start: const Duration(seconds: 1)),
      );
      await checkAfter(30);
      final keys = clips.map((clip) => clip.fileKey).toList();
      expect(await catalog.readViewed(keys), keys.toSet());
      expect((await catalog.readMetadata(rated)).rating, 4);
      expect((await catalog.readMetadata(tagged)).tags, ['Keep']);
    },
  );

  test('in-app removal counts from the move to the Recycle Bin', () async {
    final clip = await view('recycled.mp4');
    final tagged = await view('tagged.mp4');
    await catalog.saveTags(tagged, ['Keep']);
    for (final source in [clip, tagged]) {
      await File(source.path).delete();
      await catalog.markRecycled(source.fileKey);
    }
    now = DateTime.now();
    final keys = [clip.fileKey, tagged.fileKey];
    await checkAfter(29);
    expect(await catalog.readViewed(keys), keys.toSet());
    await checkAfter(1);
    expect(await catalog.readViewed(keys), {tagged.fileKey});
    expect(catalog.annotatedClips.value.single.recycledAt, isNotNull);
  });

  test(
    'restored recordings get a fresh 30 days after another deletion',
    () async {
      final external = await view('external.mp4');
      final recycled = await view('recycled.mp4');
      final keys = [external.fileKey, recycled.fileKey];
      final moved = await File(external.path).rename('${external.path}.old');
      final bin = await File(recycled.path).rename('${recycled.path}.old');
      await catalog.markRecycled(recycled.fileKey);
      now = DateTime.now();
      await checkAfter(0);
      await moved.rename(external.path);
      await bin.rename(recycled.path);
      await checkAfter(31);
      expect(await catalog.readViewed(keys), keys.toSet());

      await File(external.path).delete();
      await File(recycled.path).delete();
      await checkAfter(1);
      expect(await catalog.readViewed(keys), keys.toSet());
      await checkAfter(30);
      expect(await catalog.readViewed(keys), isEmpty);
    },
  );

  test('a second launch on the same day detects a new deletion', () async {
    final clip = await view('between-launches.mp4');
    await checkAfter(0);
    await File(clip.path).delete();
    await catalog.close();
    catalog = openCatalog();
    now = now.add(const Duration(hours: 2));
    await checkAfter(0);
    await checkAfter(29);
    expect(await catalog.readViewed([clip.fileKey]), {clip.fileKey});
    await checkAfter(1);
    expect(await catalog.readViewed([clip.fileKey]), isEmpty);
  });

  test(
    'opening a restored clip between checks cancels the old deadline',
    () async {
      final clip = await view('opened.mp4');
      final file = File(clip.path);
      final saved = await file.rename('${file.path}.old');
      await checkAfter(0);
      await saved.rename(file.path);
      final history = LibraryHistory(catalog: catalog, exportDirectory: folder);
      addTearDown(history.dispose);
      await history.loadViewed([clip.fileKey]);
      await history.markViewed(clip);
      await file.delete();
      await checkAfter(30);
      expect(await catalog.readViewed([clip.fileKey]), {clip.fileKey});
    },
  );

  test('a late tag reveals external deletions in Missing clips only', () async {
    final external = await view('external.mp4');
    final recycled = await view('recycled.mp4');
    await File(external.path).delete();
    await File(recycled.path).delete();
    await catalog.markRecycled(recycled.fileKey);
    now = DateTime.now();
    await checkAfter(0);

    final otherWindow = openCatalog();
    await otherWindow.saveTags(external, ['Keep']);
    await otherWindow.saveTags(recycled, ['Keep']);
    await checkAfter(31);
    final reopened = openCatalog();
    await reopened.ensureOpen();
    final annotated = reopened.annotatedClips.value;
    expect(annotated, hasLength(2));
    final result = await checkMissingClipFiles(annotated);
    expect(result.missing.single.key, external.fileKey);
  });

  test(
    'an offline drive does not expire recycled or externally absent history',
    () async {
      ClipRatingSource offline(String name) => ClipRatingSource(
        video: VideoInfo(
          path: 'Z:\\Clips\\$name.mp4',
          duration: const Duration(seconds: 5),
          hasAudio: false,
        ),
        sizeBytes: 3,
        modifiedAt: now,
        createdAt: now,
      );
      final first = offline('first');
      final second = offline('second');
      await catalog.markViewed(first);
      await catalog.markViewed(second);
      await catalog.markRecycled(second.fileKey);
      now = DateTime.now();
      await checkAfter(0);
      await checkAfter(31);
      final keys = [first.fileKey, second.fileKey];
      expect(await catalog.readViewed(keys), keys.toSet());
    },
    skip: !Platform.isWindows || Directory(r'Z:\').existsSync(),
  );

  test('cleanup preserves the replacement version at the same path', () async {
    final old = await view('version.mp4');
    await File(old.path).writeAsBytes([4, 5, 6, 7]);
    final replacement = await ClipRatingSource.fromVideo(old.video);
    await catalog.markViewed(replacement);
    await checkAfter(0, found: {replacement.fileKey});
    await checkAfter(30, found: {replacement.fileKey});
    expect(await catalog.readViewed([old.fileKey, replacement.fileKey]), {
      replacement.fileKey,
    });
  });

  test(
    'cleanup rechecks ratings, tags and projects added after the snapshot',
    () async {
      final rated = await view('rated.mp4');
      final tagged = await view('tagged.mp4');
      final edited = await view('edited.mp4');
      final expired = await view('expired.mp4');
      for (final clip in [rated, tagged, edited, expired]) {
        await File(clip.path).delete();
      }
      await checkAfter(0);
      final snapshot = await catalog.loadSnapshot();
      final other = openCatalog();
      await other.toggleRating(rated, 9);
      await other.saveTags(tagged, ['Keep']);
      await CaptionStore(database: other.database).writeProject(
        edited.fileKey,
        CaptionProject(layers: const [], sourceMuted: true),
      );
      await catalog.cleanUpHistory(
        snapshot,
        {},
        now.add(const Duration(days: 30)),
      );
      final protected = {rated.fileKey, tagged.fileKey, edited.fileKey};
      final all = [...protected, expired.fileKey];
      expect(await other.readViewed(all), protected);
      expect(
        all.where((key) => catalog.wasViewed(key)!),
        unorderedEquals(protected),
      );
    },
  );

  test(
    'cleanup keeps the viewed index in sync with committed deletions',
    () async {
      final first = await view('first.mp4');
      final removed = [
        for (var i = 0; i < 130; i++) await view('removed-$i.mp4'),
      ];
      for (final clip in removed) {
        await File(clip.path).delete();
      }
      final last = await view('last.mp4');
      final found = {first.fileKey, last.fileKey};
      await checkAfter(0, found: found);
      expect(await checkAfter(30, found: found), found);
      final keys = removed.map((clip) => clip.fileKey).toList();
      expect(await catalog.readViewed(keys), isEmpty);
      expect(keys.map(catalog.wasViewed), everyElement(isFalse));
    },
  );
}
