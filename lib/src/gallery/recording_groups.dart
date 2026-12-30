import 'dart:io';

import '../catalog/clip_file_key.dart';
import 'gameplay_recording_library.dart';

/// One scan, keyed by file version. Build the alternative orders only when
/// needed and reuse them when the editor or window size changes.
final class RecordingGroups {
  RecordingGroups(Iterable<GameplayRecordingClip> recordings) {
    // Preserve scan order for tag suggestions. Sort only the display lists.
    final latest = <String, MapEntry<ClipFileKey, GameplayRecordingClip>>{};
    for (final clip in recordings) {
      final key = clip.fileKey;
      final previous = latest[key.pathKey]?.value;
      if (previous == null ||
          compareRecordingsNewestFirst(clip, previous) < 0) {
        latest[key.pathKey] = MapEntry(key, clip);
      }
    }
    byFile = Map.fromEntries(latest.values);
  }

  late final Map<ClipFileKey, GameplayRecordingClip> byFile;
  late final all = byCreation();
  late final dates = groupRecordingDates(all);

  // Session gaps are measured between the last writes of consecutive clips.
  late final sessions = groupRecordingSessions(
    byFile.values.toList()..sort(compareRecordingsNewestFirst),
  );
  late final sessionOrder = sessions.expand((group) => group).toList();

  late final _byCreation = byFile.entries.toList()
    ..sort((a, b) {
      final order = b.value.created.compareTo(a.value.created);
      return order == 0 ? a.value.path.compareTo(b.value.path) : order;
    });

  List<GameplayRecordingClip> byCreation([Set<ClipFileKey>? keys]) => [
    for (final entry in _byCreation)
      if (keys == null || keys.contains(entry.key)) entry.value,
  ];
}

/// Groups newest-first recordings by the local day they were created.
List<List<GameplayRecordingClip>> groupRecordingDates(
  Iterable<GameplayRecordingClip> sorted,
) {
  final days = <(int, int, int), List<GameplayRecordingClip>>{};
  for (final clip in sorted) {
    final date = clip.created.toLocal();
    (days[(date.year, date.month, date.day)] ??= []).add(clip);
  }
  return days.values.toList();
}

/// Sessions and their clips stay newest first. A session can span midnight.
List<List<GameplayRecordingClip>> groupRecordingSessions(
  Iterable<GameplayRecordingClip> sorted,
) {
  const maxGap = Duration(minutes: 30);
  final sessions = <List<GameplayRecordingClip>>[];
  final current = <String, List<GameplayRecordingClip>>{};
  for (final clip in sorted) {
    // A recording directly under a source root has no game name.
    final game = clip.game.isEmpty
        ? clipPathKey(File(clip.path).parent.path)
        : clip.game.toLowerCase();
    var session = current[game];
    if (session == null ||
        session.last.modified.difference(clip.modified) > maxGap) {
      session = current[game] = [];
      sessions.add(session);
    }
    session.add(clip);
  }
  return sessions;
}
