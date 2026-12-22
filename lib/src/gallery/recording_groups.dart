import 'dart:io';

import '../catalog/clip_file_key.dart';
import 'gameplay_recording_library.dart';

/// Combines sources, keeping the latest version of each recording path.
List<GameplayRecordingClip> sortedRecordings(
  Iterable<GameplayRecordingClip> clips,
) {
  final sorted = clips.toList()
    ..sort((a, b) {
      final order = b.modified.compareTo(a.modified);
      return order != 0 ? order : a.path.compareTo(b.path);
    });
  final paths = <String>{};
  sorted.removeWhere((clip) => !paths.add(clipPathKey(clip.path)));
  return sorted;
}

/// Groups newest-first recordings by their local calendar day.
List<List<GameplayRecordingClip>> groupRecordingDates(
  Iterable<GameplayRecordingClip> sorted, {
  bool byCreation = false,
}) {
  final days = <(int, int, int), List<GameplayRecordingClip>>{};
  for (final clip in sorted) {
    final date = (byCreation ? clip.created : clip.modified).toLocal();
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
