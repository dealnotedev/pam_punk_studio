import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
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

  Future<void> restoreLegacySchema(ClipRatingStore store, int version) async {
    await store.database.use((db) async {
      await db.execute('ALTER TABLE clips DROP COLUMN viewed');
      if (version < 8) {
        await db.execute('ALTER TABLE clips DROP COLUMN absent_since_us');
      }
      if (version < 6) {
        await db.execute('ALTER TABLE projects DROP COLUMN source_muted');
      }
      await db.setVersion(version);
    });
    await store.close();
  }

  Future<void> expectCatalogTables(Database db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%'",
    );
    expect(
      tables.map((row) => row['name']),
      unorderedEquals(['clips', 'tags', 'clip_tags', 'projects', 'layers']),
    );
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
      expect(await database.getVersion(), 10);
      await expectCatalogTables(database);
      final row = (await database.query('clips')).single;
      expect(row, {
        'id': isA<int>(),
        'path': source.path,
        'path_key': source.pathKey,
        'size_bytes': 3,
        'modified_at_us': source.modifiedAt.microsecondsSinceEpoch,
        'created_at_us': source.createdAt.microsecondsSinceEpoch,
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
        'recycled_at_us': null,
        'absent_since_us': null,
        'viewed': 1,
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

  test('the catalog holds only the current edit for each source', () async {
    final store = openStore();
    await store.database.use((db) async {
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND (name LIKE 'project%' OR name = 'layers')",
      );
      expect(
        tables.map((row) => row['name']),
        unorderedEquals(['projects', 'layers']),
      );
      final columns = await db.rawQuery('PRAGMA table_info(projects)');
      expect(columns.map((row) => row['name']), isNot(contains('version')));
    });
  });

  test('a newer catalog cannot be downgraded by the editor', () async {
    final original = openStore();
    await original.database.use((db) => db.setVersion(99));
    await original.close();
    final editor = CaptionStore(database: openStore().database);
    const key = (pathKey: 'recording', sizeBytes: 42, modifiedAtUs: 1);
    await expectLater(editor.readProject(key), throwsUnsupportedError);
    await expectLater(
      editor.writeProject(key, CaptionProject(layers: const [])),
      throwsUnsupportedError,
    );
    final db = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    addTearDown(db.close);
    expect(await db.getVersion(), 99);
    expect(await db.query('projects'), isEmpty);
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
      expect(await upgraded.getVersion(), 10);
      final saved = (await upgraded.query('clips')).single;
      expect(saved['id'], 12);
      expect(saved['rating'], 7);
      expect(saved['duration_us'], 26000025);
      expect(saved['video_codec'], 'h264');
      expect(saved['recycled_at_us'], isNull);
      expect(saved['viewed'], 1);
      expect((await upgraded.query('clip_tags')).single['clip_id'], 12);
    },
  );

  test('version five projects keep their layers and source audio', () async {
    final original = openStore();
    const key = (pathKey: 'recording', sizeBytes: 42, modifiedAtUs: 1);
    const layer = Caption(
      id: 1,
      text: 'Title',
      start: Duration.zero,
      end: Duration(seconds: 1),
    );
    final project = CaptionProject(layers: [layer]);
    await CaptionStore(database: original.database).writeProject(key, project);
    await restoreLegacySchema(original, 5);

    final editor = CaptionStore(database: openStore().database);
    final restored = (await editor.readProject(key))!;
    expect(restored.projectId, project.projectId);
    expect(restored.layers, [layer]);
    expect(restored.sourceMuted, isFalse);
    await editor.writeProject(
      key,
      CaptionProject(
        projectId: restored.projectId,
        layers: restored.layers,
        sourceMuted: true,
      ),
    );
    expect((await editor.readProject(key))!.sourceMuted, isTrue);
  });

  test(
    'version six projects keep video-timed layers and pauses after the upgrade',
    () async {
      final original = openStore();
      const key = (pathKey: 'recording', sizeBytes: 42, modifiedAtUs: 1);
      const layers = [
        Caption(
          id: 1,
          text: 'Pause',
          start: Duration(seconds: 8),
          end: Duration(seconds: 8, microseconds: 1),
          timing: TimeEdit(kind: TimeKind.pause, hold: Duration(seconds: 4)),
        ),
        Caption(
          id: 2,
          text: 'Outro',
          start: Duration(seconds: 12),
          end: Duration(seconds: 14),
          outputTime: true,
        ),
      ];
      final project = CaptionProject(layers: layers);
      await CaptionStore(database: original.database)
          .writeProject(key, project);
      await restoreLegacySchema(original, 6);

      final editor = CaptionStore(database: openStore().database);
      final restored = (await editor.readProject(key))!;
      expect(restored.projectId, project.projectId);
      expect(restored.layers, layers);
      final upgraded = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      addTearDown(upgraded.close);
      // Release 1.7.0 opens catalogs up to version 6 and would misread these.
      expect(await upgraded.getVersion(), 10);
    },
  );

  test(
    'version seven keeps viewed and recycled clips without assuming absence',
    () async {
      final viewed = await ClipRatingSource.fromVideo(
        await createVideo('viewed.mp4'),
      );
      final recycled = await ClipRatingSource.fromVideo(
        await createVideo('recycled.mp4'),
      );
      final original = openStore();
      await original.markViewed(viewed);
      await original.markViewed(recycled);
      await original.markRecycled(recycled.fileKey);
      final before = await original.database.use(
        (db) => db.query('clips', orderBy: 'id'),
      );
      expect(before.last['recycled_at_us'], isNotNull);
      await restoreLegacySchema(original, 7);

      final upgraded = openStore();
      await upgraded.database.use((db) async {
        expect(await db.getVersion(), 10);
        expect(await db.query('clips', orderBy: 'id'), before);
        await expectCatalogTables(db);
      });
    },
  );

  test('version nine recordings stay viewed until marked new', () async {
    final viewed = await ClipRatingSource.fromVideo(
      await createVideo('viewed.mp4'),
    );
    final fresh = await ClipRatingSource.fromVideo(
      await createVideo('fresh.mp4'),
    );
    final original = openStore();
    await original.markViewed(viewed);
    await original.toggleRating(fresh, 8);
    await original.saveTags(fresh, ['Favorite']);
    final edit = CaptionProject(layers: const [], sourceMuted: true);
    await CaptionStore(database: original.database)
        .writeProject(fresh.fileKey, edit);
    await restoreLegacySchema(original, 9);

    final upgraded = openStore();
    await upgraded.loadSnapshot();
    expect(upgraded.wasViewed(viewed.fileKey), isTrue);
    expect(upgraded.wasViewed(fresh.fileKey), isTrue);
    await upgraded.markNew(fresh.fileKey);
    await upgraded.database.use((db) async {
      expect(await db.getVersion(), 10);
      await expectCatalogTables(db);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      final rows = await db.query('clips', columns: ['path_key', 'viewed']);
      expect(
        {for (final row in rows) row['path_key']: row['viewed']},
        {viewed.pathKey: 1, fresh.pathKey: 0},
      );
    });
    await upgraded.close();

    final reopened = openStore();
    final snapshot = await reopened.loadSnapshot();
    expect(snapshot.unviewed, {fresh.fileKey});
    expect(await reopened.readViewed([viewed.fileKey, fresh.fileKey]), {
      viewed.fileKey,
    });
    expect(reopened.ratings.value[fresh.fileKey], 8);
    expect(reopened.tags.value[fresh.fileKey], ['Favorite']);
    final restored = await CaptionStore(database: reopened.database)
        .readProject(fresh.fileKey);
    expect(restored!.projectId, edit.projectId);
    expect(restored.sourceMuted, isTrue);
  });

  for (final version in [2, 3, 4]) {
    test(
      'a version $version catalog keeps annotations when opening the editor first',
      () async {
        final source = await ClipRatingSource.fromVideo(
          await createVideo('legacy.mp4'),
        );
        final recycledAt = version >= 3 ? DateTime.utc(2026, 12, 10) : null;
        final createdAtUs = source.createdAt.microsecondsSinceEpoch;
        sqfliteFfiInit();
        final legacy = await databaseFactoryFfi.openDatabase(
          databasePath,
          options: OpenDatabaseOptions(
            version: version,
            onCreate: (db, _) async {
              await db.execute(_versionOneClipsSchema);
              await db.execute('''
            CREATE TABLE tags (
              id INTEGER PRIMARY KEY, name TEXT NOT NULL,
              name_key TEXT NOT NULL UNIQUE
            )
          ''');
              await db.execute('''
            CREATE TABLE clip_tags (
              clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
              tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
              position INTEGER NOT NULL,
              PRIMARY KEY (clip_id, tag_id), UNIQUE (clip_id, position)
            )
          ''');
              if (version >= 3) {
                await db.execute(
                  'ALTER TABLE clips ADD COLUMN recycled_at_us INTEGER',
                );
              }
              if (version >= 4) {
                await db.execute(
                  'ALTER TABLE clips ADD COLUMN created_at_us INTEGER',
                );
              }
            },
          ),
        );
        try {
          await legacy.insert('clips', {
            'id': 17,
            'path': source.path,
            'path_key': source.pathKey,
            'size_bytes': source.sizeBytes,
            'modified_at_us': source.modifiedAt.microsecondsSinceEpoch,
            'rating': 8,
            if (recycledAt != null)
              'recycled_at_us': recycledAt.microsecondsSinceEpoch,
            if (version >= 4) 'created_at_us': createdAtUs,
            'duration_us': 26000025,
            'has_audio': 1,
            'rotation_degrees': 90,
          });
          await legacy.insert('tags', {
            'id': 4,
            'name': 'Archive',
            'name_key': 'archive',
          });
          await legacy.insert('clip_tags', {
            'clip_id': 17,
            'tag_id': 4,
            'position': 0,
          });
        } finally {
          await legacy.close();
        }

        final store = openStore();
        const layer = Caption(
          id: 1,
          text: 'First edit',
          start: Duration.zero,
          end: Duration(seconds: 1),
        );
        final project = CaptionProject(layers: const [layer]);
        await CaptionStore(database: store.database)
            .writeProject(source.fileKey, project);
        await store.ensureOpen();
        final migrated = store.annotatedClips.value.single;
        expect(migrated, (
          id: 17,
          path: source.path,
          key: source.fileKey,
          rating: 8,
          tags: store.tags.value[source.fileKey]!,
          recycledAt: recycledAt,
          createdAtUs: version >= 4 ? createdAtUs : null,
        ));
        expect(store.tags.value[source.fileKey], ['Archive']);

        await store.backfillCreationTimes({migrated: createdAtUs});
        expect(store.annotatedClips.value.single.createdAtUs, createdAtUs);
        await store.close();

        final reopened = openStore();
        await reopened.ensureOpen();
        final edit = await CaptionStore(database: reopened.database)
            .readProject(source.fileKey);
        expect(edit!.projectId, project.projectId);
        expect(edit.layers, [layer]);
        final saved = reopened.annotatedClips.value.single;
        expect(saved.createdAtUs, createdAtUs);
        expect(saved.rating, migrated.rating);
        expect(saved.tags, migrated.tags);
        expect(saved.recycledAt, recycledAt);
      },
    );
  }

  test('recycle markers survive reopening and clear on restoration', () async {
    final tagged = await ClipRatingSource.fromVideo(
      await createVideo('tagged.mp4'),
    );
    final unrated = await ClipRatingSource.fromVideo(
      await createVideo('empty.mp4'),
    );
    final store = openStore();
    await store.saveTags(tagged, ['Archive']);
    await store.toggleRating(unrated, 6);
    await store.toggleRating(unrated, 6);
    await store.markRecycled(tagged.fileKey);
    final recycled = store.annotatedClips.value.single;
    expect(recycled.key, tagged.fileKey);
    expect(recycled.recycledAt, isNotNull);
    await store.close();

    final reopened = openStore();
    await reopened.ensureOpen();
    expect(
      reopened.annotatedClips.value.single.recycledAt,
      recycled.recycledAt,
    );
    expect(reopened.annotatedClips.value.single.tags, ['Archive']);
    await reopened.clearRecycled(recycled);
    expect(reopened.annotatedClips.value.single.recycledAt, isNull);
  });

  test('a move keeps annotations, viewed state and layers together', () async {
    final video = await createVideo('original.mp4');
    final original = await ClipRatingSource.fromVideo(video);
    final store = openStore();
    final projects = CaptionStore(database: store.database);
    await store.toggleRating(original, 9);
    await store.saveTags(original, ['Duo', 'Clutch']);
    await store.markRecycled(original.fileKey);
    const layer = Caption(
      id: 1,
      text: 'Title',
      start: Duration.zero,
      end: Duration(seconds: 1),
    );
    final edit = CaptionProject(layers: [layer], sourceMuted: true);
    await projects.writeProject(original.fileKey, edit);
    final before = await store.loadSnapshot();

    final destination = await createVideo('Moved.mp4');
    await File(destination.path).setLastModified(DateTime.utc(2025));
    final moved = await ClipRatingSource.fromVideo(destination);
    final key = await store.moveRecording(
      original.fileKey,
      moved.path,
      await File(moved.path).stat(),
    );
    expect(key, moved.fileKey);
    expect(store.viewedChanges.value, {original.fileKey: false, key: true});
    expect(store.wasViewed(original.fileKey), isFalse);
    expect(store.wasViewed(key), isTrue);
    expect(store.ratings.value, {key: 9});
    expect(store.tags.value, {
      key: ['Duo', 'Clutch'],
    });
    expect(store.catalogClipPaths(), {key: moved.path});
    final clip = store.annotatedClips.value.single;
    expect(clip.id, before.clips[original.fileKey]!.id);
    expect(clip.createdAtUs, moved.createdAt.microsecondsSinceEpoch);
    expect(clip.recycledAt, isNull);
    await projects.refreshProjects();
    expect(projects.projectSources.value.keys, [key]);
    expect(projects.projects.value[key]!.path, moved.path);
    expect(
      projects.projects.value[key]!.updatedAtUs,
      before.projects[original.fileKey]!.updatedAtUs,
    );
    await store.close();

    final reopened = openStore();
    final snapshot = await reopened.loadSnapshot();
    expect(snapshot.clips.keys, [key]);
    expect(snapshot.clips[key]!.tags, ['Duo', 'Clutch']);
    expect(snapshot.clips[key]!.rating, 9);
    expect(snapshot.projects.keys, [key]);
    final restored = await CaptionStore(database: reopened.database)
        .readProject(key);
    expect(restored!.projectId, edit.projectId);
    expect(restored.layers, [layer]);
    expect(restored.sourceMuted, isTrue);
  });

  test(
    'moving a rated new clip keeps it new until linked to a viewed file',
    () async {
      final original = await ClipRatingSource.fromVideo(
        await createVideo('original.mp4'),
      );
      final moved = await ClipRatingSource.fromVideo(
        await createVideo('moved.mp4'),
      );
      final viewed = await ClipRatingSource.fromVideo(
        await createVideo('viewed.mp4'),
      );
      final store = openStore();
      await store.loadSnapshot();
      await store.toggleRating(original, 8);
      await store.markNew(original.fileKey);
      await store.moveRecording(
        original.fileKey,
        moved.path,
        await File(moved.path).stat(),
      );
      expect(store.wasViewed(moved.fileKey), isFalse);
      expect((await store.loadSnapshot()).unviewed, {moved.fileKey});
      await store.markViewed(viewed);
      await store.relink(store.annotatedClips.value.single, viewed);
      expect(store.wasViewed(viewed.fileKey), isTrue);
      expect((await store.loadSnapshot()).unviewed, isEmpty);
      expect(store.ratings.value, {viewed.fileKey: 8});
    },
  );

  test('a moved cut without a clip row stays unseen', () async {
    final original = await ClipRatingSource.fromVideo(
      await createVideo('original.mp4'),
    );
    final target = await ClipRatingSource.fromVideo(
      await createVideo('destination.mp4'),
    );
    final store = openStore();
    final projects = CaptionStore(database: store.database);
    final cut = CaptionProject(
      layers: const [],
      start: const Duration(seconds: 2),
    );
    await projects.writeProject(original.fileKey, cut);
    await store.markViewed(target);
    await store.loadSnapshot();
    await store.moveRecording(
      original.fileKey,
      target.path,
      await File(target.path).stat(),
    );
    expect(store.wasViewed(target.fileKey), isFalse);
    expect((await store.loadSnapshot()).clips, isEmpty);
    expect(await projects.readProject(original.fileKey), isNull);
    expect((await projects.readProject(target.fileKey))!.start, cut.start);
  });

  test('moving a viewed clip back retains its unannotated history', () async {
    final original = await ClipRatingSource.fromVideo(
      await createVideo('original.mp4'),
    );
    final target = await ClipRatingSource.fromVideo(
      await createVideo('destination.mp4'),
    );
    final store = openStore();
    await store.markViewed(original);
    await store.loadSnapshot();
    Future<void> move(ClipRatingSource from, ClipRatingSource to) async {
      await store.moveRecording(
        from.fileKey,
        to.path,
        await File(to.path).stat(),
      );
      expect(store.wasViewed(from.fileKey), isFalse);
      expect(store.wasViewed(to.fileKey), isTrue);
      expect((await store.loadSnapshot()).clips.keys, [to.fileKey]);
    }

    await move(original, target);
    await move(target, original);
  });

  for (final project in [false, true]) {
    final kind = project ? 'project' : 'annotations';
    test('an unopened clip cannot inherit destination $kind', () async {
      final original = await ClipRatingSource.fromVideo(
        await createVideo('original.mp4'),
      );
      final target = await ClipRatingSource.fromVideo(
        await createVideo('destination.mp4'),
      );
      final store = openStore();
      if (project) {
        await CaptionStore(database: store.database).writeProject(
          target.fileKey,
          CaptionProject(layers: const [], sourceMuted: true),
        );
      } else {
        await store.saveTags(target, ['Existing']);
      }
      final before = await store.loadSnapshot();
      final changes = store.viewedChanges.value;
      await expectLater(
        store.moveRecording(
          original.fileKey,
          target.path,
          await File(target.path).stat(),
        ),
        throwsA(isA<CatalogRelinkConflict>()),
      );
      expect(store.viewedChanges.value, same(changes));
      final after = await store.loadSnapshot();
      expect(after.clips.keys, before.clips.keys);
      expect(
        after.clips[target.fileKey]?.tags,
        before.clips[target.fileKey]?.tags,
      );
      expect(after.projects, before.projects);
    });
  }

  test('relink moves annotations and retains the same catalog ID', () async {
    final oldVideo = await createVideo('old.mp4');
    final oldStat = await File(oldVideo.path).stat();
    final oldFile = ClipRatingSource(
      video: oldVideo,
      sizeBytes: oldStat.size,
      modifiedAt: oldStat.modified,
      createdAt: DateTime.utc(2000),
    );
    final newFile = await ClipRatingSource.fromVideo(
      await createVideo('new.mp4'),
    );
    final store = openStore();
    await store.toggleRating(oldFile, 7);
    await store.saveTags(oldFile, ['Archive', 'Favorites']);
    final original = store.annotatedClips.value.single;
    await store.toggleRating(newFile, 3);
    await store.toggleRating(newFile, 3);

    await store.relink(original, newFile);
    final relinked = store.annotatedClips.value.single;
    expect(relinked.id, original.id);
    expect(relinked.key, newFile.fileKey);
    expect(relinked.path, newFile.path);
    expect(relinked.recycledAt, isNull);
    expect(relinked.createdAtUs, newFile.createdAt.microsecondsSinceEpoch);
    expect(store.ratings.value, {newFile.fileKey: 7});
    expect(store.catalogClipPaths(), {newFile.fileKey: newFile.path});
    expect(store.tags.value, {
      newFile.fileKey: ['Archive', 'Favorites'],
    });
    expect((await store.readMetadata(oldFile)).rating, isNull);
    await expectLater(store.removeFromCatalog(original), throwsStateError);
    expect((await store.readMetadata(newFile)).tags, ['Archive', 'Favorites']);
  });

  group('relinking to a cataloged recording', () {
    late ClipRatingStore store;
    late ClipRatingSource oldFile;
    late ClipRatingSource newFile;

    setUp(() async {
      store = openStore();
      oldFile = await ClipRatingSource.fromVideo(await createVideo('old.mp4'));
      newFile = await ClipRatingSource.fromVideo(await createVideo('new.mp4'));
    });

    test('merges current tags and ratings from both windows once', () async {
      await store.toggleRating(oldFile, 3);
      await store.saveTags(oldFile, ['Shared', 'Old']);
      await store.toggleRating(newFile, 7);
      await store.saveTags(newFile, ['Found']);
      final original = (await store.loadSnapshot()).clips[oldFile.fileKey]!;
      final other = openStore();
      await other.toggleRating(oldFile, 9);
      await other.saveTags(oldFile, ['Old', 'Shared', 'Extra']);
      await other.saveTags(newFile, ['Found', 'SHARED', 'New']);
      var updates = 0;
      store.annotatedClips.addListener(() => updates++);
      await store.relink(original, newFile);

      const merged = ['Found', 'Shared', 'New', 'Old', 'Extra'];
      expect(updates, 1);
      expect(store.annotatedClips.value.single.id, original.id);
      expect(store.ratings.value, {newFile.fileKey: 9});
      expect(store.tags.value, {newFile.fileKey: merged});
      expect(store.viewedChanges.value, {
        oldFile.fileKey: false,
        newFile.fileKey: true,
      });
      expect(store.wasViewed(oldFile.fileKey), isFalse);
      expect(store.wasViewed(newFile.fileKey), isTrue);
      expect((await store.readMetadata(newFile)).tags, merged);
      final persisted = await other.loadSnapshot();
      expect(persisted.clips.keys, [newFile.fileKey]);
      expect(persisted.clips.values.single.rating, 9);
      expect(persisted.clips.values.single.tags, merged);
      final suggestions = await other.readTagSuggestions();
      expect(suggestions, hasLength(merged.length));
      expect(suggestions.map((tag) => tag.usageCount), everyElement(1));
    });

    for (final (oldRating, newRating, expected) in [
      (null, null, null),
      (null, 8, 8),
      (7, null, 7),
      (3, 9, 9),
      (5, 5, 5),
    ]) {
      test('combines ratings $oldRating and $newRating as $expected', () async {
        await store.saveTags(oldFile, ['First']);
        if (oldRating != null) await store.toggleRating(oldFile, oldRating);
        final original = store.annotatedClips.value.single;
        await store.saveTags(newFile, ['Second']);
        if (newRating != null) await store.toggleRating(newFile, newRating);
        await store.relink(original, newFile);
        final saved = (await store.loadSnapshot()).clips.values.single;
        expect(saved.rating, expected);
        expect(saved.tags, ['Second', 'First']);
      });
    }

    test('a project alone keeps the found clip and its metadata', () async {
      final projects = CaptionStore(database: store.database);
      final edit = CaptionProject(layers: const [], sourceMuted: true);
      await projects.writeProject(oldFile.fileKey, edit);
      await store.toggleRating(newFile, 8);
      await store.saveTags(newFile, ['Found']);
      final snapshot = await store.loadSnapshot();
      final old = snapshot.projectSource(oldFile.fileKey);
      expect(old.id, isNull);
      await store.relink(
        old,
        newFile,
        relinkProject: (txn) => projects.relink(
          txn,
          old.key,
          newFile.fileKey,
          video: newFile.video,
        ),
      );
      final saved = store.annotatedClips.value.single;
      expect(saved.id, snapshot.clips[newFile.fileKey]!.id);
      expect(saved.rating, 8);
      expect(saved.tags, ['Found']);
      expect(store.wasViewed(newFile.fileKey), isTrue);
      expect(await projects.readProject(old.key), isNull);
      final project = await projects.readProject(newFile.fileKey);
      expect(project!.projectId, edit.projectId);
    });

    test('a failed merge restores tags, ratings and project', () async {
      final projects = CaptionStore(database: store.database);
      await projects.writeProject(
        oldFile.fileKey,
        CaptionProject(layers: const [], sourceMuted: true),
      );
      await store.saveTags(oldFile, ['Original']);
      await store.toggleRating(oldFile, 5);
      final original = store.annotatedClips.value.single;
      await store.saveTags(newFile, ['Found']);
      await store.toggleRating(newFile, 8);
      final annotations = store.annotatedClips.value;
      final viewed = store.viewedChanges.value;
      await store.database.use(
        (db) => db.execute('''
          CREATE TRIGGER fail_relink BEFORE UPDATE ON clips
          BEGIN SELECT RAISE(ABORT, 'failed'); END
        '''),
      );
      await expectLater(
        store.relink(
          original,
          newFile,
          relinkProject: (txn) => projects.relink(
            txn,
            oldFile.fileKey,
            newFile.fileKey,
            video: newFile.video,
          ),
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(store.annotatedClips.value, same(annotations));
      expect(store.viewedChanges.value, same(viewed));
      final after = await store.loadSnapshot();
      expect(after.clips[oldFile.fileKey]!.tags, ['Original']);
      expect(after.clips[oldFile.fileKey]!.rating, 5);
      expect(after.clips[newFile.fileKey]!.tags, ['Found']);
      expect(after.clips[newFile.fileKey]!.rating, 8);
      expect(after.projects.keys, [oldFile.fileKey]);
    });
  });

  test('deletion keeps the video file and reusable tag names', () async {
    final source = await ClipRatingSource.fromVideo(
      await createVideo('clip.mp4'),
    );
    final store = openStore();
    await store.toggleRating(source, 7);
    await store.saveTags(source, ['Archive']);
    final projects = CaptionStore(database: store.database);
    final edit = CaptionProject(
      layers: const [],
      start: const Duration(seconds: 2),
    );
    await projects.writeProject(source.fileKey, edit);

    await store.removeFromCatalog(store.annotatedClips.value.single);
    expect(store.annotatedClips.value, isEmpty);
    expect(store.ratings.value, isEmpty);
    expect(store.tags.value, isEmpty);
    final metadata = await store.readMetadata(source);
    expect(metadata.rating, isNull);
    expect(metadata.tags, isEmpty);
    expect(await projects.readProject(source.fileKey), isNull);
    expect(await store.readViewed([source.fileKey]), isEmpty);
    expect(await File(source.path).exists(), isTrue);
    expect(await store.readTagSuggestions(), [
      (name: 'Archive', usageCount: 0),
    ]);
  });

  group('batch deletion', () {
    late ClipRatingStore catalog;
    late CaptionStore projects;

    setUp(() {
      catalog = openStore();
      projects = CaptionStore(database: catalog.database);
    });

    Future<ClipRatingSource> source(String name) async =>
        ClipRatingSource.fromVideo(await createVideo('$name.mp4'));

    test('mixed cards commit together and notify once', () async {
      final tagged = await source('tagged');
      final edited = await source('edited');
      final trimmed = await source('trimmed');
      final other = await source('other');
      await catalog.saveTags(tagged, ['Shared', 'Favorite']);
      await catalog.saveTags(other, ['Shared']);
      await catalog.toggleRating(trimmed, 5);
      const layer = Caption(
        id: 1,
        text: 'Intro',
        start: Duration.zero,
        end: Duration(seconds: 1),
      );
      await projects.writeProject(
        edited.fileKey,
        CaptionProject(layers: [layer]),
      );
      await projects.writeProject(
        trimmed.fileKey,
        CaptionProject(layers: const [], start: const Duration(seconds: 1)),
      );
      final snapshot = await catalog.loadSnapshot();
      final selected = [
        snapshot.clips[tagged.fileKey]!,
        snapshot.projectSource(edited.fileKey),
        snapshot.clips[trimmed.fileKey]!,
      ];
      final updates = await catalog.projectUpdatesForRemoval(
        selected,
        displayedProjects: projects.projects.value,
      );
      expect(updates.keys, unorderedEquals([edited.fileKey, trimmed.fileKey]));
      var annotations = 0;
      var history = 0;
      catalog.annotatedClips.addListener(() => annotations++);
      catalog.viewedChanges.addListener(() => history++);

      final removed = await catalog.removeClipsFromCatalog([
        ...selected,
        selected.first,
      ], expectedProjectUpdates: updates);

      expect(removed, {for (final clip in selected) clip.key});
      expect(annotations, 1);
      expect(history, 1);
      expect(catalog.viewedChanges.value, {
        for (final key in removed) key: false,
      });
      expect(catalog.annotatedClips.value.single.key, other.fileKey);
      expect(catalog.ratings.value, isEmpty);
      expect(catalog.wasViewed(trimmed.fileKey), isFalse);
      expect(catalog.wasViewed(other.fileKey), isTrue);
      expect(await catalog.readTagSuggestions(), [
        (name: 'Shared', usageCount: 1),
        (name: 'Favorite', usageCount: 0),
      ]);
      final after = await catalog.loadSnapshot();
      expect(after.projects, isEmpty);
      expect(after.clips.keys, [other.fileKey]);
      for (final clip in selected) {
        expect(await File(clip.path).exists(), isTrue);
      }
    });

    test('skips changed selections without blocking other deletions', () async {
      final safe = await source('safe');
      final tagged = await source('tagged');
      final recycled = await source('recycled');
      final newEdit = await source('new-edit');
      final updated = await source('updated');
      final projectOnly = await source('project-only');
      for (final clip in [safe, tagged, recycled, newEdit, updated]) {
        await catalog.toggleRating(clip, 7);
      }
      final cut = CaptionProject(layers: const [], sourceMuted: true);
      await projects.writeProject(updated.fileKey, cut);
      await projects.writeProject(
        projectOnly.fileKey,
        CaptionProject(layers: const [], sourceMuted: true),
      );
      final snapshot = await catalog.loadSnapshot();
      final selected = [
        ...snapshot.clips.values,
        snapshot.projectSource(projectOnly.fileKey),
      ];
      final revisions = await catalog.projectUpdatesForRemoval(
        selected,
        displayedProjects: projects.projects.value,
      );
      await catalog.saveTags(tagged, ['New']);
      await catalog.markRecycled(recycled.fileKey);
      await catalog.markViewed(projectOnly);
      await projects.writeProject(
        newEdit.fileKey,
        CaptionProject(layers: const [], sourceMuted: true),
      );
      await projects.writeProject(
        updated.fileKey,
        CaptionProject(projectId: cut.projectId, layers: const []),
      );

      final removed = await catalog.removeClipsFromCatalog(
        selected,
        expectedProjectUpdates: revisions,
      );
      expect(removed, {safe.fileKey});
      final after = await catalog.loadSnapshot();
      expect(
        after.clips.keys,
        unorderedEquals([
          tagged.fileKey,
          recycled.fileKey,
          newEdit.fileKey,
          updated.fileKey,
          projectOnly.fileKey,
        ]),
      );
      expect(
        after.projects.keys,
        unorderedEquals([
          newEdit.fileKey,
          updated.fileKey,
          projectOnly.fileKey,
        ]),
      );
      expect(after.clips[tagged.fileKey]!.tags, ['New']);
      expect(after.clips[recycled.fileKey]!.recycledAt, isNotNull);
    });

    test(
      'a database error rolls back all changes before notification',
      () async {
        final first = await source('first');
        final second = await source('second');
        await catalog.toggleRating(first, 9);
        await catalog.toggleRating(second, 8);
        await projects.writeProject(
          first.fileKey,
          CaptionProject(layers: const [], sourceMuted: true),
        );
        final before = await catalog.loadSnapshot();
        final annotations = catalog.annotatedClips.value;
        // The second deletion must fail after the first SQL batch completed.
        final selected = [
          before.clips[first.fileKey]!,
          for (var i = 0; i < 300; i++)
            before.projectSource((
              pathKey: 'stale-$i',
              sizeBytes: 3,
              modifiedAtUs: 1,
            )),
          before.clips[second.fileKey]!,
        ];
        final revisions = await catalog.projectUpdatesForRemoval(
          selected,
          displayedProjects: projects.projects.value,
        );
        final changes = catalog.viewedChanges.value;
        await catalog.database.use(
          (db) => db.execute('''
            CREATE TRIGGER fail_delete BEFORE DELETE ON clips
            WHEN OLD.rating = 8 BEGIN SELECT RAISE(ABORT, 'failed'); END
          '''),
        );
        await expectLater(
          catalog.removeClipsFromCatalog(
            selected,
            expectedProjectUpdates: revisions,
          ),
          throwsA(isA<DatabaseException>()),
        );
        expect(catalog.viewedChanges.value, same(changes));
        expect(catalog.annotatedClips.value, same(annotations));
        final after = await catalog.loadSnapshot();
        expect(after.clips.keys, before.clips.keys);
        expect(after.projects, before.projects);
      },
    );
  });

  test('deletion affects only the selected version at the same path', () async {
    final video = await createVideo('clip.mp4');
    final original = await ClipRatingSource.fromVideo(video);
    await File(video.path).writeAsBytes([4, 5, 6, 7]);
    final replacement = await ClipRatingSource.fromVideo(video);
    final store = openStore();
    final projects = CaptionStore(database: store.database);
    const layer = Caption(
      id: 1,
      text: 'Intro',
      start: Duration.zero,
      end: Duration(seconds: 1),
    );
    for (final source in [original, replacement]) {
      await store.toggleRating(source, 7);
      await store.saveTags(source, ['Shared']);
      await projects.writeProject(
        source.fileKey,
        CaptionProject(layers: [layer]),
      );
    }
    final before = await store.loadSnapshot();
    await store.removeFromCatalog(before.clips[original.fileKey]!);
    expect(store.wasViewed(original.fileKey), isFalse);
    expect(store.wasViewed(replacement.fileKey), isTrue);
    expect(store.ratings.value, {replacement.fileKey: 7});
    expect(store.tags.value, {
      replacement.fileKey: ['Shared'],
    });
    expect(await projects.readProject(original.fileKey), isNull);
    expect((await projects.readProject(replacement.fileKey))!.layers, [layer]);
    await store.database.use((db) async {
      expect(await db.query('layers'), hasLength(1));
      expect(await db.query('clip_tags'), hasLength(1));
    });
    expect(await File(video.path).readAsBytes(), [4, 5, 6, 7]);
  });

  test(
    'a stale project-only card cannot delete newly added clip data',
    () async {
      final source = await ClipRatingSource.fromVideo(
        await createVideo('clip.mp4'),
      );
      final store = openStore();
      final projects = CaptionStore(database: store.database);
      final edit = CaptionProject(layers: const [], sourceMuted: true);
      await projects.writeProject(source.fileKey, edit);
      final stale = (await store.loadSnapshot()).projectSource(source.fileKey);
      expect(stale.id, isNull);
      await store.toggleRating(source, 8);
      await expectLater(store.removeFromCatalog(stale), throwsStateError);
      expect(store.ratings.value, {source.fileKey: 8});
      expect(
        (await projects.readProject(source.fileKey))!.projectId,
        edit.projectId,
      );
    },
  );

  test(
    'an edit made during confirmation protects the project and its rating',
    () async {
      final source = await ClipRatingSource.fromVideo(
        await createVideo('clip.mp4'),
      );
      final store = openStore();
      final projects = CaptionStore(database: store.database);
      await store.toggleRating(source, 9);
      const title = Caption(
        id: 1,
        text: 'Title',
        start: Duration.zero,
        end: Duration(seconds: 1),
      );
      final edit = CaptionProject(layers: [title]);
      await projects.writeProject(source.fileKey, edit);
      final previous = projects.projects.value[source.fileKey]!;
      final clip = store.annotatedClips.value.single;
      await projects.writeProject(
        source.fileKey,
        CaptionProject(
          projectId: edit.projectId,
          layers: [title],
          sourceMuted: true,
        ),
      );
      await expectLater(
        store.removeFromCatalog(
          clip,
          expectedProjectUpdatedAtUs: previous.updatedAtUs,
        ),
        throwsStateError,
      );
      expect((await projects.readProject(source.fileKey))!.sourceMuted, isTrue);
      expect((await store.loadSnapshot()).clips[source.fileKey]!.rating, 9);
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
