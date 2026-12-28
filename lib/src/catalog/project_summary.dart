import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'catalog_clip.dart';
import 'clip_file_key.dart';

typedef ProjectRevision = ({String id, int updatedAtUs, int layerCount});

/// One recording card. The editor opens the first revision in this order.
const latestProjectOrder = 'updated_at_us DESC, project_id DESC';

final class ProjectSummary {
  ProjectSummary(this.source, List<ProjectRevision> projects)
    : projects = List.unmodifiable(projects);

  final CatalogClip source;
  final List<ProjectRevision> projects;

  String get path => source.path;
  int get updatedAtUs => projects.first.updatedAtUs;
  int get layerCount => projects.first.layerCount;
  bool get hasLayers => projects.any((project) => project.layerCount > 0);

  @override
  bool operator ==(Object other) =>
      other is ProjectSummary &&
      source == other.source &&
      listEquals(projects, other.projects);

  @override
  int get hashCode => Object.hash(source, Object.hashAll(projects));

  /// Shared by the initial snapshot, gallery refreshes and removal checks.
  /// Pass at most one batch of keys to stay within SQLite's parameter limit.
  static Future<Map<ClipFileKey, ProjectSummary>> read(
    DatabaseExecutor db, [
    Iterable<ClipFileKey>? keys,
  ]) async {
    if (keys != null && keys.isEmpty) return {};
    final filter = keys == null
        ? ''
        : 'WHERE (p.path_key, p.size_bytes, p.modified_at_us) IN '
              '(VALUES ${List.filled(keys.length, '(?, ?, ?)').join(', ')})';
    final rows = await db.rawQuery(
      '''
      SELECT p.path_key, p.size_bytes, p.modified_at_us, p.project_id, p.updated_at_us,
             COALESCE(c.path, p.path_key) AS path, c.id, c.created_at_us, c.recycled_at_us,
             (SELECT COUNT(*) FROM layers l WHERE l.project_id = p.project_id) AS layer_count
      FROM projects p
      LEFT JOIN clips c USING (path_key, size_bytes, modified_at_us)
      $filter
      ORDER BY p.path_key, p.size_bytes, p.modified_at_us, $latestProjectOrder
    ''',
      [
        if (keys != null)
          for (final key in keys) ...[
            key.pathKey,
            key.sizeBytes,
            key.modifiedAtUs,
          ],
      ],
    );
    final grouped = <ClipFileKey, List<ProjectRevision>>{};
    final sources = <ClipFileKey, CatalogClip>{};
    for (final row in rows) {
      final key = clipFileKeyFromRow(row);
      sources.putIfAbsent(key, () => catalogClipFromRow(row));
      (grouped[key] ??= []).add((
        id: row['project_id'] as String,
        updatedAtUs: row['updated_at_us'] as int,
        layerCount: row['layer_count'] as int,
      ));
    }
    return grouped.map(
      (key, revisions) =>
          MapEntry(key, ProjectSummary(sources[key]!, revisions)),
    );
  }
}
