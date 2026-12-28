import 'dart:io';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../platform/windows/windows_video_move.dart';

typedef RecordingLocation = ({String path, ClipFileKey key});

class RecordingChanged implements Exception {
  const RecordingChanged();
}

/// The filesystem move succeeded but the catalog update and rollback failed.
class RecordingRecoveryFailure implements Exception {
  const RecordingRecoveryFailure(this.path, this.cause);

  final String path;
  final Object cause;
}

/// The same operation handles a drop and Undo. A stale card or snackbar must
/// never move a different recording that has since taken the original's name.
Future<RecordingLocation> moveRecordingFile(
  RecordingLocation source,
  String folder,
  ClipRatingStore catalog, {
  Future<String> Function(String, String) moveFile = moveVideoFile,
}) async {
  await catalog.ensureOpen();
  if (!await _matches(source)) throw const RecordingChanged();
  final path = await moveFile(source.path, folder);
  final FileStat stat;
  try {
    stat = await File(path).stat();
  } on FileSystemException catch (error) {
    throw RecordingRecoveryFailure(path, error);
  }
  try {
    final key = await catalog.moveRecording(source.key, path, stat);
    return (path: path, key: key);
  } catch (_) {
    // The filesystem cannot participate in the SQLite transaction. Restore
    // only the version we just moved, without replacing a newly created file.
    try {
      final moved = (
        path: path,
        key: clipFileKey(path, stat.size, stat.modified),
      );
      if (stat.size != source.key.sizeBytes || !await _matches(moved)) {
        throw const RecordingChanged();
      }
      await moveFile(path, File(source.path).parent.path);
    } catch (rollbackError) {
      throw RecordingRecoveryFailure(path, rollbackError);
    }
    rethrow;
  }
}

Future<bool> _matches(RecordingLocation location) async {
  final stat = await File(location.path).stat();
  return stat.type == FileSystemEntityType.file &&
      clipFileKey(location.path, stat.size, stat.modified) == location.key;
}
