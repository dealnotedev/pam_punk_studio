import 'dart:convert';
import 'dart:math';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../catalog/catalog_database.dart';
import '../../catalog/clip_file_key.dart';
import '../../catalog/clip_rating_store.dart';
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
  // Other windows have their own connections. Never replace a newer autosave
  // with an edit based on a stale revision, even when the project ID matches.
  final _lastSeen = <String, int>{};

  Future<ClipFileKey> identify(VideoInfo video) async =>
      (await ClipRatingSource.fromVideo(video)).fileKey;

  Future<T> _transaction<T>(Future<T> Function(Transaction) action) =>
      _database.use((db) => db.transaction(action));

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
  }

  /// Keep the project ID and every layer in place when a recording moves.
  Future<void> relink(
    Transaction txn,
    ClipFileKey from,
    ClipFileKey to, {
    required VideoInfo video,
  }) async {
    if (from == to) return;
    final header = await _header(txn, from);
    if (header == null) return;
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
  }

  /// Recheck inside the transaction in case another window fixed the project
  /// while the confirmation dialog was open.
  Future<void> startFresh(ClipFileKey key, {required VideoInfo video}) =>
      _transaction((txn) async {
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
}
