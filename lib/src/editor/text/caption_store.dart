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

/// Several projects can share a recording. The gallery owns the shared connection.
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

  /// Keep a single card if any saved project has layers, even when the most
  /// recently edited project has only a cut, crop or audio setting.
  void applySnapshot(CatalogSnapshot snapshot) =>
      _applyProjects(snapshot.projects);

  void _applyProjects(
    Map<ClipFileKey, ProjectSummary> summaries, [
    ClipFileKey? key,
  ]) {
    final projects = key == null
        ? <ClipFileKey, ProjectSummary>{}
        : (Map.of(_projects.value)..remove(key));
    for (final entry in summaries.entries) {
      if (entry.value.hasLayers) projects[entry.key] = entry.value;
    }
    _publishProjects(
      projects,
      projects.map((key, project) => MapEntry(key, project.source)),
    );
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
        final summaries = await ProjectSummary.read(
          db,
          key == null ? null : [key],
        );
        if (key != null &&
            summaries.isEmpty &&
            !_projects.value.containsKey(key)) {
          return;
        }
        _applyProjects(summaries, key);
      });
    } catch (error) {
      // A failed gallery refresh must not turn a committed edit into a failed save.
      debugPrint('Could not load projects: $error');
    }
  }

  static const _sourceMatch =
      'path_key = ? AND size_bytes = ? AND modified_at_us = ?';

  static List<Object> _sourceArgs(ClipFileKey key) => [
    key.pathKey,
    key.sizeBytes,
    key.modifiedAtUs,
  ];

  static Future<_Row?> _header(DatabaseExecutor db, ClipFileKey key) async {
    final rows = await db.query(
      'projects',
      where: _sourceMatch,
      whereArgs: _sourceArgs(key),
      orderBy: latestProjectOrder,
      limit: 1,
    );
    return rows.singleOrNull;
  }

  /// Query only the header. Reading a sibling must not mark an open edit
  /// as up to date or discard its undo history.
  Future<bool> isLatest(ClipFileKey key, String? projectId) =>
      _database.use((db) async {
        final current = await _header(db, key);
        return current?['project_id'] == projectId &&
            current?['updated_at_us'] == _lastSeen[projectId];
      });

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
      final latest = await _header(txn, key);
      final seen = _lastSeen[id];
      if (seen == null) {
        // A new edit may not silently replace a project saved by another window.
        if (latest != null) throw const ProjectConflictException();
      } else {
        // A relink may have added a newer sibling while this project was open.
        // Only update the specific version this editor loaded.
        final rows = await txn.query(
          'projects',
          columns: ['updated_at_us'],
          where: 'project_id = ? AND $_sourceMatch',
          whereArgs: [id, ..._sourceArgs(key)],
        );
        if (rows.singleOrNull?['updated_at_us'] != seen) {
          throw const ProjectConflictException();
        }
      }
      final stamp = max(
        DateTime.now().microsecondsSinceEpoch,
        (latest?['updated_at_us'] as int? ?? 0) + 1,
      );
      final header = project._header(key, stamp);
      final batch = txn.batch();
      if (seen == null) {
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
    final headers = await txn.query(
      'projects',
      where: _sourceMatch,
      whereArgs: _sourceArgs(from),
    );
    if (headers.isEmpty) return false;
    if (from == to) return true;
    for (final header in headers) {
      final project = await _load(txn, header);
      if (!project.fits(video)) {
        throw const FormatException('Project does not fit the relink target');
      }
    }
    // Moving the recording is not an edit. Preserve every ID and timestamp.
    await txn.update(
      'projects',
      _sourceFields(to),
      where: _sourceMatch,
      whereArgs: _sourceArgs(from),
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
