import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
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
        contains('SEARCH clips USING COVERING INDEX sqlite_autoindex_clips_'),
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
    'exports show only published MP4s, newest first, and follow removal',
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
      await File.fromUri(exports.uri.resolve('empty.mp4')).create();
      await File.fromUri(exports.uri.resolve('info.txt')).writeAsString('info');
      final old = await File.fromUri(exports.uri.resolve('first.MP4'))
          .writeAsBytes([1]);
      await old.setLastModified(DateTime(2020));
      final recent = await File.fromUri(exports.uri.resolve('second.mp4'))
          .writeAsBytes([1, 2]);
      await history.refreshExports();
      expect(historyChanges, 0);
      expect(history.exports.value.map((clip) => clip.name), [
        'second.mp4',
        'first.MP4',
      ]);
      expect(history.exports.value.first.size, 2);
      await recent.delete();
      await history.refresh();
      expect(history.exports.value.single.path, old.path);
      await exports.delete(recursive: true);
      await history.refresh();
      expect(history.exports.value, isEmpty);
    },
  );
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
