import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../media/video_engine.dart';
import 'clip_file_key.dart';
import 'clip_tags.dart';

typedef ClipCatalogMetadata = ({int? rating, List<String> tags});

typedef CatalogClip = ({
  int id,
  String path,
  ClipFileKey key,
  int? createdAtUs,
  int? rating,
  List<String> tags,
  DateTime? recycledAt,
});

class CatalogRelinkConflict implements Exception {
  const CatalogRelinkConflict(this.path);

  final String path;
}

/// The file version and video properties captured when the clip was opened.
class ClipRatingSource {
  ClipRatingSource({
    required this.video,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.createdAt,
  }) : path = absoluteClipPath(video.path);

  final VideoInfo video;
  final String path;
  final int sizeBytes;
  final DateTime modifiedAt;
  final DateTime createdAt;

  late final fileKey = clipFileKey(path, sizeBytes, modifiedAt);

  String get pathKey => fileKey.pathKey;

  static Future<ClipRatingSource> fromVideo(VideoInfo video) async {
    final file = File(video.path).absolute;
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('Video file unavailable', file.path);
    }
    return ClipRatingSource(
      video: video,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
      createdAt: stat.changed,
    );
  }
}

/// Stores ratings, tags and the probed properties of annotated clips.
class ClipRatingStore {
  ClipRatingStore({this._factory, this._databasePath});

  final DatabaseFactory? _factory;
  final String? _databasePath;
  final _ratings = ValueNotifier<Map<ClipFileKey, int>>(const {});
  Map<ClipFileKey, String> _catalogClipPaths = const {};
  final _tags = ValueNotifier<Map<ClipFileKey, List<String>>>(const {});
  final _annotatedClips = ValueNotifier<List<CatalogClip>>(const []);
  final _clipsByKey = <ClipFileKey, CatalogClip>{};
  Database? _database;
  Future<void> _pending = Future<void>.value();
  Future<void>? _closing;

  static final _defaultFactory = _initializeFactory();

  /// A snapshot of the persisted ratings, keyed by file version.
  ValueListenable<Map<ClipFileKey, int>> get ratings => _ratings;

  /// Original paths for rated or tagged clips, including files opened directly.
  Map<ClipFileKey, String> catalogClipPaths() => _catalogClipPaths;

  /// A snapshot of the persisted tags in display order, keyed by file version.
  ValueListenable<Map<ClipFileKey, List<String>>> get tags => _tags;

  /// Rated or tagged clips, including those sent to the Recycle Bin.
  ValueListenable<List<CatalogClip>> get annotatedClips => _annotatedClips;

  Future<void> get pendingWrite => _pending;

  Future<void> ensureOpen() => _useDatabase((_) async {});

  static DatabaseFactory _initializeFactory() {
    sqfliteFfiInit();
    return databaseFactoryFfi;
  }

  Future<ClipCatalogMetadata> readMetadata(ClipRatingSource source) =>
      _useDatabase((db) async {
        final rows = await db.rawQuery('''
          SELECT clips.rating, tags.name
          FROM clips
          LEFT JOIN clip_tags ON clip_tags.clip_id = clips.id
          LEFT JOIN tags ON tags.id = clip_tags.tag_id
          WHERE clips.path_key = ? AND clips.size_bytes = ?
            AND clips.modified_at_us = ?
          ORDER BY clip_tags.position
        ''', _keyArguments(source.fileKey));
        return (
          rating: rows.firstOrNull?['rating'] as int?,
          tags: _tagNames(rows),
        );
      });

  /// Lists reusable tags by clip count, including tags with no current clips.
  Future<List<ClipTagSuggestion>> readTagSuggestions() => _useDatabase((
    db,
  ) async {
    final rows = await db.rawQuery('''
          SELECT tags.name, COUNT(clip_tags.clip_id) AS usage_count
          FROM tags
          LEFT JOIN clip_tags ON clip_tags.tag_id = tags.id
          GROUP BY tags.id
          ORDER BY usage_count DESC, tags.name_key
        ''');
    return List.unmodifiable([
      for (final row in rows)
        (name: row['name'] as String, usageCount: row['usage_count'] as int),
    ]);
  });

