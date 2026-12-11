import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory folder;
  late String databasePath;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('pam-punk-ratings-');
    addTearDown(() => folder.delete(recursive: true));
    databasePath = File.fromUri(folder.uri.resolve('catalog.sqlite')).path;
  });

  ClipRatingStore openStore() {
    final store = ClipRatingStore(databasePath: databasePath);
    addTearDown(store.close);
    return store;
  }

  Future<VideoInfo> createVideo(String filename) async {
    final file = await File.fromUri(folder.uri.resolve(filename))
        .writeAsBytes([1, 2, 3]);
    return VideoInfo(
      path: file.path,
      duration: const Duration(seconds: 26, microseconds: 25),
      frameSize: (width: 1080, height: 1920),
      codedFrameSize: (width: 1920, height: 1080),
      averageFrameRate: 60000 / 1001,
      sourceVideoBitRate: 8000000,
      videoCodec: 'h264',
      hasAudio: true,
      rotation: 90,
    );
  }

  test(
    'a reopened catalog preserves the rating and video properties',
    () async {
      final source = await ClipRatingSource.fromVideo(
        await createVideo("Player's clip.mp4"),
      );
      final store = openStore();
      expect((await store.readMetadata(source)).rating, isNull);
      expect(await store.toggleRating(source, 5), 5);
      expect(await store.toggleRating(source, 9), 9);
      await store.close();

      final reopened = openStore();
      expect((await reopened.readMetadata(source)).rating, 9);
      expect(await reopened.toggleRating(source, 9), isNull);
      await reopened.close();

      final database = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      addTearDown(database.close);
      expect(await database.getVersion(), 2);
      final row = (await database.query('clips')).single;
      expect(row, {
        'id': isA<int>(),
        'path': source.path,
        'path_key': source.pathKey,
        'size_bytes': 3,
        'modified_at_us': source.modifiedAt.microsecondsSinceEpoch,
        'rating': null,
        'duration_us': 26000025,
        'display_width': 1080,
        'display_height': 1920,
        'coded_width': 1920,
        'coded_height': 1080,
        'average_fps': closeTo(60000 / 1001, 0.000001),
        'video_bitrate_bps': 8000000,
        'video_codec': 'h264',
        'has_audio': 1,
        'rotation_degrees': 90,
      });
    },
  );

  test('a changed file at the same path has separate metadata', () async {
    final video = await createVideo('clip.mp4');
    final original = await ClipRatingSource.fromVideo(video);
    final store = openStore();
    expect(await store.toggleRating(original, 4), 4);
    await store.saveTags(original, ['Original']);

    await File(video.path).writeAsBytes([4, 5, 6, 7]);
    final replacement = await ClipRatingSource.fromVideo(video);
    expect((await store.readMetadata(replacement)).rating, isNull);
    expect(store.tags.value[replacement.fileKey], isNull);
    expect(await store.toggleRating(replacement, 10), 10);
    await store.saveTags(replacement, ['Replacement']);
    expect((await store.readMetadata(original)).rating, 4);
    expect(store.ratings.value, {original.fileKey: 4, replacement.fileKey: 10});
    expect(await store.toggleRating(replacement, 10), isNull);
    expect(store.ratings.value, {original.fileKey: 4});
    expect(store.tags.value, {
      original.fileKey: ['Original'],
      replacement.fileKey: ['Replacement'],
    });
  });

  test(
    'the rating index loads on startup and publishes committed changes',
    () async {
      final rated = await ClipRatingSource.fromVideo(
        await createVideo('rated.mp4'),
      );
      final unrated = await ClipRatingSource.fromVideo(
        await createVideo('unrated.mp4'),
      );
      final store = openStore();
      await store.toggleRating(rated, 5);
      await store.saveTags(unrated, ['Archive']);
      await store.close();

      final reopened = openStore();
      final ratings = reopened.ratings;
      final snapshots = <Map<ClipFileKey, int>>[];
      ratings.addListener(() => snapshots.add(ratings.value));

      expect(ratings.value, isEmpty);
      await reopened.ensureOpen();
      final key = clipFileKey(
        rated.video.path,
        rated.sizeBytes,
        rated.modifiedAt,
      );
      expect(ratings.value, {key: 5});
      expect(() => ratings.value.clear(), throwsUnsupportedError);
      await reopened.ensureOpen();
      expect(snapshots, [
        {key: 5},
      ]);

      expect(await reopened.toggleRating(rated, 7), 7);
      expect(await reopened.toggleRating(rated, 7), isNull);
      await reopened.close();
      expect(snapshots, [
        {key: 5},
        {key: 7},
        <ClipFileKey, int>{},
      ]);
    },
  );

  test('pending clicks toggle in order and finish before close', () async {
    final source = await ClipRatingSource.fromVideo(
      await createVideo('clip.mp4'),
    );
    final store = openStore();
    await expectLater(store.toggleRating(source, 0), throwsRangeError);
    final ratings = Future.wait([
      store.toggleRating(source, 10),
      store.toggleRating(source, 10),
      store.toggleRating(source, 7),
    ]);
    await store.close();
    expect(await ratings, [10, null, 7]);
    expect((await openStore().readMetadata(source)).rating, 7);
  });

  test('ordered tags survive reopening and changes to the rating', () async {
    final source = await ClipRatingSource.fromVideo(
      await createVideo('one.mp4'),
    );
    final other = await ClipRatingSource.fromVideo(
      await createVideo('two.mp4'),
    );
    final store = openStore();

    expect(await store.saveTags(source, []), isEmpty);
    expect(
      await store.saveTags(source, [' Clutch ', 'clutch', '', "It's ranked"]),
      ['Clutch', "It's ranked"],
    );
    expect(await store.saveTags(other, ['CLUTCH']), ['Clutch']);
    expect((await store.readMetadata(source)).rating, isNull);
    expect(await store.toggleRating(source, 8), 8);
    await store.close();

    final reopened = openStore();
    final tags = reopened.tags;
    final snapshots = <Map<ClipFileKey, List<String>>>[];
    tags.addListener(() => snapshots.add(tags.value));
    expect(tags.value, isEmpty);
    await reopened.ensureOpen();
    expect(tags.value, {
      source.fileKey: ['Clutch', "It's ranked"],
      other.fileKey: ['Clutch'],
    });
    expect(() => tags.value.clear(), throwsUnsupportedError);
    expect(() => tags.value[source.fileKey]!.clear(), throwsUnsupportedError);

    final saved = await reopened.readMetadata(source);
    expect(saved.rating, 8);
    expect(saved.tags, ['Clutch', "It's ranked"]);
    expect(await reopened.saveTags(source, ["It's ranked", 'clutch']), [
      "It's ranked",
      'Clutch',
    ]);
    expect((await reopened.readMetadata(source)).tags, [
      "It's ranked",
      'Clutch',
    ]);
    await reopened.saveTags(source, ["It's ranked", 'CLUTCH']);
    expect(await reopened.saveTags(source, []), isEmpty);
    final cleared = await reopened.readMetadata(source);
    expect(cleared.rating, 8);
    expect(cleared.tags, isEmpty);
    expect((await reopened.readMetadata(other)).tags, ['Clutch']);
    expect(snapshots, [
      {
        source.fileKey: ['Clutch', "It's ranked"],
        other.fileKey: ['Clutch'],
      },
      {
        source.fileKey: ["It's ranked", 'Clutch'],
        other.fileKey: ['Clutch'],
      },
      {
        other.fileKey: ['Clutch'],
      },
    ]);
  });

  test('tag suggestions count each clip and retain unused names', () async {
    final clip = await ClipRatingSource.fromVideo(await createVideo('one.mp4'));
    final other = await ClipRatingSource.fromVideo(
      await createVideo('two.mp4'),
    );
    final store = openStore();
    expect(await store.readTagSuggestions(), isEmpty);

    await store.saveTags(clip, ['Zebra', 'clutch', 'CLUTCH', 'Archive']);
    await store.saveTags(other, ['CLUTCH', 'beta']);
    await store.saveTags(clip, ['Zebra', 'clutch']);
    await store.close();

    expect(await openStore().readTagSuggestions(), [
      (name: 'clutch', usageCount: 2),
      (name: 'beta', usageCount: 1),
      (name: 'Zebra', usageCount: 1),
      (name: 'Archive', usageCount: 0),
    ]);
  });

  test(
    'upgrading a version one catalog preserves the original rated clip',
    () async {
      final source = await ClipRatingSource.fromVideo(
        await createVideo('legacy.mp4'),
      );
      sqfliteFfiInit();
      final legacy = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute(_versionOneClipsSchema),
        ),
      );
      try {
        await legacy.insert('clips', {
          'id': 12,
          'path': source.path,
          'path_key': source.pathKey,
          'size_bytes': source.sizeBytes,
          'modified_at_us': source.modifiedAt.microsecondsSinceEpoch,
          'rating': 7,
          'duration_us': 26000025,
          'video_codec': 'h264',
          'has_audio': 1,
          'rotation_degrees': 90,
        });
      } finally {
        await legacy.close();
      }

      final store = openStore();
      final before = await store.readMetadata(source);
      expect(before.rating, 7);
      expect(before.tags, isEmpty);
      expect(await store.saveTags(source, ['Archive']), ['Archive']);
      await store.close();

      final upgraded = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      addTearDown(upgraded.close);
      expect(await upgraded.getVersion(), 2);
      final saved = (await upgraded.query('clips')).single;
      expect(saved['id'], 12);
      expect(saved['rating'], 7);
      expect(saved['duration_us'], 26000025);
      expect(saved['video_codec'], 'h264');
      expect((await upgraded.query('clip_tags')).single['clip_id'], 12);
    },
  );
}

const _versionOneClipsSchema = '''
  CREATE TABLE clips (
    id INTEGER PRIMARY KEY,
    path TEXT NOT NULL,
    path_key TEXT NOT NULL,
    size_bytes INTEGER NOT NULL,
    modified_at_us INTEGER NOT NULL,
    rating INTEGER CHECK (
      rating IS NULL OR (typeof(rating) = 'integer' AND rating BETWEEN 1 AND 10)
    ),
    duration_us INTEGER NOT NULL,
    display_width INTEGER,
    display_height INTEGER,
    coded_width INTEGER,
    coded_height INTEGER,
    average_fps REAL,
    video_bitrate_bps INTEGER,
    video_codec TEXT,
    has_audio INTEGER NOT NULL CHECK (has_audio IN (0, 1)),
    rotation_degrees INTEGER NOT NULL,
    UNIQUE (path_key, size_bytes, modified_at_us)
  )
''';
