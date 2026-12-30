import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../media/video_engine.dart';
import 'catalog_clip.dart';
import 'catalog_database.dart';
import 'catalog_snapshot.dart';
import 'clip_file_check.dart';
import 'clip_file_key.dart';
import 'clip_tags.dart';
import 'project_summary.dart';

export 'catalog_clip.dart' show CatalogClip;

part 'catalog_cleanup.dart';

typedef ClipCatalogMetadata = ({int? rating, List<String> tags});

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

/// Stores recording history, ratings and tags.
class ClipRatingStore {
  ClipRatingStore({DatabaseFactory? factory, String? databasePath})
    : database = CatalogDatabase(factory: factory, databasePath: databasePath);

  final CatalogDatabase database;
  final _ratings = ValueNotifier<Map<ClipFileKey, int>>(const {});
  Map<ClipFileKey, String> _catalogClipPaths = const {};
  final _tags = ValueNotifier<Map<ClipFileKey, List<String>>>(const {});
  final _annotatedClips = ValueNotifier<List<CatalogClip>>(const []);
  final _clipsByKey = <ClipFileKey, CatalogClip>{};
  Set<ClipFileKey>? _viewed;
  int? _snapshotVersion;
  final _viewedChanges = ValueNotifier<Map<ClipFileKey, bool>>(const {});
  final _pendingViews = <ClipFileKey, bool>{};
  int _batchDepth = 0;
  bool _annotationsChanged = false;
  Map<String, String>? _tagNamesByKey;
  bool _annotationsLoaded = false;
  Future<void>? _closing;

  /// A snapshot of the persisted ratings, keyed by file version.
  ValueListenable<Map<ClipFileKey, int>> get ratings => _ratings;

  /// Original paths for rated or tagged clips, including files opened directly.
  Map<ClipFileKey, String> catalogClipPaths() => _catalogClipPaths;

  /// A snapshot of the persisted tags in display order, keyed by file version.
  ValueListenable<Map<ClipFileKey, List<String>>> get tags => _tags;

  /// Rated or tagged clips, including those sent to the Recycle Bin.
  ValueListenable<List<CatalogClip>> get annotatedClips => _annotatedClips;

  Future<void> get pendingWrite => database.pendingWrite;

  Future<void> ensureOpen() => _useDatabase((_) async {});

  /// The gallery keeps its lookup indexes after the startup snapshot is released.
  bool get hasSnapshot => _viewed != null;
  bool? wasViewed(ClipFileKey key) => _viewed?.contains(key);

  // SQLite changes this connection's data version only for external commits.
  static Future<int> _dataVersion(DatabaseExecutor db) async =>
      (await db.rawQuery('PRAGMA data_version')).single.values.single as int;

  Future<bool> snapshotNeedsRefresh() => database.use(
    (db) async =>
        _snapshotVersion == null || await _dataVersion(db) != _snapshotVersion,
  );

  /// Committed local changes, including relinks with no rating or tags.
  ValueListenable<Map<ClipFileKey, bool>> get viewedChanges => _viewedChanges;

  /// Relinks commit independently. Notify the gallery once so it does not
  /// rescan every remaining source after each successful match.
  Future<T> batchNotifications<T>(Future<T> Function() work) async {
    _batchDepth++;
    try {
      return await work();
    } finally {
      if (--_batchDepth == 0) {
        if (_pendingViews.isNotEmpty) {
          final changes = Map<ClipFileKey, bool>.unmodifiable(_pendingViews);
          _pendingViews.clear();
          _viewedChanges.value = changes;
        }
        if (_annotationsChanged) {
          _annotationsChanged = false;
          _publishAnnotations();
        }
      }
    }
  }