  /// Returns the new rating after the transaction has committed.
  Future<int?> toggleRating(ClipRatingSource source, int stars) async {
    RangeError.checkValueInInterval(stars, 1, 10, 'stars');
    return _useDatabase((db) async {
      final clip = await db.transaction((txn) async {
        final row = await _findClip(txn, source.fileKey);
        final rating = row?['rating'] == stars ? null : stars;
        final values = _videoProperties(source)..['rating'] = rating;
        final id = row?['id'] as int? ?? await txn.insert('clips', values);
        if (row != null) {
          await txn.update('clips', values, where: 'id = ?', whereArgs: [id]);
        }
        return _readAnnotation(txn, id);
      });
      _replaceAnnotation(source.fileKey, clip);
      return clip?.rating;
    });
  }

  /// Replaces only the tags and returns the names saved in display order.
  Future<List<String>> saveTags(ClipRatingSource source, List<String> tags) {
    final names = normalizeClipTags(tags);
    return _useDatabase((db) async {
      final clip = await db.transaction((txn) async {
        final row = await _findClip(txn, source.fileKey);
        if (row == null && names.isEmpty) return null;
        final clipId =
            row?['id'] as int? ??
            await txn.insert('clips', _videoProperties(source));
        final createdAtUs = source.createdAt.microsecondsSinceEpoch;
        if (row != null && row['created_at_us'] != createdAtUs) {
          await txn.update(
            'clips',
            {'created_at_us': createdAtUs},
            where: 'id = ?',
            whereArgs: [clipId],
          );
        }
        await txn.delete(
          'clip_tags',
          where: 'clip_id = ?',
          whereArgs: [clipId],
        );
        final batch = txn.batch();
        for (final (position, name) in names.indexed) {
          final key = clipTagKey(name);
          batch.execute(
            '''
            INSERT INTO tags (name, name_key) VALUES (?, ?)
            ON CONFLICT(name_key) DO NOTHING
          ''',
            [name, key],
          );
          batch.execute(
            '''
            INSERT INTO clip_tags (clip_id, tag_id, position)
            SELECT ?, id, ? FROM tags WHERE name_key = ?
          ''',
            [clipId, position, key],
          );
        }
        await batch.commit(noResult: true);
        return _readAnnotation(txn, clipId);
      });
      _replaceAnnotation(source.fileKey, clip);
      return clip?.tags ?? const [];
    });
  }

