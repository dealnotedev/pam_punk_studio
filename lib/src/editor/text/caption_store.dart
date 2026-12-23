import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../catalog/catalog_clip.dart';
import '../../catalog/catalog_database.dart';
import '../../catalog/catalog_snapshot.dart';
import '../../catalog/clip_file_key.dart';
import '../../catalog/clip_rating_store.dart' show ClipRatingSource;
import '../../catalog/project_summary.dart';
import '../../export/encoding_plan.dart';
import '../../media/video_engine.dart';
import '../time/time_map.dart';
import '../timeline_position.dart';
import 'caption.dart';
import 'layer_record.dart';

part 'caption_project.dart';

final class ProjectConflictException implements Exception {
  const ProjectConflictException();
}

/// One project per recording version. The gallery owns the shared connection.
class CaptionStore {
  CaptionStore({CatalogDatabase? database})
    : _database = database ?? CatalogDatabase();

  final CatalogDatabase _database;
  final _projects = ValueNotifier<Map<ClipFileKey, ProjectSummary>>(const {});
  ValueListenable<Map<ClipFileKey, ProjectSummary>> get projects => _projects;

  // Editing a layer changes the card date but needn't recheck every file.
  final _projectSources = ValueNotifier<Map<ClipFileKey, CatalogClip>>(
    const {},
  );
  ValueListenable<Map<ClipFileKey, CatalogClip>> get projectSources =>
      _projectSources;

  // Other windows have their own connections. Never replace a newer autosave
  // with an edit based on a stale revision, even when the project ID matches.
  final _lastSeen = <String, int>{};

  Future<ClipFileKey> identify(VideoInfo video) async =>
      (await ClipRatingSource.fromVideo(video)).fileKey;

  Future<T> _transaction<T>(Future<T> Function(Transaction) action) =>
      _database.use((db) => db.transaction(action));

  /// Only layered projects get cards. Cleanup uses the full snapshot, which
  /// also includes projects with only a cut, crop or audio setting.
  void applySnapshot(CatalogSnapshot snapshot) {
    final projects = <ClipFileKey, ProjectSummary>{};
    final sources = <ClipFileKey, CatalogClip>{};
    for (final MapEntry(key: key, value: project)
        in snapshot.projects.entries) {
      if (project.layerCount == 0) continue;
      projects[key] = project;
      sources[key] = snapshot.projectSource(key);
    }
    _publishProjects(projects, sources);
  }

  void _publishProjects(
    Map<ClipFileKey, ProjectSummary> projects,
    Map<ClipFileKey, CatalogClip> sources,
  ) {
    if (!mapEquals(projects, _projects.value)) {
      _projects.value = Map.unmodifiable(projects);
    }
    if (!mapEquals(sources, _projectSources.value)) {
      _projectSources.value = Map.unmodifiable(sources);
    }
  }

  // Autosave refreshes one recording. A manual refresh checks every project.
  Future<void> refreshProjects([ClipFileKey? key]) async {
    try {
      await _database.use((db) async {
        final rows = await db.rawQuery('''
          SELECT p.path_key, p.size_bytes, p.modified_at_us,
                 COALESCE(c.path, p.path_key) AS path, p.updated_at_us,
                 c.id, c.created_at_us, c.recycled_at_us,
                 COUNT(*) AS layer_count
          FROM projects p
          JOIN layers l ON l.project_id = p.project_id
          LEFT JOIN clips c USING (path_key, size_bytes, modified_at_us)
          ${key == null ? '' : 'WHERE p.path_key = ? AND p.size_bytes = ? AND p.modified_at_us = ?'}
          GROUP BY p.project_id
        ''', key == null ? [] : [key.pathKey, key.sizeBytes, key.modifiedAtUs]);
        if (key != null && rows.isEmpty && !_projects.value.containsKey(key)) {
          return;
        }
        final next = key == null
            ? <ClipFileKey, ProjectSummary>{}
            : (Map.of(_projects.value)..remove(key));
        final sources = key == null
            ? <ClipFileKey, CatalogClip>{}
            : (Map.of(_projectSources.value)..remove(key));
        for (final row in rows) {
          final source = catalogClipFromRow(row);
          sources[source.key] = source;
          next[source.key] = (
            path: source.path,
            updatedAtUs: row['updated_at_us'] as int,
            layerCount: row['layer_count'] as int,
          );
        }
        _publishProjects(next, sources);
      });
    } catch (error) {
      // A failed gallery refresh must not turn a committed edit into a failed save.
      debugPrint('Could not load projects: $error');
    }
  }

