import 'dart:collection';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'catalog_clip.dart';
import 'clip_file_key.dart';
import 'project_summary.dart';

/// Gallery metadata for every recording version in one catalog transaction.
final class CatalogSnapshot {
  CatalogSnapshot._(
    this.clips,
    this.unviewed,
    this.absentSinceUs,
    this.projects,
    this.tagNamesByKey,
  );

  final Map<ClipFileKey, CatalogClip> clips;
  final Set<ClipFileKey> unviewed;
  final Map<ClipFileKey, int> absentSinceUs;

  /// Reusable tag names in their original casing, including unused tags.
  final Map<String, String> tagNamesByKey;

  /// Includes projects with only a cut, crop or audio setting.
  final Map<ClipFileKey, ProjectSummary> projects;

  /// Project sources can predate clip entries. Annotations are tracked separately.
  CatalogClip projectSource(ClipFileKey key) {
    final clip = clips[key];
    return (
      id: clip?.id,
      path: clip?.path ?? key.pathKey,
      key: key,
      createdAtUs: clip?.createdAtUs,
      recycledAt: clip?.recycledAt,
      rating: null,
      tags: const <String>[],
    );
  }

  /// The caller supplies a transaction so all reads share a snapshot.
  static Future<CatalogSnapshot> read(DatabaseExecutor db) async {
    final tagNamesByKey = <String, String>{};
    final tagNamesById = <int, String>{};
    final tags = await db.rawQuery('SELECT id, name, name_key FROM tags');
    for (final row in tags) {
      final name = row['name'] as String;
      tagNamesById[row['id'] as int] = name;
      tagNamesByKey[row['name_key'] as String] = name;
    }

    final tagsByClip = <int, List<String>>{};
    final links = await db.rawQuery('''
      SELECT clip_id, tag_id FROM clip_tags ORDER BY clip_id, position
    ''');
    for (final link in links) {
      final name = tagNamesById[link['tag_id']];
      if (name != null) (tagsByClip[link['clip_id'] as int] ??= []).add(name);
    }

    final clips = <ClipFileKey, CatalogClip>{};
    final unviewed = <ClipFileKey>{};
    final absent = <ClipFileKey, int>{};
    final recordings = await db.rawQuery('''
      SELECT id, path, path_key, size_bytes, modified_at_us, created_at_us,
             rating, recycled_at_us, absent_since_us, viewed
      FROM clips ORDER BY id
    ''');
    for (final row in recordings) {
      final names = tagsByClip[row['id']];
      final clip = catalogClipFromRow(
        row,
        tags: names == null ? const [] : UnmodifiableListView(names),
      );
      clips[clip.key] = clip;
      if (row['viewed'] == 0) unviewed.add(clip.key);
      if (row['absent_since_us'] case final int since) {
        absent[clip.key] = since;
      }
    }

    final projects = await ProjectSummary.read(db);

    return CatalogSnapshot._(
      UnmodifiableMapView(clips),
      UnmodifiableSetView(unviewed),
      UnmodifiableMapView(absent),
      UnmodifiableMapView(projects),
      UnmodifiableMapView(tagNamesByKey),
    );
  }
}
