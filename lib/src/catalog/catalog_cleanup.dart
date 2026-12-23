part of 'clip_rating_store.dart';

/// The initial gallery scan confirms exact file versions. A recording that
/// didn't appear in that scan may still exist outside the gallery folders.
extension CatalogCleanup on ClipRatingStore {
  static const _retention = Duration(days: 30);

  Future<void> cleanUpHistory(
    CatalogSnapshot snapshot,
    Set<ClipFileKey> found,
    DateTime startedAt,
  ) async {
    final files = ClipFileCheck();
    final cutoff = startedAt.subtract(_retention).microsecondsSinceEpoch;
    final changes = <({CatalogClip clip, int? absent, bool restored})>[];
    for (final clip in snapshot.clips.values) {
      if (_closing != null) return;
      if (clip.rating != null ||
          clip.tags.isNotEmpty ||
          snapshot.projects.containsKey(clip.key)) {
        continue;
      }
      final absent = snapshot.absentSinceUs[clip.key];
      final since = clip.recycledAt?.microsecondsSinceEpoch ?? absent;
      // Another window may have recycled a file after this folder scan began.
      if (since != null && since > startedAt.microsecondsSinceEpoch) continue;
      final status = found.contains(clip.key)
          ? ClipFileStatus.present
          : (await files.check(
              clip.path,
              clip.key,
              verifyAbsence: since == null || since <= cutoff,
            )).status;
      if (status == ClipFileStatus.unavailable) continue;
      final restored = status == ClipFileStatus.present;
      if (restored && since == null) continue;
      if (!restored && since != null && since > cutoff) continue;
      changes.add((clip: clip, absent: absent, restored: restored));
    }

    // No database lock during file checks. Revalidate each candidate in
    // the write transaction in case a newer edit or annotation now exists.
    if (changes.isEmpty || _closing != null) return;
    await database.use((db) async {
      final batch = db.batch();
      final deletions = <int, ClipFileKey>{};
      for (final (:clip, :absent, :restored) in changes) {
        final where =
            '${ClipRatingStore._clipMatch(clip)} AND '
            'absent_since_us ${absent == null ? 'IS NULL' : '= ?'} '
            'AND ${ClipRatingStore._historyOnlySql}';
        final args = [...ClipRatingStore._clipArguments(clip), ?absent];
        if (restored || (absent == null && clip.recycledAt == null)) {
          batch.update(
            'clips',
            {
              'absent_since_us': restored
                  ? null
                  : startedAt.microsecondsSinceEpoch,
              if (restored) 'recycled_at_us': null,
            },
            where: where,
            whereArgs: args,
          );
        } else {
          deletions[batch.length] = clip.key;
          batch.delete('clips', where: where, whereArgs: args);
        }
      }
      final results = await batch.commit();
      // Deleted versions are outside this gallery. Do not retain their keys
      // in the notifier for individual edits.
      for (final entry in deletions.entries) {
        if (results[entry.key] == 1) _viewed?.remove(entry.value);
      }
    });
  }
}
