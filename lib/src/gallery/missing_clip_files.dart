import 'dart:io';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';

/// Checks the file versions recorded in the catalog, including paths outside
/// the gallery's current sources.
Future<
  ({
    List<CatalogClip> missing,
    List<CatalogClip> restored,
    Map<CatalogClip, int> creationTimes,
  })
>
checkMissingClipFiles(Iterable<CatalogClip> clips) async {
  final missing = <CatalogClip>[];
  final restored = <CatalogClip>[];
  final creationTimes = <CatalogClip, int>{};
  final storageAvailable = <Uri, bool>{};

  for (final clip in clips) {
    final file = File(clip.path);
    final stat = await file.stat();
    final matches =
        stat.type == FileSystemEntityType.file &&
        clipFileKey(file.path, stat.size, stat.modified) == clip.key;
    if (matches) {
      if (clip.id != null && clip.createdAtUs == null) {
        creationTimes[clip] = stat.changed.microsecondsSinceEpoch;
      }
      if (clip.recycledAt != null) restored.add(clip);
    } else if (clip.recycledAt == null &&
        (stat.type != FileSystemEntityType.notFound ||
            await _isAbsentFromAvailableStorage(file, storageAvailable))) {
      missing.add(clip);
    }
  }
  return (missing: missing, restored: restored, creationTimes: creationTimes);
}

Future<bool> _isAbsentFromAvailableStorage(
  File file,
  Map<Uri, bool> storageAvailable,
) async {
  try {
    // stat reports every lookup error as notFound. lastModified retains the
    // OS error so an inaccessible file is distinct from an absent file.
    await file.lastModified();
    return false;
  } on PathNotFoundException catch (error) {
    final code = error.osError?.errorCode;
    // An invalid drive or unreachable share also throws PathNotFoundException.
    if (code != 2 && !(Platform.isWindows && code == 3)) return false;
    final uri = file.absolute.uri;
    final root = Platform.isWindows
        ? uri.replace(pathSegments: [uri.pathSegments.first, ''])
        : Uri.directory('/');
    if (storageAvailable[root] case final bool available) return available;
    final available = await _directoryAvailable(root);
    storageAvailable[root] = available;
    return available;
  } on FileSystemException {
    return false;
  }
}

Future<bool> _directoryAvailable(Uri uri) async {
  try {
    return await Directory.fromUri(uri).exists();
  } on FileSystemException {
    return false;
  }
}
