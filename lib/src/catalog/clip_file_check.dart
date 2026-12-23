import 'dart:io';

import 'clip_file_key.dart';

enum ClipFileStatus { present, absent, unavailable }

/// Checks recorded file versions, including paths outside the gallery.
/// Use a fresh instance per scan so an offline drive can be checked again.
final class ClipFileCheck {
  final _offlineRoots = <Uri>{};

  Future<({ClipFileStatus status, int? createdAtUs})> check(
    String path,
    ClipFileKey key, {
    bool verifyAbsence = true,
  }) async {
    final file = File(path);
    if (_offlineRoots.isNotEmpty && _offlineRoots.contains(_root(file))) {
      return (status: ClipFileStatus.unavailable, createdAtUs: null);
    }
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.file &&
        clipFileKey(path, stat.size, stat.modified) == key) {
      return (
        status: ClipFileStatus.present,
        createdAtUs: stat.changed.microsecondsSinceEpoch,
      );
    }
    if (stat.type == FileSystemEntityType.notFound &&
        (!verifyAbsence || !await _isAbsentFromAvailableStorage(file))) {
      return (status: ClipFileStatus.unavailable, createdAtUs: null);
    }
    return (status: ClipFileStatus.absent, createdAtUs: null);
  }

  Future<bool> _isAbsentFromAvailableStorage(File file) async {
    try {
      // stat reports every lookup error as notFound. lastModified preserves
      // the OS error so an inaccessible file is distinct from an absent file.
      await file.lastModified();
      return false;
    } on PathNotFoundException catch (error) {
      final code = error.osError?.errorCode;
      if (code != 2 && !(Platform.isWindows && code == 3)) return false;
    } on FileSystemException {
      return false;
    }
    // Only cache failures since a drive can disconnect during a long scan.
    final root = _root(file);
    try {
      if (await Directory.fromUri(root).exists()) return true;
    } on FileSystemException {
      return false;
    }
    _offlineRoots.add(root);
    return false;
  }

  static Uri _root(File file) {
    if (!Platform.isWindows) return Uri.directory('/');
    // Keep the drive letter or the share name and UNC host.
    final uri = file.absolute.uri;
    return uri.replace(pathSegments: [uri.pathSegments.first, '']);
  }
}
