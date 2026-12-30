import 'dart:io';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import 'gameplay_recording_library.dart';

typedef MissingClipMatch = ({String path, ClipFileKey key});

typedef MissingClipSearchResult = ({
  Map<ClipFileKey, MissingClipMatch> automatic,
  Map<ClipFileKey, List<MissingClipMatch>> choices,
});

const MissingClipSearchResult _emptySearch = (automatic: {}, choices: {});
const _modifiedTimeToleranceUs = 2 * Duration.microsecondsPerSecond;

/// Only one-to-one matches can be relinked automatically. A second copy
/// or a file shared by multiple originals requires an explicit choice.
Future<MissingClipSearchResult> findMissingClipsInFolder(
  Directory directory,
  List<CatalogClip> clips, {
  bool Function()? isCancelled,
}) async {
  final byName = <String, Set<ClipFileKey>>{};
  for (final clip in clips) {
    final name = File(clip.path).uri.pathSegments.last.toLowerCase();
    (byName[name] ??= {}).add(clip.key);
  }
  if (byName.isEmpty) return _emptySearch;
  final automatic = <ClipFileKey, MissingClipMatch>{};
  final choices = <ClipFileKey, List<MissingClipMatch>>{};
  final root = directory.absolute;
  final pending = [root];

  while (pending.isNotEmpty) {
    if (isCancelled?.call() ?? false) return _emptySearch;
    final folder = pending.removeLast();
    try {
      await for (final entry in folder.list(followLinks: false)) {
        if (isCancelled?.call() ?? false) return _emptySearch;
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
          if (originals.isEmpty) continue;
          final match = (
            path: entry.path,
            key: clipFileKey(entry.path, stat.size, stat.modified),
          );
          for (final original in originals) {
            final first = automatic.remove(original);
            if (first == null &&
                originals.length == 1 &&
                !choices.containsKey(original)) {
              automatic[original] = match;
            } else {
              (choices[original] ??= [?first]).add(match);
            }
          }
        }
      }
    } on FileSystemException {
      if (identical(folder, root)) rethrow;
    }
  }

  if (isCancelled?.call() ?? false) return _emptySearch;
  for (final options in choices.values) {
    options.sort((a, b) => a.key.pathKey.compareTo(b.key.pathKey));
  }
  return (automatic: automatic, choices: choices);
}
