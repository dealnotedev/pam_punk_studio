import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

typedef DiskSpace = ({int availableBytes, int totalBytes});

/// Both values respect the current user's quota on the volume.
DiskSpace? diskSpace(Directory directory) {
  if (!Platform.isWindows) return null;
  return using((arena) {
    final available = arena<Uint64>();
    final total = arena<Uint64>();
    final result = GetDiskFreeSpaceEx(
      arena.pcwstr(directory.absolute.path),
      available,
      total,
      null,
    );
    if (!result.value) return null;
    return (availableBytes: available.value, totalBytes: total.value);
  });
}
