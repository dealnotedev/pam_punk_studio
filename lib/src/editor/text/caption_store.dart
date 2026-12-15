import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../catalog/clip_file_key.dart';
import '../../catalog/clip_rating_store.dart';
import '../../export/encoding_plan.dart';
import '../../media/video_engine.dart';
import 'caption.dart';

part 'caption_project.dart';

final class ProjectConflictException implements Exception {
  const ProjectConflictException();
}

final class ProjectRecovery {
  ProjectRecovery._(
    this.project,
    this.file,
    this._key,
    this._original,
    this.fromBackup,
    _Salvage report,
  ) : framingReset = report.framingReset,
      omitted = List.unmodifiable(report.omitted),
      adjusted = List.unmodifiable(report.adjusted);

  final CaptionProject project;
  final File file;
  final bool framingReset;
  final bool fromBackup;
  final ClipFileKey _key;
  final List<int> _original;

  /// One-based record numbers in the original project, before sorting.
  final List<int> omitted, adjusted;
}

Future<List<int>?> _read(File file) async {
  try {
    return await file.readAsBytes();
  } on PathNotFoundException {
    return null;
  }
}

/// Flush and verify a sibling file before publishing a snapshot or backup.
Future<void> _publish(
  File file,
  List<int> bytes, {
  List<int>? replacing,
  bool check = true,
}) async {
  await file.parent.create(recursive: true);
  final temp = File('${file.path}.${_newId()}.tmp');
  try {
    await temp.writeAsBytes(bytes, flush: true);
    if (!listEquals(await temp.readAsBytes(), bytes)) {
      throw FileSystemException('Project verification failed', temp.path);
    }
    if (check && !listEquals(await _read(file), replacing)) {
      throw const ProjectConflictException();
    }
    await temp.rename(file.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

/// One local project per recording version, using the gallery's file identity.
class CaptionStore {
  CaptionStore({this.directory});

  final Directory? directory;

  Future<ClipFileKey> identify(VideoInfo video) async =>
      (await ClipRatingSource.fromVideo(video)).fileKey;

  Directory _folder() {
    if (directory case final folder?) return folder;
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) {
      throw const FileSystemException('Local application data unavailable');
    }
    return Directory.fromUri(
      Directory(local).absolute.uri.resolve('Pam%20Punk%20Studio/captions/'),
    );
  }

  File projectFile(ClipFileKey key) =>
      File.fromUri(_folder().uri.resolve('${_binding(key)}.json'));

  Future<CaptionProject?> readProject(ClipFileKey key) async {
    final bytes = await _read(projectFile(key));
    return bytes == null ? null : _decode(key, _parse(bytes));
  }

  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {
    final file = projectFile(key);
    final bytes = project._encode(key);
    final previous = await _read(file);
    if (previous != null) {
      final data = _parse(previous);
      final current = _decode(key, data);
      if (current.projectId != project.projectId) {
        throw const ProjectConflictException();
      }
      if (listEquals(bytes, previous)) return;
      // Keep the original format available even after multiple v6 autosaves.
      final suffix = data['version'] == 6 ? 'bak' : 'legacy.bak';
      await _publish(File('${file.path}.$suffix'), previous, check: false);
    }
    await _publish(file, bytes, replacing: previous);
  }

  /// Keep the original filename for a manual restore. Each attempt gets its
  /// own directory, so repeated rescue attempts can never overwrite each other.
  Future<File> saveCopy(
    ClipFileKey key,
    CaptionProject project,
    Directory directory,
  ) async {
    final bytes = project._encode(key);
    await directory.create(recursive: true);
    final target = await directory.createTemp('Pam-project-');
    final copy = CaptionStore(directory: target).projectFile(key);
    await _publish(copy, bytes);
    return copy;
  }

  /// Recovery is opt-in. Never modify the active binding during inspection.
  Future<ProjectRecovery> recover(ClipFileKey key, VideoInfo video) async {
    final file = projectFile(key);
    final original = await file.readAsBytes();
    var fromBackup = false;
    Map<String, dynamic> data;
    try {
      data = _parse(original);
    } on NewerProjectException {
      rethrow;
    } on FormatException {
      final backup =
          await _read(File('${file.path}.bak')) ??
          await _read(File('${file.path}.legacy.bak'));
      if (backup == null) rethrow;
      data = _parse(backup);
      fromBackup = true;
    }
    final report = _Salvage(video);
    final project = _decode(key, data, salvage: report);
    final folder = Directory.fromUri(_folder().uri.resolve('recovery/'));
    final copy = await saveCopy(key, project, folder);
    return ProjectRecovery._(project, copy, key, original, fromBackup, report);
  }

  Future<void> _archive(File file, List<int> original) =>
      _publish(File('${file.path}.${_newId()}.damaged.bak'), original);

  Future<void> restore(ClipFileKey key, ProjectRecovery recovery) async {
    final file = projectFile(key);
    final bytes = recovery.project._encode(key);
    if (key != recovery._key ||
        !listEquals(await _read(recovery.file), bytes) ||
        !listEquals(await _read(file), recovery._original)) {
      throw const ProjectConflictException();
    }
    await _archive(file, recovery._original);
    await _publish(file, bytes, replacing: recovery._original);
  }

  Future<void> startFresh(ClipFileKey key, {VideoInfo? video}) async {
    final file = projectFile(key);
    final original = await file.readAsBytes();
    try {
      final active = _decode(key, _parse(original));
      if (video == null || active.fits(video)) {
        throw const ProjectConflictException();
      }
    } on NewerProjectException {
      rethrow;
    } on FormatException {
      // An unreadable document can only be archived verbatim.
    }
    await _archive(file, original);
    if (!listEquals(await _read(file), original)) {
      throw const ProjectConflictException();
    }
    await file.delete();
  }

  /// Called only for a deliberate catalog relink. The original can be used
  /// throughout staging and is still recoverable if the process is interrupted.
  Future<void> relink(
    ClipFileKey from,
    ClipFileKey to,
    Future<void> Function() commit, {
    VideoInfo? video,
  }) async {
    if (from == to) return commit();
    final source = projectFile(from);
    final original = await _read(source);
    if (original == null) return commit();
    final target = projectFile(to);
    final project = _decode(from, _parse(original));
    if (video != null && !project.fits(video)) {
      throw const FormatException('Project does not fit the relink target');
    }
    final staged = project._encode(to);
    await _publish(target, staged);
    try {
      if (!listEquals(await _read(source), original)) {
        throw const ProjectConflictException();
      }
      await commit();
    } catch (_) {
      if (listEquals(await _read(target), staged)) await target.delete();
      rethrow;
    }
    try {
      if (listEquals(await _read(source), original)) {
        await source.rename('${source.path}.${_newId()}.relinked.bak');
      }
    } on FileSystemException {
      // The catalog committed. Keep the old binding in place if locked.
    }
  }

  Future<List<Caption>> read(ClipFileKey key) async =>
      (await readProject(key))?.layers ?? const [];

  Future<void> write(ClipFileKey key, List<Caption> layers) async {
    final previous = await readProject(key);
    await writeProject(
      key,
      CaptionProject(
        projectId: previous?.projectId,
        start: previous?.start ?? Duration.zero,
        end: previous?.end,
        crop: previous?.crop,
        layers: layers,
      ),
    );
  }
}