  void _updateViewed(Map<ClipFileKey, bool> changes) {
    if (changes.isEmpty) return;
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value) {
        _viewed?.add(key);
      } else {
        _viewed?.remove(key);
      }
    }
    if (_batchDepth > 0) {
      _pendingViews.addAll(changes);
    } else {
      _viewedChanges.value = Map.unmodifiable(changes);
    }
  }

  Future<CatalogSnapshot> loadSnapshot({
    void Function(CatalogSnapshot)? applyProjects,
  }) => database.use((db) async {
    final (snapshot, version) = await db.transaction(
      (txn) async => (await CatalogSnapshot.read(txn), await _dataVersion(txn)),
      exclusive: false,
    );
    // Publish inside the catalog queue so a newer local write always wins.
    _snapshotVersion = version;
    _viewed = snapshot.clips.keys.toSet()..removeAll(snapshot.unviewed);
    _tagNamesByKey = Map.of(snapshot.tagNamesByKey);
    _annotationsLoaded = true;
    _clipsByKey.removeWhere((key, _) => !snapshot.clips.containsKey(key));
    for (final clip in snapshot.clips.values) {
      if (clip.rating != null || clip.tags.isNotEmpty) {
        _updateAnnotation(clip.key, clip);
      } else {
        _clipsByKey.remove(clip.key);
      }
    }
    _publishAnnotations();
    applyProjects?.call(snapshot);
    return snapshot;
  });

  // Keep candidates on the outside of the join. Each one has a direct
  // lookup in the unique (path_key, size_bytes, modified_at_us) index.
  static String _candidateKeys(int count) =>
      '''
    WITH candidates(path_key, size_bytes, modified_at_us) AS (
      VALUES ${List.filled(count, '(?, ?, ?)').join(', ')}
    )
  ''';

  // Keep three SQL parameters per key below SQLite's variable limit.
  static Iterable<Iterable<ClipFileKey>> _keyBatches(
    List<ClipFileKey> keys,
  ) sync* {
    const batchSize = 300;
    for (var start = 0; start < keys.length; start += batchSize) {
      yield keys.skip(start).take(batchSize);
    }
  }

  @visibleForTesting
  static String viewedSql(int count) =>
      '''
    ${_candidateKeys(count)}
    SELECT path_key, size_bytes, modified_at_us
    FROM candidates CROSS JOIN clips
    USING (path_key, size_bytes, modified_at_us)
    WHERE clips.viewed = 1
  ''';

  Future<Set<ClipFileKey>> readViewed(List<ClipFileKey> keys) async {
    // Yield the shared connection between batches.
    final matches = <ClipFileKey>{};
    for (final batch in _keyBatches(keys)) {
      final rows = await database.use(
        (db) => db.rawQuery(
          viewedSql(batch.length),
          batch.expand(_keyArguments).toList(),
        ),
      );
      matches.addAll(rows.map(clipFileKeyFromRow));
    }
    return matches;
  }

  /// Include cuts and crop-only projects that don't appear in the gallery.
  Future<Map<ClipFileKey, ProjectSummary>> readProjects(
    Iterable<ClipFileKey> keys,
  ) async {
    final projects = <ClipFileKey, ProjectSummary>{};
    for (final batch in _keyBatches(keys.toSet().toList())) {
      projects.addAll(
        await database.use((db) => ProjectSummary.read(db, batch)),
      );
    }
    return projects;
  }

  /// Even a project with no layers can have a saved cut, crop or audio setting.
  static const _historyOnlySql = '''
    rating IS NULL
    AND NOT EXISTS (SELECT 1 FROM clip_tags WHERE clip_id = clips.id)
    AND NOT EXISTS (
      SELECT 1 FROM projects p
      WHERE p.path_key = clips.path_key AND p.size_bytes = clips.size_bytes
        AND p.modified_at_us = clips.modified_at_us
    )
  ''';

  /// A successful open also confirms a restoration after the first gallery scan.
  /// Missing clips manage their own Recycle Bin markers.
  Future<void> markViewed(ClipRatingSource source) => database.use((db) async {
    final values = _videoProperties(source);
    await db.transaction((txn) async {
      await txn.rawInsert('''
        INSERT INTO clips (${values.keys.join(', ')})
        VALUES (${List.filled(values.length, '?').join(', ')})
        ON CONFLICT(path_key, size_bytes, modified_at_us) DO UPDATE
        SET viewed = 1 WHERE viewed = 0
      ''', values.values.toList());
      await txn.rawUpdate('''
        UPDATE clips SET absent_since_us = NULL, recycled_at_us = NULL
        WHERE $_keyMatch
          AND (absent_since_us IS NOT NULL OR recycled_at_us IS NOT NULL)
          AND $_historyOnlySql
      ''', _keyArguments(source.fileKey));
    });
    _updateViewed({source.fileKey: true});
  });

  /// Clips without a catalog entry are already new. Keep any saved details.
  Future<void> markNew(ClipFileKey key) => database.use((db) async {
    await db.update(
      'clips',
      {'viewed': 0},
      where: '$_keyMatch AND viewed = 1',
      whereArgs: _keyArguments(key),
    );
    _updateViewed({key: false});
  });

  Future<ClipCatalogMetadata> readMetadata(ClipRatingSource source) =>
      _useDatabase((db) async {
        if (_viewed != null) {
          final clip = _clipsByKey[source.fileKey];
          return (rating: clip?.rating, tags: clip?.tags ?? const <String>[]);
        }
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
    if (_tagNamesByKey case final names?) {
      final counts = <String, int>{};
      for (final tags in _tags.value.values) {
        for (final name in tags) {
          counts.update(
            clipTagKey(name),
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
      }
      final suggestions = [
        for (final entry in names.entries)
          (name: entry.value, usageCount: counts[entry.key] ?? 0),
      ]..sort(compareClipTagUsage);
      return List.unmodifiable(suggestions);
    }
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
      final (viewed, clip) = await db.transaction((txn) async {
        final row = await _findClip(txn, source.fileKey);
        final rating = row?['rating'] == stars ? null : stars;
        final values = _videoProperties(source)..['rating'] = rating;
        final id = row?['id'] as int? ?? await txn.insert('clips', values);
        if (row != null) {
          await txn.update('clips', values, where: 'id = ?', whereArgs: [id]);
        }
        return (row?['viewed'] != 0, await _readAnnotation(txn, id));
      });
      _updateViewed({source.fileKey: viewed});
      _replaceAnnotation(source.fileKey, clip);
      return clip?.rating;
    });
  }

  /// Replaces only the tags and returns the names saved in display order.
  /// [markViewed] applies only when creating a new catalog entry.
  Future<List<String>> saveTags(
    ClipRatingSource source,
    List<String> tags, {
    bool markViewed = true,
  }) {
    final names = normalizeClipTags(tags);
    return _useDatabase((db) async {
      final (viewed, clip) = await db.transaction((txn) async {
        final row = await _findClip(txn, source.fileKey);
        if (row == null && names.isEmpty) return (false, null);
        final clipId =
            row?['id'] as int? ??
            await txn.insert('clips', {
              ..._videoProperties(source),
              'viewed': markViewed ? 1 : 0,
            });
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
        return (
          row == null ? markViewed : row['viewed'] == 1,
          await _readAnnotation(txn, clipId),
        );
      });
      _updateViewed({source.fileKey: viewed});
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
        {
          'recycled_at_us': DateTime.now().microsecondsSinceEpoch,
          'absent_since_us': null,
        },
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
            final id = clip.id;
            if (id == null) continue;
            final count = await txn.update(
              'clips',
              {'created_at_us': createdAtUs},
              where: 'id = ? AND $_keyMatch AND created_at_us IS NULL',
              whereArgs: [id, ..._keyArguments(clip.key)],
            );
            if (count == 0) continue;
            if (await _readAnnotation(txn, id) case final saved?) {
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
    final id = clip.id;
    if (id == null || clip.recycledAt == null) return;
    final restored = await db.transaction((txn) async {
      final count = await txn.update(
        'clips',
        {'recycled_at_us': null},
        where: _clipMatch(clip),
        whereArgs: _clipArguments(clip),
      );
      return count == 0 ? null : _readAnnotation(txn, id);
    });
    if (restored != null) _replaceAnnotation(clip.key, restored);
  });

  /// Move the exact recording version without opening it or decoding its edits.
  /// A copy across volumes can change the timestamps used by the catalog.
  Future<ClipFileKey> moveRecording(
    ClipFileKey from,
    String destinationPath,
    FileStat destinationStat,
  ) => _useDatabase((db) async {
    final path = absoluteClipPath(destinationPath);
    if (destinationStat.type != FileSystemEntityType.file ||
        destinationStat.size != from.sizeBytes) {
      throw FileSystemException('Moved recording unavailable or changed', path);
    }
    final to = clipFileKey(
      path,
      destinationStat.size,
      destinationStat.modified,
    );
    if (from == to) return to;

    final (viewed, annotation) = await db.transaction((txn) async {
      // Even an unopened recording must not inherit another clip's edits.
      final destination = _keyArguments(to);
      final projects = await txn.query(
        'projects',
        columns: ['project_id'],
        where: _keyMatch,
        whereArgs: destination,
      );
      if (projects.isNotEmpty) throw CatalogRelinkConflict(path);
      await txn.delete(
        'clips',
        where: '$_keyMatch AND $_historyOnlySql',
        whereArgs: destination,
      );
      if (await _findClip(txn, to) != null) throw CatalogRelinkConflict(path);

      final version = {
        'path_key': to.pathKey,
        'size_bytes': to.sizeBytes,
        'modified_at_us': to.modifiedAtUs,
      };
      await txn.update(
        'projects',
        version,
        where: _keyMatch,
        whereArgs: _keyArguments(from),
      );
      final row = await _findClip(txn, from);
      if (row == null) return (false, null);
      final id = row['id'] as int;
      await txn.update(
        'clips',
        {
          ...version,
          'path': path,
          'created_at_us': destinationStat.changed.microsecondsSinceEpoch,
          'recycled_at_us': null,
          'absent_since_us': null,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      return (row['viewed'] == 1, await _readAnnotation(txn, id));
    });
    _updateViewed({from: false, to: viewed});
    final removed = _updateAnnotation(from, null);
    if (_updateAnnotation(to, annotation) || removed) _publishAnnotations();
    return to;
  });

  /// Combines both recordings' saved tags and keeps the higher rating.
  /// [relinkProject] moves any edits in the same transaction as the tags
  /// and reports whether the original recording had a project.
  Future<void> relink(
    CatalogClip clip,
    ClipRatingSource source, {
    Future<bool> Function(Transaction txn)? relinkProject,
  }) => _useDatabase((db) async {
    final (viewed, relinked) = await db.transaction((txn) async {
      // Read both rows under the same lock. Either rating or tag list may
      // have changed since the gallery first displayed the missing clip.
      final original = await _findClip(txn, clip.key);
      if (original?['id'] != clip.id) {
        throw StateError('The catalog entry has changed.');
      }
      final destination = await _findClip(txn, source.fileKey);
      final destinationId = destination?['id'] as int?;
      final id = clip.id ?? destinationId;
      final hadProject = await relinkProject?.call(txn);
      if (clip.id == null && hadProject != true) {
        throw StateError('The catalog entry has changed.');
      }
      // A project can exist without either recording having been viewed.
      if (id == null) return (false, null);
      final viewed = original?['viewed'] == 1 || destination?['viewed'] == 1;
      final values = _videoProperties(source)
        ..['viewed'] = viewed ? 1 : 0
        ..['recycled_at_us'] = null
        ..['absent_since_us'] = null;
      if (destinationId != null && destinationId != id) {
        final rating = destination?['rating'] as int?;
        final previous = original?['rating'] as int?;
        if (rating != null && (previous == null || rating > previous)) {
          values['rating'] = rating;
        }
        await _mergeClipTags(txn, id, destinationId);
        await txn.delete('clips', where: 'id = ?', whereArgs: [destinationId]);
      }
      final count = await txn.update(
        'clips',
        values,
        where: clip.id == null ? 'id = ?' : _clipMatch(clip),
        whereArgs: clip.id == null ? [id] : _clipArguments(clip),
      );
      if (count == 0) throw StateError('The catalog entry has changed.');
      return (viewed, await _readAnnotation(txn, id));
    });
    _updateViewed({clip.key: false, source.fileKey: viewed});
    final removed =
        clip.key != source.fileKey && _updateAnnotation(clip.key, null);
    if (_updateAnnotation(source.fileKey, relinked) || removed) {
      _publishAnnotations();
    }
  });

  static Future<void> _mergeClipTags(
    Transaction txn,
    int originalId,
    int destinationId,
  ) async {
    // A tag's normalized name is unique in the catalog. Keep the found
    // file's display order and append only previously unseen tag IDs.
    final rows = await txn.rawQuery(
      '''
      SELECT tag_id FROM clip_tags WHERE clip_id IN (?, ?)
      ORDER BY (clip_id = ?) DESC, position
    ''',
      [originalId, destinationId, destinationId],
    );
    final tags = {for (final row in rows) row['tag_id'] as int};
    if (tags.isEmpty) return;
    final batch = txn.batch();
    batch.delete('clip_tags', where: 'clip_id = ?', whereArgs: [originalId]);
    for (final (position, tag) in tags.indexed) {
      batch.insert('clip_tags', {
        'clip_id': originalId,
        'tag_id': tag,
        'position': position,
      });
    }
    await batch.commit(noResult: true);
  }

  /// Capture every project, including those without layers. For visible cards
  /// use the revisions the user saw, even if another window has since saved.
  Future<Map<ClipFileKey, ProjectSummary>> projectUpdatesForRemoval(
    List<CatalogClip> clips, {
    required Map<ClipFileKey, ProjectSummary> displayedProjects,
  }) => database.use((db) async {
    final revisions = <ClipFileKey, ProjectSummary>{};
    final hidden = <ClipFileKey>[];
    for (final clip in clips) {
      final project = displayedProjects[clip.key];
      if (project == null) {
        hidden.add(clip.key);
      } else {
        revisions[clip.key] = project;
      }
    }
    for (final batch in _keyBatches(hidden)) {
      final saved = await ProjectSummary.read(db, batch);
      for (final entry in saved.entries) {
        if (!entry.value.hasLayers) revisions[entry.key] = entry.value;
      }
    }
    return revisions;
  });

  Future<void> removeFromCatalog(
    CatalogClip clip, {
    int? expectedProjectUpdatedAtUs,
  }) async {
    final removed = await _deleteClips([
      clip,
    ], expectedProjectUpdatedAtUs: expectedProjectUpdatedAtUs);
    if (removed.isEmpty) throw StateError('The catalog entry has changed.');
  }

  /// Skip stale selections while committing the remaining clips together.
  /// A missing revision allows deletion only if there is no project.
  Future<Set<ClipFileKey>> removeClipsFromCatalog(
    List<CatalogClip> clips, {
    required Map<ClipFileKey, ProjectSummary> expectedProjectUpdates,
  }) => _deleteClips(clips, expectedProjectUpdates: expectedProjectUpdates);

  Future<Set<ClipFileKey>> _deleteClips(
    List<CatalogClip> clips, {
    Map<ClipFileKey, ProjectSummary>? expectedProjectUpdates,
    int? expectedProjectUpdatedAtUs,
  }) => _useDatabase((db) async {
    final selected = {for (final clip in clips) clip.key: clip};
    final removed = <ClipFileKey>{};
    await db.transaction((txn) async {
      for (final batch in _keyBatches(selected.keys.toList())) {
        // Read projects separately to avoid multiplying tag rows by project count.
        final projects = await ProjectSummary.read(txn, batch);
        final rows = await txn.rawQuery('''
          ${_candidateKeys(batch.length)}
          SELECT candidates.*, c.id, c.rating, c.recycled_at_us, t.name
          FROM candidates
          LEFT JOIN clips c USING (path_key, size_bytes, modified_at_us)
          LEFT JOIN clip_tags ct ON ct.clip_id = c.id
          LEFT JOIN tags t ON t.id = ct.tag_id
          ORDER BY ct.position
        ''', batch.expand(_keyArguments).toList());
        final byKey = <ClipFileKey, List<Map<String, Object?>>>{};
        for (final row in rows) {
          (byKey[clipFileKeyFromRow(row)] ??= []).add(row);
        }
        final deletes = txn.batch();
        for (final MapEntry(key: key, value: records) in byKey.entries) {
          final clip = selected[key]!;
          final row = records.first;
          final project = projects[key];
          if (clip.recycledAt != null ||
              row['recycled_at_us'] != null ||
              row['id'] != clip.id ||
              row['rating'] != clip.rating ||
              !listEquals(_tagNames(records), clip.tags) ||
              (clip.id == null && project == null) ||
              (expectedProjectUpdates != null &&
                  !listEquals(
                    project?.projects,
                    expectedProjectUpdates[key]?.projects,
                  )) ||
              (expectedProjectUpdatedAtUs != null &&
                  (project?.projects.length != 1 ||
                      project?.updatedAtUs != expectedProjectUpdatedAtUs))) {
            continue;
          }
          // Foreign keys remove layers and tag links. Keep reusable tag names.
          if (project != null) {
            deletes.delete(
              'projects',
              where: _keyMatch,
              whereArgs: _keyArguments(key),
            );
          }
          if (clip.id case final id?) {
            deletes.delete('clips', where: 'id = ?', whereArgs: [id]);
          }
          removed.add(key);
        }
        if (deletes.length > 0) await deletes.commit(noResult: true);
      }
    });
    _updateViewed({for (final key in removed) key: false});
    var changed = false;
    for (final key in removed) {
      if (_updateAnnotation(key, null)) changed = true;
    }
    if (changed) _publishAnnotations();
    return removed;
  });

  void _replaceAnnotation(ClipFileKey key, CatalogClip? clip) {
    if (_updateAnnotation(key, clip)) _publishAnnotations();
  }

  bool _updateAnnotation(ClipFileKey key, CatalogClip? clip) {
    final previous = _clipsByKey[key];
    if (clip != null) {
      for (final name in clip.tags) {
        _tagNamesByKey?[clipTagKey(name)] = name;
      }
    }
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
    if (_batchDepth > 0) {
      _annotationsChanged = true;
      return;
    }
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
    final annotations = List<CatalogClip>.unmodifiable(clips);
    if (!listEquals(_annotatedClips.value, annotations)) {
      _annotatedClips.value = annotations;
    }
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
    return [
      for (final group in byClip.values)
        catalogClipFromRow(group.first, tags: _tagNames(group)),
    ];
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

  static List<Object?> _clipArguments(CatalogClip clip) => [
    clip.id,
    ..._keyArguments(clip.key),
    ?clip.recycledAt?.microsecondsSinceEpoch,
  ];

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
      columns: ['id', 'rating', 'created_at_us', 'viewed'],
      where: _keyMatch,
      whereArgs: _keyArguments(key),
    );
    return rows.firstOrNull;
  }

  Future<T> _useDatabase<T>(Future<T> Function(Database) operation) =>
      database.use((db) async {
        if (!_annotationsLoaded) {
          for (final clip in await _readAnnotations(db)) {
            _clipsByKey[clip.key] = clip;
          }
          _publishAnnotations();
          _annotationsLoaded = true;
        }
        return operation(db);
      });

  Future<void> close() => _closing ??= database.close().whenComplete(() {
    _ratings.dispose();
    _tags.dispose();
    _annotatedClips.dispose();
    _viewedChanges.dispose();
  });
}
