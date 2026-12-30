import 'dart:developer' show log;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../platform/windows/disk_space.dart';

final class ExportWorkspace {
  ExportWorkspace._(this._directory, this.work, this._lease);

  final Directory _directory;
  final Directory work;
  final RandomAccessFile _lease;
  bool _cleanupAttempted = false;
  bool get cleanupAttempted => _cleanupAttempted;

  static const _prefix = '.pam-punk-studio-encode-';
  // The encoder always specifies its muxer, including for audio-only files.
  static const candidateName = 'candidate';
  static String _name(FileSystemEntity entry) =>
      entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
  static File _owner(Directory job) => File.fromUri(job.uri.resolve('.owner'));
  static String _stamp(Directory job) =>
      'Pam Punk Studio export v1\n${_name(job)}';

  static Directory? get defaultRoot {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) return null;
    return Directory.fromUri(
      Directory(local).absolute.uri.resolve('Pam%20Punk%20Studio/encode/'),
    );
  }

  static String? _volume(Directory directory) {
    if (!Platform.isWindows) return null;
    return using((arena) {
      final buffer = arena.pwstrBuffer(32768);
      final result = GetVolumePathName(
        arena.pcwstr(directory.absolute.path),
        buffer,
        32768,
      );
      return result.value ? buffer.toDartString().toLowerCase() : null;
    });
  }

  /// Keep intermediate frames out of the user's videos folder whenever
  /// possible. The final rename must stay on the same volume.
  static Future<Directory> _root(Directory output, Directory? preferred) async {
    if (preferred != null) {
      try {
        await preferred.create(recursive: true);
        final target = _volume(output);
        if (target != null && target == _volume(preferred)) return preferred;
      } on FileSystemException {
        // Local app data may be unavailable on a managed machine.
      }
    }
    return output;
  }

  static Future<ExportWorkspace> open(
    Directory output, {
    Directory? preferred,
  }) async {
    final root = await _root(output, preferred);
    await _recover(root);
    final directory = await root.createTemp(_prefix);
    RandomAccessFile? lease;
    try {
      lease = await _owner(directory).open(mode: FileMode.write);
      await lease.lock(FileLock.exclusive);
      await lease.writeString(_stamp(directory));
      await lease.flush();
      final work = await Directory.fromUri(directory.uri.resolve('work/'))
          .create();
      return ExportWorkspace._(directory, work, lease);
    } catch (_) {
      await lease?.close();
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  static final _scratchName = RegExp(
    r'^(?:effects\.bin|sounds\.pcm|duck\.f32|layers\.graph|timing-audio\.graph|'
    r'layer-\d+(?:\.pngs|-\d+\.png|\.ffconcat)|pamloop-\d+\.yuv|'
    r'x265-pass\.log(?:\.cutree)?(?:\.temp)?)$',
  );

  static Future<void> _recover(Directory root) async {
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    try {
      await for (final job in root.list(followLinks: false)) {
        if (job is! Directory || !_name(job).startsWith(_prefix)) continue;
        try {
          await _recoverJob(job, cutoff);
        } on FileSystemException {
          // A live export holds an exclusive lock. Other instances may
          // also have recovered this job since the directory listing.
        }
      }
    } on FileSystemException {
      // A writable output folder need not permit directory enumeration.
    }
  }

  static Future<void> _recoverJob(Directory job, DateTime cutoff) async {
    final owner = _owner(job);
    final stamp = _stamp(job);
    if (await FileSystemEntity.type(owner.path, followLinks: false) !=
            FileSystemEntityType.file ||
        !(await owner.lastModified()).isBefore(cutoff) ||
        await owner.length() != stamp.length) {
      return;
    }
    final lease = await owner.open();
    try {
      await lease.lock(FileLock.shared);
      if (String.fromCharCodes(await lease.read(stamp.length)) != stamp) {
        return;
      }
      // Validate the entire inventory first. Never recursively delete an
      // abandoned directory, even if its name and marker look familiar.
      final files = <File>[];
      Directory? work;
      await for (final entry in job.list(followLinks: false)) {
        if (entry is File && _name(entry) == '.owner') continue;
        // Older versions named every candidate after the MP4 container.
        if (entry is File &&
            (_name(entry) == candidateName ||
                _name(entry) == 'candidate.mp4')) {
          files.add(entry);
        } else if (entry is Directory && _name(entry) == 'work') {
          work = entry;
          await for (final file in entry.list(followLinks: false)) {
            if (file is! File || !_scratchName.hasMatch(_name(file))) return;
            files.add(file);
          }
        } else {
          return;
        }
      }
      for (final file in files) {
        await file.delete();
      }
      await work?.delete();
    } finally {
      await lease.close();
    }
    await owner.delete();
    await job.delete();
  }

  Future<void> clearScratch() async {
    _cleanupAttempted = true;
    try {
      await work.delete(recursive: true);
    } on FileSystemException catch (error) {
      log('Could not clean up export data', error: error);
    }
  }

  void close() {
    try {
      _lease.closeSync();
      final candidate = File.fromUri(_directory.uri.resolve(candidateName));
      if (candidate.existsSync()) candidate.deleteSync();
      if (work.existsSync()) return;
      _owner(_directory).deleteSync();
      _directory.deleteSync();
    } on FileSystemException catch (error) {
      log('Could not close export workspace', error: error);
    }
  }

  /// Never expose a placeholder at the final path. A zero flag mask forbids
  /// both replacement and a non-atomic copy across volumes on Windows.
  static File publish(File candidate, File output) {
    if (Platform.isWindows) {
      return using((arena) {
        final result = MoveFileEx(
          arena.pcwstr(candidate.path),
          arena.pcwstr(output.path),
          const MOVE_FILE_FLAGS(0),
        );
        if (result.value) return output;
        final error = OSError('MoveFileEx', result.error.code);
        if (result.error == ERROR_ALREADY_EXISTS ||
            result.error == ERROR_FILE_EXISTS) {
          throw PathExistsException(output.path, error);
        }
        throw FileSystemException(
          'Could not publish the export',
          output.path,
          error,
        );
      });
    }
    output.createSync(exclusive: true);
    try {
      return candidate.renameSync(output.path);
    } on FileSystemException {
      try {
        if (output.lengthSync() == 0) output.deleteSync();
      } on FileSystemException {
        // Preserve the original publication error.
      }
      rethrow;
    }
  }

  /// Account for the caller's volume quota. If the volume cannot report
  /// capacity, defer to the normal write and encoder error paths.
  static int? availableBytes(Directory directory) =>
      diskSpace(directory)?.availableBytes;
}
