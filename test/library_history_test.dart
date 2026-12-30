import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/library_history.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  late Directory root;
  late Directory exports;
  late String databasePath;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pam-punk-history-');
    addTearDown(() => root.delete(recursive: true));
    exports = Directory.fromUri(root.uri.resolve('exports/'));
    databasePath = File.fromUri(root.uri.resolve('catalog.sqlite')).path;
  });

  ClipRatingStore openCatalog() {
    final catalog = ClipRatingStore(databasePath: databasePath);
    addTearDown(catalog.close);
    return catalog;
  }

  LibraryHistory openHistory(ClipRatingStore catalog) {
    final history = LibraryHistory(catalog: catalog, exportDirectory: exports);
    addTearDown(history.dispose);
    return history;
  }

  ClipRatingSource source(String name) => ClipRatingSource(
    video: VideoInfo(
      path: File.fromUri(root.uri.resolve(name)).path,
      duration: const Duration(seconds: 30),
      hasAudio: true,
    ),
    sizeBytes: 50,
    modifiedAt: DateTime(2026, 3, 25),
    createdAt: DateTime(2026, 3, 25),
  );

  test(
    'the first gallery and later folder scans use the in-memory catalog',
    () async {
      final catalog = _CountingCatalog(databasePath);
      addTearDown(catalog.close);
      final history = openHistory(catalog);
      final viewed = source('viewed.mp4');
      final unseen = source('new.mp4');
      for (final clip in [viewed, unseen]) {
        await File(clip.path).writeAsBytes(List.filled(clip.sizeBytes, 1));
        await File(clip.path).setLastModified(clip.modifiedAt);
      }
      await catalog.markViewed(viewed);
      final controller = HighlightsGalleryController(
        library: RecordingLibrary(
          initialFolder: root.path,
          now: () => DateTime(2026, 4, 1),
        ),
        loadInitialHistory: history.loadInitial,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final clips = controller.value!.folders.single.clips;
      final keys = clips.map((clip) => clip.fileKey).toList();
      expect(keys, unorderedEquals([viewed.fileKey, unseen.fileKey]));
      expect(keys.where(history.isUnseen), [unseen.fileKey]);
      await history.loadViewed(keys);
      expect(catalog.lookups, isEmpty);

      final replacement = clipFileKey(viewed.path, 100, viewed.modifiedAt);
      await history.loadViewed([replacement, unseen.fileKey]);
      expect(catalog.lookups, isEmpty);
      expect(history.isUnseen(replacement), isTrue);
    },
  );

  test('one snapshot supplies ratings, ordered tags, projects and files outside the gallery', () async {
    final saved = openCatalog();
    final clip = source('outside.mp4');
    await saved.toggleRating(clip, 7);
    await saved.saveTags(clip, ['Beta', 'Alpha']);
    await CaptionStore(database: saved.database).writeProject(
      clip.fileKey,
      CaptionProject(layers: const [], sourceMuted: true),
    );
    await saved.close();

    final catalog = _CountingCatalog(databasePath);
    addTearDown(catalog.close);
    final projects = CaptionStore(database: catalog.database);
    final history = LibraryHistory(
      catalog: catalog,
      exportDirectory: exports,
      applyProjects: projects.applySnapshot,
    );
    addTearDown(history.dispose);
    await history.loadInitial({}, DateTime.utc(2026, 4, 1));
    expect(catalog.ratings.value, {clip.fileKey: 7});
    expect(catalog.tags.value[clip.fileKey], ['Beta', 'Alpha']);
    expect(projects.projects.value, isEmpty);
    await history.loadViewed([clip.fileKey]);
    expect(history.isUnseen(clip.fileKey), isFalse);
    expect(catalog.lookups, isEmpty);
  });

  test(
    'opening a recording during the first scan overrides its pending status',
    () async {
      final catalog = _CountingCatalog(databasePath);
      addTearDown(catalog.close);
      final history = openHistory(catalog);
      final opened = source('opened.mp4');
      final added = source('added.mp4');
      final keys = {opened.fileKey, added.fileKey};
      final initial = history.loadInitial(keys, DateTime.utc(2026, 4, 1));
      expect(keys.where(history.isUnseen), isEmpty);
      await history.markViewed(opened);
      await initial;
      await history.loadViewed(keys);
      expect(keys.where(history.isUnseen), [added.fileKey]);
      expect(catalog.lookups, isEmpty);
    },
  );

  test(
    'local edits, unused tags and relinks update the catalog in memory',
    () async {
      final catalog = _CountingCatalog(databasePath);
      addTearDown(catalog.close);
      final history = openHistory(catalog);
      final original = source('original.mp4');
      final replacement = source('relinked.mp4');
      final keys = {original.fileKey, replacement.fileKey};
      await history.loadInitial(keys, DateTime.utc(2026, 4, 1));
      expect(keys.where(history.isUnseen), orderedEquals(keys));
      await catalog.toggleRating(original, 8);
      await catalog.saveTags(original, ['Favorite', 'Old']);
      await catalog.saveTags(original, ['Favorite']);
      expect(await catalog.readTagSuggestions(), [
        (name: 'Favorite', usageCount: 1),
        (name: 'Old', usageCount: 0),
      ]);
      await catalog.relink(catalog.annotatedClips.value.single, replacement);
      expect(keys.where(history.isUnseen), [original.fileKey]);
      expect((await catalog.readMetadata(replacement)).rating, 8);
      expect((await catalog.readMetadata(original)).tags, isEmpty);
      await catalog.removeFromCatalog(catalog.annotatedClips.value.single);
      expect(keys.where(history.isUnseen), orderedEquals(keys));
      expect(catalog.lookups, isEmpty);
    },
  );

  test(
    'refresh sees another window and preserves an open during the read',
    () async {
      final first = openCatalog();
      final history = openHistory(first);
      final clip = source('shared.mp4');
      final local = source('local.mp4');
      await history.loadInitial({
        clip.fileKey,
        local.fileKey,
      }, DateTime.utc(2026, 4, 1));
      final other = openCatalog();
      await other.toggleRating(clip, 4);
      await other.saveTags(clip, ['Other']);
      expect((await first.readMetadata(clip)).rating, isNull);
      expect(history.isUnseen(clip.fileKey), isTrue);
      await Future.wait([history.refresh(), history.markViewed(local)]);
      expect(history.isUnseen(local.fileKey), isFalse);
      expect(history.isUnseen(clip.fileKey), isFalse);
      expect((await first.readMetadata(clip)).rating, 4);
      expect(first.tags.value[clip.fileKey], ['Other']);
    },
  );

  test(
    'a viewed file version persists without adding a rating or tag',
    () async {
      final catalog = openCatalog();
      final history = openHistory(catalog);
      final clip = source('first.mp4');
      var updates = 0;
      history.addListener(() => updates++);
      final read = history.loadViewed([clip.fileKey]);
      final write = history.markViewed(clip);
      expect(history.isUnseen(clip.fileKey), isFalse);
      await Future.wait([read, write]);
      await history.markViewed(clip);
      expect(updates, 1);
      expect(catalog.annotatedClips.value, isEmpty);
      await catalog.close();

      final reopened = openHistory(openCatalog());
      final resized = clipFileKey(clip.path, 51, clip.modifiedAt);
      final modified = clipFileKey(clip.path, 50, DateTime(2026, 3, 26));
      await reopened.loadViewed([clip.fileKey, resized, modified]);
      expect(reopened.isUnseen(clip.fileKey), isFalse);
      expect(reopened.isUnseen(resized), isTrue);
      expect(reopened.isUnseen(modified), isTrue);
    },
  );

  test(
    'adding and clearing tags in the gallery preserve New after reopening',
    () async {
      final catalog = openCatalog();
      final history = openHistory(catalog);
      final cleared = source('cleared.mp4');
      final tagged = source('tagged.mp4');
      final keys = {cleared.fileKey, tagged.fileKey};
      await history.loadInitial(keys, DateTime.utc(2026, 4, 1));
      await catalog.saveTags(cleared, ['Duo'], markViewed: false);
      await catalog.saveTags(cleared, [], markViewed: false);
      await catalog.saveTags(tagged, ['Solo'], markViewed: false);
      expect(keys.where(history.isUnseen), orderedEquals(keys));
      expect(catalog.tags.value[cleared.fileKey], isNull);
      expect(await catalog.readViewed(keys.toList()), isEmpty);
      await catalog.close();

      final reopened = openCatalog();
      final second = openHistory(reopened);
      await second.loadInitial(keys, DateTime.utc(2026, 4, 1));
      expect(keys.where(second.isUnseen), orderedEquals(keys));
      expect(reopened.tags.value[tagged.fileKey], ['Solo']);
      await second.setViewed(cleared, true);
      await second.markViewed(tagged);
      expect(keys.where(second.isUnseen), isEmpty);
      expect(await reopened.readViewed(keys.toList()), unorderedEquals(keys));
    },
  );

  test(
    'marking a clip new preserves edits, rating and tags across windows',
    () async {
      final catalog = openCatalog();
      final history = openHistory(catalog);
      final clip = source('project.mp4');
      final key = clip.fileKey;
      await history.loadInitial({key}, DateTime.utc(2026, 4, 1));
      await history.setViewed(clip, true);
      await catalog.toggleRating(clip, 9);
      await catalog.saveTags(clip, ['Duo'], markViewed: false);
      expect(history.isUnseen(key), isFalse);
      await CaptionStore(
        database: catalog.database,
      ).writeProject(key, CaptionProject(layers: const [], sourceMuted: true));
      final other = openCatalog();
      final second = openHistory(other);
      await second.loadInitial({key}, DateTime.utc(2026, 4, 1));
      expect(second.isUnseen(key), isFalse);
      await history.setViewed(clip, false);
      expect(history.isUnseen(key), isTrue);
      await second.refresh();
      expect(second.isUnseen(key), isTrue);
      expect(other.ratings.value[key], 9);
      expect(other.tags.value[key], ['Duo']);
      final project = await CaptionStore(database: other.database)
          .readProject(key);
      expect(project!.sourceMuted, isTrue);
      await second.markViewed(clip);
      await history.refresh();
      expect(history.isUnseen(key), isFalse);
    },
  );

  test(
    'failed gallery history writes report the error and leave the badge alone',
    () async {
      final catalog = openCatalog();
      final history = openHistory(catalog);
      final clip = source('unchanged.mp4');
      await history.loadViewed([clip.fileKey]);
      await catalog.close();
      await expectLater(history.setViewed(clip, true), throwsStateError);
      expect(history.isUnseen(clip.fileKey), isTrue);
    },
  );

  test('manual refresh recovers after the first snapshot read fails', () async {
    final catalog = openCatalog();
    final clip = source('recovered.mp4');
    await catalog.toggleRating(clip, 5);
    await catalog.close();
    final reopened = openCatalog();
    final history = openHistory(reopened);
    await reopened.database.use(
      (db) => db.execute('ALTER TABLE layers RENAME TO unavailable_layers'),
    );
    await expectLater(
      history.loadInitial({clip.fileKey}, DateTime.utc(2026, 4, 1)),
      throwsA(isA<Exception>()),
    );
    await history.loadViewed([clip.fileKey]);
    expect(history.isUnseen(clip.fileKey), isFalse);
    await reopened.database.use(
      (db) => db.execute('ALTER TABLE unavailable_layers RENAME TO layers'),
    );
    await history.refresh();
    expect(reopened.ratings.value[clip.fileKey], 5);
  });

  test(
    'refresh reloads the snapshot only after another connection writes',
    () async {
      final catalog = openCatalog();
      var snapshots = 0;
      final history = LibraryHistory(
        catalog: catalog,
        exportDirectory: exports,
        applyProjects: (_) => snapshots++,
      );
      addTearDown(history.dispose);
      final clip = source('changed.mp4');
      await history.loadInitial({clip.fileKey}, DateTime.utc(2026, 4, 1));
      await history.markViewed(clip);
      await history.refresh();
      expect(snapshots, 1);
      await openCatalog().saveTags(clip, ['Changed']);
      await history.refresh();
      await history.refresh();
      expect(snapshots, 2);
      expect(catalog.tags.value[clip.fileKey], ['Changed']);
    },
  );

  test(
    'a relink without annotations moves the viewed status immediately',
    () async {
      final catalog = openCatalog();
      final history = openHistory(catalog);
      final original = source('prior.mp4');
      final replacement = source('replacement.mp4');
      await catalog.markViewed(original);
      final projects = CaptionStore(database: catalog.database);
      await projects.writeProject(
        original.fileKey,
        CaptionProject(layers: const [], sourceMuted: true),
      );
      final keys = {original.fileKey, replacement.fileKey};
      await history.loadInitial(keys, DateTime.utc(2026, 4, 1));
      final snapshot = await catalog.loadSnapshot();
      await catalog.relink(
        snapshot.clips[original.fileKey]!,
        replacement,
        relinkProject: (txn) => projects.relink(
          txn,
          original.fileKey,
          replacement.fileKey,
          video: replacement.video,
        ),
      );
      expect(keys.where(history.isUnseen), [original.fileKey]);
    },
  );

  test('an open during a scan supersedes only that file without rereading the library', () async {
    final catalog = _DelayedCatalog();
    addTearDown(catalog.close);
    final history = openHistory(catalog);
    final first = source('first.mp4');
    final second = source('second.mp4');
    final read = history.loadViewed([first.fileKey, second.fileKey]);
    await history.markViewed(first);
    catalog.result.complete({});
    await read;
    expect(catalog.reads, 1);
    expect(history.isUnseen(first.fileKey), isFalse);
    expect(history.isUnseen(second.fileKey), isTrue);
    await history.refreshExports();
    expect(catalog.reads, 1);
  });

  test(
    'scans read existing clip rows without inserting unseen files',
    () async {
      final catalog = openCatalog();
      final edited = source('edited.mp4');
      final tagged = source('tagged.mp4');
      final rated = source('rated.mp4');
      final cleared = source('cleared.mp4');
      await catalog.saveTags(tagged, ['Tagged']);
      await catalog.toggleRating(rated, 8);
      await catalog.toggleRating(cleared, 3);
      await catalog.toggleRating(cleared, 3);
      await CaptionStore(database: catalog.database).writeProject(
        edited.fileKey,
        CaptionProject(layers: const [], start: const Duration(seconds: 1)),
      );
      final history = openHistory(catalog);
      final keys = [
        edited.fileKey,
        tagged.fileKey,
        rated.fileKey,
        cleared.fileKey,
      ];
      await history.loadViewed(keys);
      await history.refresh();
      expect(keys.where(history.isUnseen), [edited.fileKey]);
      expect(
        await catalog.database.use((db) => db.query('clips')),
        hasLength(3),
      );
      await history.markViewed(edited);
      await history.refresh();
      expect(keys.where(history.isUnseen), isEmpty);
      expect(
        await catalog.database.use((db) => db.query('clips')),
        hasLength(4),
      );
    },
  );

  test(
    'batch lookups use the full version key and skip unrelated history',
    () async {
      final catalog = openCatalog();
      final keys = List.generate(1200, (i) => source('clip-$i.mp4').fileKey);
      await catalog.markViewed(source('clip-0.mp4'));
      await catalog.markViewed(source('clip-1199.mp4'));
      await catalog.markViewed(source('unrelated.mp4'));
      final history = openHistory(catalog);
      var updates = 0;
      history.addListener(() => updates++);
      await history.loadViewed(keys.take(1000));
      expect(keys.take(1000).where(history.isUnseen), keys.skip(1).take(999));
      await history.loadViewed(keys);
      await history.loadViewed(keys);
      await history.refresh();
      expect(keys.where(history.isUnseen), keys.skip(1).take(1198));
      expect(updates, 2);

      final plan = await catalog.database.use(
        (db) => db.rawQuery(
          'EXPLAIN QUERY PLAN ${ClipRatingStore.viewedSql(300)}',
          [
            for (final key in keys.take(300)) ...[
              key.pathKey,
              key.sizeBytes,
              key.modifiedAtUs,
            ],
          ],
        ),
      );
      final steps = plan.map((row) => row['detail'] as String).join('\n');
      expect(
        steps,
        contains('SEARCH clips USING INDEX sqlite_autoindex_clips_'),
      );
      expect(
        steps,
        contains('path_key=? AND size_bytes=? AND modified_at_us=?'),
      );
      expect(steps, isNot(contains('SCAN clips')));
    },
  );

  test(
    'files are not marked New until the first catalog read finishes',
    () async {
      final catalog = openCatalog();
      final saved = source('saved.mp4');
      final added = source('added.mp4');
      await catalog.markViewed(saved);
      final history = openHistory(catalog);
      final read = history.loadViewed([saved.fileKey, added.fileKey]);
      expect(history.isUnseen(saved.fileKey), isFalse);
      expect(history.isUnseen(added.fileKey), isFalse);
      await read;
      expect(history.isUnseen(saved.fileKey), isFalse);
      expect(history.isUnseen(added.fileKey), isTrue);
      await history.markViewed(added);
      expect(history.isUnseen(added.fileKey), isFalse);
    },
  );

  test('refresh merges opens in different windows', () async {
    final first = openHistory(openCatalog());
    final second = openHistory(openCatalog());
    final one = source('one.mp4').fileKey;
    final two = source('two.mp4').fileKey;
    await first.loadViewed([one, two]);
    await first.markViewed(source('one.mp4'));
    await second.markViewed(source('two.mp4'));
    await first.refresh();
    expect([one, two].where(first.isUnseen), isEmpty);
  });

  test('relinks and removals update the viewed keys', () async {
    final catalog = openCatalog();
    final first = source('original.mp4');
    final next = source('replacement.mp4');
    await catalog.toggleRating(first, 8);
    final history = openHistory(catalog);
    final keys = [first.fileKey, next.fileKey];
    await history.loadViewed(keys);
    expect(keys.where(history.isUnseen), [next.fileKey]);
    await catalog.relink(catalog.annotatedClips.value.single, next);
    await catalog.pendingWrite;
    await pumpEventQueue();
    expect(keys.where(history.isUnseen), [first.fileKey]);
    await catalog.removeFromCatalog(catalog.annotatedClips.value.single);
    await catalog.pendingWrite;
    await pumpEventQueue();
    expect(keys.where(history.isUnseen), keys);
  });

  test(
    'exports show published video and audio, newest first, and follow removal',
    () async {
      final history = openHistory(openCatalog());
      await history.refresh();
      await history.loadViewed([source('clip.mp4').fileKey]);
      var historyChanges = 0;
      history.addListener(() => historyChanges++);
      expect(history.exports.value, isEmpty);
      expect(await exports.exists(), isFalse);
      await exports.create();
      final work = await exports.createTemp('.pam-punk-studio-encode-');
      await File.fromUri(work.uri.resolve('candidate.mp4')).writeAsBytes([1]);
      await File.fromUri(work.uri.resolve('candidate.mp3')).writeAsBytes([1]);
      await File.fromUri(exports.uri.resolve('empty.mp4')).create();
      await File.fromUri(exports.uri.resolve('empty.wav')).create();
      await File.fromUri(exports.uri.resolve('info.txt')).writeAsString('info');
      await File.fromUri(exports.uri.resolve('other.aac')).writeAsBytes([1]);
      final old = await File.fromUri(exports.uri.resolve('first.MP4'))
          .writeAsBytes([1]);
      await old.setLastModified(DateTime(2020));
      final mp3 = await File.fromUri(exports.uri.resolve('music.MP3'))
          .writeAsBytes([1]);
      await mp3.setLastModified(DateTime(2021));
      final wav = await File.fromUri(exports.uri.resolve('sound.wav'))
          .writeAsBytes([1]);
      await wav.setLastModified(DateTime(2022));
      final recent = await File.fromUri(exports.uri.resolve('second.mp4'))
          .writeAsBytes([1, 2]);
      await history.refreshExports();
      expect(historyChanges, 0);
      expect(history.exports.value.map((clip) => clip.name), [
        'second.mp4',
        'sound.wav',
        'music.MP3',
        'first.MP4',
      ]);
      expect(history.exports.value.first.size, 2);
      await recent.delete();
      await wav.delete();
      await mp3.delete();
      await history.refresh();
      expect(history.exports.value.single.path, old.path);
      await exports.delete(recursive: true);
      await history.refresh();
      expect(history.exports.value, isEmpty);
    },
  );
}

class _CountingCatalog extends ClipRatingStore {
  _CountingCatalog(String path) : super(databasePath: path);

  final lookups = <List<ClipFileKey>>[];

  @override
  Future<Set<ClipFileKey>> readViewed(List<ClipFileKey> keys) {
    lookups.add(keys);
    return super.readViewed(keys);
  }
}

class _DelayedCatalog extends ClipRatingStore {
  final result = Completer<Set<ClipFileKey>>();
  int reads = 0;

  @override
  Future<Set<ClipFileKey>> readViewed(List<ClipFileKey> keys) {
    reads++;
    return result.future;
  }

  @override
  Future<void> markViewed(ClipRatingSource source) async {}
}
