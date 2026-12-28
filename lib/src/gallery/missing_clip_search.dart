import 'dart:io';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import 'gameplay_recording_library.dart';

typedef MissingClipMatch = ({String path, ClipFileKey key});

const _modifiedTimeToleranceUs = 2 * Duration.microsecondsPerSecond;

/// Scan once and return only unambiguous, one-to-one matches. Even after
/// finding a file, finish the search in case another folder holds a copy.
Future<Map<ClipFileKey, MissingClipMatch>> findMissingClipsInFolder(
  Directory directory,
  List<CatalogClip> clips, {
  bool Function()? isCancelled,
}) async {
  final byName = <String, Set<ClipFileKey>>{};
  for (final clip in clips) {
    final name = File(clip.path).uri.pathSegments.last.toLowerCase();
    (byName[name] ??= {}).add(clip.key);
  }
  if (byName.isEmpty) return const {};
  final matches = <ClipFileKey, MissingClipMatch>{};
  final ambiguous = <ClipFileKey>{};
  final root = directory.absolute;
  final pending = [root];

  while (pending.isNotEmpty) {
    if (isCancelled?.call() ?? false) return const {};
    final folder = pending.removeLast();
    try {
      await for (final entry in folder.list(followLinks: false)) {
        if (isCancelled?.call() ?? false) return const {};
        if (entry is Directory) {
          pending.add(entry);
        } else if (entry is File && acceptsGameplayRecordingVideo(entry.path)) {
          final filename = entry.uri.pathSegments.last.toLowerCase();
          final candidates = byName[filename];
          if (candidates == null) continue;
          final stat = await entry.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          final modifiedAtUs = stat.modified.microsecondsSinceEpoch;
          final originals = [
            for (final key in candidates)
              if (key.sizeBytes == stat.size &&
                  (modifiedAtUs - key.modifiedAtUs).abs() <=
                      _modifiedTimeToleranceUs)
                key,
          ];
          if (originals.length != 1) {
            ambiguous.addAll(originals);
            continue;
          }
          final original = originals.single;
          if (matches.containsKey(original)) {
            ambiguous.add(original);
            continue;
          }
          matches[original] = (
            path: entry.path,
            key: clipFileKey(entry.path, stat.size, stat.modified),
          );
        }
      }
    } on FileSystemException {
      if (identical(folder, root)) rethrow;
    }
  }

  if (isCancelled?.call() ?? false) return const {};
  matches.removeWhere((original, _) => ambiguous.contains(original));
  return matches;
}
