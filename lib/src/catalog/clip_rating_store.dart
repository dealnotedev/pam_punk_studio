import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../media/video_engine.dart';
import 'clip_file_key.dart';
import 'clip_tags.dart';

typedef ClipCatalogMetadata = ({int? rating, List<String> tags});

/// The file version and video properties captured when the clip was opened.
class ClipRatingSource {
  ClipRatingSource({
    required this.video,
    required this.sizeBytes,
    required this.modifiedAt,
  }) : path = absoluteClipPath(video.path);

  final VideoInfo video;
  final String path;
  final int sizeBytes;
  final DateTime modifiedAt;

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
    );
  }
}

/// Stores ratings, tags and the probed properties of annotated clips.
class ClipRatingStore {
  ClipRatingStore({this._factory, this._databasePath});

  final DatabaseFactory? _factory;
  final String? _databasePath;
  final _ratings = ValueNotifier<Map<ClipFileKey, int>>(const {});
  Map<ClipFileKey, String> _ratedClipPaths = const {};
  final _tags = ValueNotifier<Map<ClipFileKey, List<String>>>(const {});
  Database? _database;
  Future<void> _pending = Future<void>.value();
  Future<void>? _closing;

  static final _defaultFactory = _initializeFactory();

  /// A snapshot of the persisted ratings, keyed by file version.
  ValueListenable<Map<ClipFileKey, int>> get ratings => _ratings;

  /// Original file paths for the current [ratings] snapshot.
  Map<ClipFileKey, String> ratedClipPaths() => _ratedClipPaths;

  /// A snapshot of the persisted tags in display order, keyed by file version.
  ValueListenable<Map<ClipFileKey, List<String>>> get tags => _tags;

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
        ''', _sourceKey(source));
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
      final rating = await db.transaction((txn) async {
        final row = await _findClip(txn, source);
        final rating = row?['rating'] == stars ? null : stars;
        final values = _videoProperties(source)..['rating'] = rating;
        if (row == null) {
          await txn.insert('clips', values);
        } else {
          await txn.update(
            'clips',
            values,
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
        return rating;
      });
      final key = source.fileKey;
      if (_ratings.value[key] != rating) {
        final updatedRatings = Map<ClipFileKey, int>.of(_ratings.value);
        final updatedPaths = Map<ClipFileKey, String>.of(_ratedClipPaths);
        if (rating == null) {
          updatedRatings.remove(key);
          updatedPaths.remove(key);
        } else {
          updatedRatings[key] = rating;
          updatedPaths[key] = source.path;
        }
        _ratedClipPaths = Map.unmodifiable(updatedPaths);
        _ratings.value = Map.unmodifiable(updatedRatings);
      }
      return rating;
    });
  }

  /// Replaces only the tags and returns the names saved in display order.
  Future<List<String>> saveTags(ClipRatingSource source, List<String> tags) {
    final names = normalizeClipTags(tags);
    return _useDatabase((db) async {
      final saved = await db.transaction((txn) async {
        final row = await _findClip(txn, source);
        if (row == null && names.isEmpty) return const <String>[];
        final clipId =
            row?['id'] as int? ??
            await txn.insert('clips', _videoProperties(source));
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
        final rows = await txn.rawQuery(
          '''
          SELECT tags.name FROM clip_tags
          JOIN tags ON tags.id = clip_tags.tag_id
          WHERE clip_tags.clip_id = ? ORDER BY clip_tags.position
        ''',
          [clipId],
        );
        return _tagNames(rows);
      });
      final key = source.fileKey;
      if (!listEquals(_tags.value[key] ?? const [], saved)) {
        final updatedTags = Map<ClipFileKey, List<String>>.of(_tags.value);
        if (saved.isEmpty) {
          updatedTags.remove(key);
        } else {
          updatedTags[key] = saved;
        }
        _tags.value = Map.unmodifiable(updatedTags);
      }
      return saved;
    });
  }

  static List<String> _tagNames(List<Map<String, Object?>> rows) =>
      List.unmodifiable(rows.map((row) => row['name']).whereType<String>());

  static List<Object> _sourceKey(ClipRatingSource source) => [
    source.fileKey.pathKey,
    source.fileKey.sizeBytes,
    source.fileKey.modifiedAtUs,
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
    ClipRatingSource source,
  ) async {
    final rows = await database.query(
      'clips',
      columns: ['id', 'rating'],
      where: 'path_key = ? AND size_bytes = ? AND modified_at_us = ?',
      whereArgs: _sourceKey(source),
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
    }
  });

  Future<Database> _open() async {
    final path = _databasePath ?? await _defaultDatabasePath();
    final database = await (_factory ?? _defaultFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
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
            UNIQUE (path_key, size_bytes, modified_at_us)
          )
          ''');
          await _createTagsSchema(db);
        },
      ),
    );
    try {
      final ratingRows = await database.query(
        'clips',
        columns: ['path', 'path_key', 'size_bytes', 'modified_at_us', 'rating'],
        where: 'rating IS NOT NULL',
      );
      final tagRows = await database.rawQuery('''
        SELECT clips.path_key, clips.size_bytes, clips.modified_at_us, tags.name
        FROM clip_tags
        JOIN clips ON clips.id = clip_tags.clip_id
        JOIN tags ON tags.id = clip_tags.tag_id
        ORDER BY clip_tags.clip_id, clip_tags.position
      ''');
      final tags = <ClipFileKey, List<String>>{};
      for (final row in tagRows) {
        final names = tags.putIfAbsent(_fileKeyFromRow(row), () => []);
        names.add(row['name'] as String);
      }
      _ratedClipPaths = Map.unmodifiable({
        for (final row in ratingRows)
          _fileKeyFromRow(row): row['path'] as String,
      });
      _ratings.value = Map.unmodifiable({
        for (final row in ratingRows)
          _fileKeyFromRow(row): row['rating'] as int,
      });
      _tags.value = Map.unmodifiable({
        for (final entry in tags.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      });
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