  /// Records a successful Recycle Bin move for this file version.
  Future<void> markRecycled(ClipFileKey key) => _useDatabase((db) async {
    final clip = await db.transaction((txn) async {
      final row = await _findClip(txn, key);
      if (row == null) return null;
      final id = row['id'] as int;
      await txn.update(
        'clips',
        {'recycled_at_us': DateTime.now().microsecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );
      return _readAnnotation(txn, id);
    });
    _replaceAnnotation(key, clip);
  });

  /// Fills creation times for legacy entries whose file versions were verified.
  Future<void> backfillCreationTimes(Map<CatalogClip, int> creationTimes) =>
      _useDatabase((db) async {
        final updated = await db.transaction((txn) async {
          final annotations = <CatalogClip>[];
          for (final MapEntry(key: clip, value: createdAtUs)
              in creationTimes.entries) {
            final count = await txn.update(
              'clips',
              {'created_at_us': createdAtUs},
              where: 'id = ? AND $_keyMatch AND created_at_us IS NULL',
              whereArgs: [clip.id, ..._keyArguments(clip.key)],
            );
            if (count == 0) continue;
            if (await _readAnnotation(txn, clip.id) case final saved?) {
              annotations.add(saved);
            }
          }
          return annotations;
        });
        for (final clip in updated) {
          _updateAnnotation(clip.key, clip);
        }
        if (updated.isNotEmpty) _publishAnnotations();
      });

  /// Clears the marker observed before verifying that the file was restored.
  Future<void> clearRecycled(CatalogClip clip) => _useDatabase((db) async {
    if (clip.recycledAt == null) return;
    final restored = await db.transaction((txn) async {
      final count = await txn.update(
        'clips',
        {'recycled_at_us': null},
        where: _clipMatch(clip),
        whereArgs: _clipArguments(clip),
      );
      return count == 0 ? null : _readAnnotation(txn, clip.id);
    });
    if (restored != null) _replaceAnnotation(clip.key, restored);
  });

  /// Attaches this clip's annotations to a replacement file version.
  Future<void> relink(CatalogClip clip, ClipRatingSource source) =>
      _useDatabase((db) async {
        final relinked = await db.transaction((txn) async {
          final destination = await _findClip(txn, source.fileKey);
          if (destination case {'id': final int id} when id != clip.id) {
            if (await _readAnnotation(txn, id) != null) {
              throw CatalogRelinkConflict(source.path);
            }
            await txn.delete('clips', where: 'id = ?', whereArgs: [id]);
          }
          final count = await txn.update(
            'clips',
            _videoProperties(source)..['recycled_at_us'] = null,
            where: _clipMatch(clip),
            whereArgs: _clipArguments(clip),
          );
          if (count == 0) throw StateError('The catalog entry has changed.');
          return _readAnnotation(txn, clip.id);
        });
        _replaceAnnotation(clip.key, relinked);
      });

  /// Removes the catalog record and its tag links.
  Future<void> removeFromCatalog(CatalogClip clip) => _useDatabase((db) async {
    final count = await db.delete(
      'clips',
      where: _clipMatch(clip),
      whereArgs: _clipArguments(clip),
    );
    if (count == 0) throw StateError('The catalog entry has changed.');
    _replaceAnnotation(clip.key, null);
  });

  void _replaceAnnotation(ClipFileKey key, CatalogClip? clip) {
    if (_updateAnnotation(key, clip)) _publishAnnotations();
  }

  bool _updateAnnotation(ClipFileKey key, CatalogClip? clip) {
    final previous = _clipsByKey[key];
    if (clip != null &&
        previous != null &&
        listEquals(clip.tags, previous.tags)) {
      clip = (
        id: clip.id,
        path: clip.path,
        key: clip.key,
        createdAtUs: clip.createdAtUs,
        rating: clip.rating,
        tags: previous.tags,
        recycledAt: clip.recycledAt,
      );
    }
    if (previous == clip) return false;
    if (clip == null || clip.key != key) _clipsByKey.remove(key);
    if (clip != null) _clipsByKey[clip.key] = clip;
    return true;
  }

  void _publishAnnotations() {
    final clips = _clipsByKey.values;
    final ratings = <ClipFileKey, int>{};
    final paths = <ClipFileKey, String>{};
    final tags = <ClipFileKey, List<String>>{};
    for (final clip in clips) {
      paths[clip.key] = clip.path;
      if (clip.rating case final int rating) {
        ratings[clip.key] = rating;
      }
      if (clip.tags.isNotEmpty) tags[clip.key] = clip.tags;
    }
    _catalogClipPaths = Map.unmodifiable(paths);
    if (!mapEquals(_ratings.value, ratings)) {
      _ratings.value = Map.unmodifiable(ratings);
    }
    if (!mapEquals(_tags.value, tags)) _tags.value = Map.unmodifiable(tags);
    _annotatedClips.value = List.unmodifiable(clips);
  }

  static Future<CatalogClip?> _readAnnotation(
    DatabaseExecutor database,
    int id,
  ) async => (await _readAnnotations(database, id: id)).firstOrNull;

  static Future<List<CatalogClip>> _readAnnotations(
    DatabaseExecutor database, {
    int? id,
  }) async {
    final rows = await database.rawQuery(
      '''
      SELECT clips.id, clips.path, clips.path_key, clips.size_bytes,
        clips.modified_at_us, clips.created_at_us, clips.rating,
        clips.recycled_at_us, tags.name
      FROM clips
      LEFT JOIN clip_tags ON clip_tags.clip_id = clips.id
      LEFT JOIN tags ON tags.id = clip_tags.tag_id
      WHERE (clips.rating IS NOT NULL OR clip_tags.clip_id IS NOT NULL)
        ${id == null ? '' : 'AND clips.id = ?'}
      ORDER BY clips.id, clip_tags.position
    ''',
      [?id],
    );
    final byClip = <int, List<Map<String, Object?>>>{};
    for (final row in rows) {
      byClip.putIfAbsent(row['id'] as int, () => []).add(row);
    }
    return [for (final group in byClip.values) _annotationFromRows(group)];
  }

  static CatalogClip _annotationFromRows(List<Map<String, Object?>> rows) {
    final first = rows.first;
    final recycledAtUs = first['recycled_at_us'] as int?;
    return (
      id: first['id'] as int,
      path: first['path'] as String,
      key: _fileKeyFromRow(first),
      createdAtUs: first['created_at_us'] as int?,
      rating: first['rating'] as int?,
      tags: _tagNames(rows),
      recycledAt: recycledAtUs == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(recycledAtUs, isUtc: true),
    );
  }

  static List<String> _tagNames(List<Map<String, Object?>> rows) =>
      List.unmodifiable(rows.map((row) => row['name']).whereType<String>());

  static const _keyMatch =
      'path_key = ? AND size_bytes = ? AND modified_at_us = ?';

  static String _clipMatch(CatalogClip clip) =>
      'id = ? AND $_keyMatch AND '
      '${clip.recycledAt == null ? 'recycled_at_us IS NULL' : 'recycled_at_us = ?'}';

  static List<Object> _keyArguments(ClipFileKey key) => [
    key.pathKey,
    key.sizeBytes,
    key.modifiedAtUs,
  ];

  static List<Object> _clipArguments(CatalogClip clip) => [
    clip.id,
    ..._keyArguments(clip.key),
    ?clip.recycledAt?.microsecondsSinceEpoch,
  ];

  static ClipFileKey _fileKeyFromRow(Map<String, Object?> row) => (
    pathKey: row['path_key'] as String,
    sizeBytes: row['size_bytes'] as int,
    modifiedAtUs: row['modified_at_us'] as int,
  );

  static Map<String, Object?> _videoProperties(ClipRatingSource source) {
    final video = source.video;
    return {
      'path': source.path,
      'path_key': source.pathKey,
      'size_bytes': source.sizeBytes,
      'modified_at_us': source.modifiedAt.microsecondsSinceEpoch,
      'created_at_us': source.createdAt.microsecondsSinceEpoch,
      'duration_us': video.duration.inMicroseconds,
      'display_width': video.frameSize?.width,
      'display_height': video.frameSize?.height,
      'coded_width': video.codedFrameSize?.width,
      'coded_height': video.codedFrameSize?.height,
      'average_fps': video.averageFrameRate,
      'video_bitrate_bps': video.sourceVideoBitRate,
      'video_codec': video.videoCodec,
      'has_audio': video.hasAudio ? 1 : 0,
      'rotation_degrees': video.rotation,
    };
  }

  Future<Map<String, Object?>?> _findClip(
    DatabaseExecutor database,
    ClipFileKey key,
  ) async {
    final rows = await database.query(
      'clips',
      columns: ['id', 'rating', 'created_at_us'],
      where: _keyMatch,
      whereArgs: _keyArguments(key),
    );
    return rows.firstOrNull;
  }

  Future<T> _useDatabase<T>(Future<T> Function(Database) operation) {
    if (_closing != null) {
      return Future.error(StateError('The catalog is closed.'));
    }
    final result = _pending.then((_) async {
      final database = _database ??= await _open();
      return operation(database);
    });
    // Complete pending work in order and allow retries after a failed write.
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> close() => _closing ??= _pending.then((_) async {
    try {
      await _database?.close();
    } finally {
      _database = null;
      _ratings.dispose();
      _tags.dispose();
      _annotatedClips.dispose();
    }
  });

  Future<Database> _open() async {
    final path = _databasePath ?? await _defaultDatabasePath();
    final database = await (_factory ?? _defaultFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        singleInstance: false,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          await db.rawQuery('PRAGMA busy_timeout = 2000');
        },
        onDowngrade: (_, current, supported) => throw UnsupportedError(
          'Catalog version $current is newer than version $supported supported by this app.',
        ),
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await _createTagsSchema(db);
          if (oldVersion < 3) {
            await db.execute(
              'ALTER TABLE clips ADD COLUMN recycled_at_us INTEGER',
            );
          }
          if (oldVersion < 4) {
            await db.execute(
              'ALTER TABLE clips ADD COLUMN created_at_us INTEGER',
            );
          }
        },
        onCreate: (db, _) async {
          await db.execute('''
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
            recycled_at_us INTEGER,
            created_at_us INTEGER,
            UNIQUE (path_key, size_bytes, modified_at_us)
          )
          ''');
          await _createTagsSchema(db);
        },
      ),
    );
    try {
      for (final clip in await _readAnnotations(database)) {
        _clipsByKey[clip.key] = clip;
      }
      _publishAnnotations();
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  static Future<void> _createTagsSchema(Database db) async {
    await db.execute('''
      CREATE TABLE tags (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        name_key TEXT NOT NULL UNIQUE
      )
    ''');
    await db.execute('''
      CREATE TABLE clip_tags (
        clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        PRIMARY KEY (clip_id, tag_id),
        UNIQUE (clip_id, position)
      )
    ''');
    await db.execute('CREATE INDEX clip_tags_by_tag ON clip_tags (tag_id)');
  }

  static Future<String> _defaultDatabasePath() async {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) {
      throw const FileSystemException(
        'Local application data folder unavailable',
      );
    }
    final folder = Directory.fromUri(
      Directory(localAppData).absolute.uri.resolve('Pam%20Punk%20Studio/'),
    );
    await folder.create(recursive: true);
    return File.fromUri(folder.uri.resolve('catalog.sqlite')).path;
  }
}
