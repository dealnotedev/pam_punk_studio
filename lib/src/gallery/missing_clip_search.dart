import 'dart:io';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import 'gameplay_recording_library.dart';

typedef MissingClipMatch = ({
  String path,
  ClipFileKey key,
  bool sameName,
  bool sameModifiedTime,
});

const _modifiedTimeToleranceUs = 2 * Duration.microsecondsPerSecond;

/// Finds plausible replacements by exact size and either name or modification
/// time. The caller decides which candidate should receive the annotations.
Future<List<MissingClipMatch>> searchMissingClipFolder(
  Directory directory,
  CatalogClip clip, {
  bool Function()? isCancelled,
}) async {
  final name = File(clip.path).uri.pathSegments.last.toLowerCase();
  final root = directory.absolute;
  final pending = [root];
  final matches = <MissingClipMatch>[];

  while (pending.isNotEmpty) {
    if (isCancelled?.call() ?? false) return const [];
    final folder = pending.removeLast();
    try {
      await for (final entry in folder.list(followLinks: false)) {
        if (isCancelled?.call() ?? false) return const [];
        if (entry is Directory) {
          pending.add(entry);
        } else if (entry is File && acceptsGameplayRecordingVideo(entry.path)) {
          final stat = await entry.stat();
          if (stat.type != FileSystemEntityType.file ||
              stat.size != clip.key.sizeBytes) {
            continue;
          }
          final sameName = entry.uri.pathSegments.last.toLowerCase() == name;
          final sameModifiedTime =
              (stat.modified.microsecondsSinceEpoch - clip.key.modifiedAtUs)
                  .abs() <=
              _modifiedTimeToleranceUs;
          if (sameName || sameModifiedTime) {
            matches.add((
              path: entry.path,
              key: clipFileKey(entry.path, stat.size, stat.modified),
              sameName: sameName,
              sameModifiedTime: sameModifiedTime,
            ));
          }
        }
      }
    } on FileSystemException {
      if (identical(folder, root)) rethrow;
    }
  }

  if (isCancelled?.call() ?? false) return const [];
  matches.sort(_compareMatches);
  return matches;
}

int _compareMatches(MissingClipMatch a, MissingClipMatch b) {
  final evidence = _matchPriority(a).compareTo(_matchPriority(b));
  if (evidence != 0) return evidence;
  final pathOrder = a.path.toLowerCase().compareTo(b.path.toLowerCase());
  return pathOrder == 0 ? a.path.compareTo(b.path) : pathOrder;
}

int _matchPriority(MissingClipMatch match) {
  if (!match.sameName) return 2;
  return match.sameModifiedTime ? 0 : 1;
}