  static Future<_Row?> _header(Transaction txn, ClipFileKey key) async {
    final rows = await txn.query(
      'projects',
      where: 'path_key = ? AND size_bytes = ? AND modified_at_us = ?',
      whereArgs: [key.pathKey, key.sizeBytes, key.modifiedAtUs],
    );
    return rows.singleOrNull;
  }

  static Future<CaptionProject> _load(Transaction txn, _Row header) async {
    final layers = await txn.query(
      'layers',
      where: 'project_id = ?',
      whereArgs: [header['project_id']],
      orderBy: 'position',
    );
    return CaptionProject._fromRows(header, layers);
  }

  Future<CaptionProject?> readProject(ClipFileKey key) =>
      _transaction((txn) async {
        final header = await _header(txn, key);
        if (header == null) return null;
        final project = await _load(txn, header);
        _lastSeen[project.projectId] = header['updated_at_us'] as int;
        return project;
      });

  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {
    final id = project.projectId;
    final updated = await _transaction((txn) async {
      final previous = await _header(txn, key);
      final seen = _lastSeen[id];
      if (previous?['updated_at_us'] != seen ||
          (previous != null && previous['project_id'] != id)) {
        throw const ProjectConflictException();
      }
      final stamp = max(DateTime.now().microsecondsSinceEpoch, (seen ?? 0) + 1);
      final header = project._header(key, stamp);
      final batch = txn.batch();
      if (previous == null) {
        batch.insert('projects', header);
      } else {
        batch.update(
          'projects',
          header,
          where: 'project_id = ?',
          whereArgs: [id],
        );
        batch.delete('layers', where: 'project_id = ?', whereArgs: [id]);
      }
      for (final (position, layer) in project.layers.indexed) {
        batch.insert('layers', encodeLayer(id, position, layer));
      }
      await batch.commit(noResult: true);
      return stamp;
    });
    _lastSeen[id] = updated;
    await refreshProjects(key);
  }

  /// Keep the project ID and every layer in place when a recording moves.
  /// Returns false if the original recording no longer has a project.
  Future<bool> relink(
    Transaction txn,
    ClipFileKey from,
    ClipFileKey to, {
    required VideoInfo video,
  }) async {
    final header = await _header(txn, from);
    if (header == null) return false;
    if (from == to) return true;
    if (await _header(txn, to) != null) throw const ProjectConflictException();
    final project = await _load(txn, header);
    if (!project.fits(video)) {
      throw const FormatException('Project does not fit the relink target');
    }
    await txn.update(
      'projects',
      _sourceFields(to),
      where: 'project_id = ?',
      whereArgs: [project.projectId],
    );
    return true;
  }

  /// Recheck inside the transaction in case another window fixed the project
  /// while the confirmation dialog was open.
  Future<void> startFresh(ClipFileKey key, {required VideoInfo video}) async {
    await _transaction((txn) async {
      final header = await _header(txn, key);
      if (header == null) throw const ProjectConflictException();
      try {
        final project = await _load(txn, header);
        if (project.fits(video)) throw const ProjectConflictException();
      } on FormatException {
        // Only malformed data or incompatible framing permits a reset.
      }
      await txn.delete(
        'projects',
        where: 'project_id = ?',
        whereArgs: [header['project_id']],
      );
    });
    await refreshProjects(key);
  }
}
