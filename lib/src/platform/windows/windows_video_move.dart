import 'dart:developer' show log;
import 'dart:ffi';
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
    final from = arena.pcwstr(source);
    final to = arena.pcwstr(target);
    // Keep all 100-nanosecond ticks, including those lost in a Dart DateTime.
    final before = arena<WIN32_FILE_ATTRIBUTE_DATA>();
    final read = GetFileAttributesEx(from, GetFileExInfoStandard, before);
    if (!read.value) {
      throw FileSystemException(
        'Could not read the video creation time',
        source,
        OSError('GetFileAttributesEx', read.error.code),
      );
    }

    // Excluding MOVEFILE_REPLACE_EXISTING makes Windows enforce the conflict
    // check at the actual move, including a copy to a different volume.
    final result = MoveFileEx(
      from,
      to,
      MOVEFILE_COPY_ALLOWED | MOVEFILE_WRITE_THROUGH,
    );
    if (!result.value) {
      final error = OSError(
        result.error.toHRESULT().message,
        result.error.code,
      );
      // A failed move can leave the error code unset when the name is taken.
      if (result.error == ERROR_ALREADY_EXISTS ||
          result.error == ERROR_FILE_EXISTS ||
          (result.error == ERROR_SUCCESS && File(target).existsSync())) {
        throw PathExistsException(target, error);
      }
      throw FileSystemException('Could not move the video', target, error);
    }
    _restoreCreationTime(arena, to, before.ref);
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

// A cross-volume copy can receive a fresh creation time. The move has already
// succeeded, so a metadata error must not leave the catalog at the old path.
void _restoreCreationTime(
  Arena arena,
  PCWSTR target,
  WIN32_FILE_ATTRIBUTE_DATA before,
) {
  final opened = CreateFile(
    target,
    FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES,
    FILE_SHARE_READ | FILE_SHARE_WRITE,
    null,
    OPEN_EXISTING,
    FILE_FLAG_OPEN_REPARSE_POINT,
    null,
  );
  if (!opened.value.isValid) {
    log('Could not open the moved video attributes', error: opened.error);
    return;
  }
  final handle = arena.using(opened.value, CloseHandle);
  // Inspect and update the same file even if the target path changes.
  final after = arena<BY_HANDLE_FILE_INFORMATION>();
  final read = GetFileInformationByHandle(handle, after);
  if (!read.value) {
    log('Could not check the moved video creation time', error: read.error);
    return;
  }
  if (before.nFileSizeHigh != after.ref.nFileSizeHigh ||
      before.nFileSizeLow != after.ref.nFileSizeLow) {
    return;
  }
  final original = before.ftCreationTime;
  final current = after.ref.ftCreationTime;
  if (original.dwHighDateTime == current.dwHighDateTime &&
      original.dwLowDateTime == current.dwLowDateTime) {
    return;
  }
  final set = SetFileTime(
    handle,
    original.toNative(allocator: arena),
    null,
    null,
  );
  if (!set.value) {
    log('Could not restore the video creation time', error: set.error);
  }
}
