import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// The absolute path the recording will have after a move.
String videoMovePath(String path, String destinationFolder) {
  if (path.isEmpty || path.contains('\u0000')) {
    throw FileSystemException('Invalid video path', path);
  }
  if (destinationFolder.isEmpty || destinationFolder.contains('\u0000')) {
    throw FileSystemException('Invalid destination folder', destinationFolder);
  }
  final name = File(path).absolute.uri.pathSegments.last;
  final folder = Directory(destinationFolder).absolute.uri.normalizePath();
  return folder.resolve(Uri.encodeComponent(name)).toFilePath();
}

/// Moves a recording without replacing another file, even if a second window
/// chooses the same destination while a move is in progress.
Future<String> moveVideoFile(String path, String destinationFolder) async {
  if (!Platform.isWindows) {
    throw UnsupportedError('Moving recordings requires Windows.');
  }
  final target = videoMovePath(path, destinationFolder);
  final source = File(path).absolute.uri.normalizePath().toFilePath();
  if (source.toLowerCase() == target.toLowerCase()) {
    throw FileSystemException('Video is already in this folder', source);
  }

  // Moving across volumes may copy several gigabytes.
  await Isolate.run(() => _move(source, target));
  return target;
}

void _move(String source, String target) {
  if (FileSystemEntity.typeSync(source, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FileSystemException('Video file unavailable', source);
  }
  using((arena) {
    // Excluding MOVEFILE_REPLACE_EXISTING makes Windows enforce the conflict
    // check at the actual move, including a copy to a different volume.
    final result = MoveFileEx(
      arena.pcwstr(source),
      arena.pcwstr(target),
      MOVEFILE_COPY_ALLOWED | MOVEFILE_WRITE_THROUGH,
    );
    if (!result.value) {
      final error = OSError(
        result.error.toHRESULT().message,
        result.error.code,
      );
      if (result.error == ERROR_ALREADY_EXISTS ||
          result.error == ERROR_FILE_EXISTS) {
        throw PathExistsException(target, error);
      }
      throw FileSystemException('Could not move the video', target, error);
    }
  });

  // Windows can report a successful cross-volume copy even when it could
  // not remove the original. Keep the catalog pointing at the original.
  if (FileSystemEntity.typeSync(source, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FileSystemException(
      'The video was copied but the original could not be removed',
      source,
    );
  }
}
