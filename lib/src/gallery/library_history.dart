import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import 'gameplay_recording_library.dart';

/// The editor and the gallery share a view of opened recordings and the
/// published MP4s that are still present in the app's export directory.
final class LibraryHistory extends ChangeNotifier {
  LibraryHistory({
    required this._catalog,
    required this.exportDirectory,
    this._refreshProjects,
  }) {
    _annotations = _annotationKeys();
    _catalog.annotatedClips.addListener(_annotationsChanged);
  }

  final Directory exportDirectory;
  final ClipRatingStore _catalog;
  final Future<void> Function()? _refreshProjects;
  // A null entry is a recording awaiting its first catalog lookup.
  final _opened = <ClipFileKey, bool?>{};
  final _reads = <ClipFileKey, Object>{};
  late Set<ClipFileKey> _annotations;
  final _exports = ValueNotifier<List<GameplayRecordingClip>>(const []);
  int _scan = 0;
  bool _disposed = false;

  ValueListenable<List<GameplayRecordingClip>> get exports => _exports;

  /// Do not flash a New marker or retain an old file in New recordings
  /// while its first lookup is still in flight.
  bool isUnseen(ClipFileKey key) => _opened[key] == false;

  Future<void> markViewed(ClipRatingSource source) async {
    final key = source.fileKey;
    if (_disposed || _opened[key] == true) return;
    _reads.remove(key);
    _opened[key] = true;
    notifyListeners();
    try {
      await _catalog.markViewed(source);
    } catch (error) {
      if (!_disposed && _opened.containsKey(key)) {
        _opened[key] = false;
        notifyListeners();
      }
      debugPrint('Could not save recording history: $error');
    }
  }

  Set<ClipFileKey> _annotationKeys() =>
      _catalog.annotatedClips.value.map((clip) => clip.key).toSet();

  void _annotationsChanged() {
    final updated = _annotationKeys();
    final changes = {
      ...updated.difference(_annotations),
      ..._annotations.difference(updated),
    };
    _annotations = updated;
    // Relinking or deleting a catalog entry can change its viewed status.
    // Clearing the last tag or rating leaves the original row intact.
    unawaited(_readViewed(changes.where(_opened.containsKey)));
  }

  Future<void> refresh() async {
    if (_disposed) return;
    await Future.wait([
      _readViewed(_opened.keys),
      refreshExports(),
      ?_refreshProjects?.call(),
    ]);
  }

  /// A folder scan only needs lookups for new or replaced files. Resume
  /// and manual refresh also check for opens made in another window.
  Future<void> loadViewed(Iterable<ClipFileKey> keys) async {
    if (_disposed) return;
    final current = keys.toSet();
    _opened.removeWhere((key, _) => !current.contains(key));
    _reads.removeWhere((key, _) => !current.contains(key));
    final added = current.where((key) => !_opened.containsKey(key)).toList();
    for (final key in added) {
      _opened[key] = null;
    }
    await _readViewed(added);
  }

  Future<void> _readViewed(Iterable<ClipFileKey> keys) async {
    final requested = keys.toList();
    if (requested.isEmpty) return;
    // A new lookup or a local open supersedes just that file. Never restart
    // a full library read because one recording changed mid-scan.
    final request = Object();
    for (final key in requested) {
      _reads[key] = request;
    }
    Set<ClipFileKey>? saved;
    try {
      saved = await _catalog.readViewed(requested);
    } catch (error) {
      debugPrint('Could not read recording history: $error');
    }
    if (_disposed) return;
    var changed = false;
    for (final key in requested) {
      if (_reads[key] != request) continue;
      _reads.remove(key);
      final opened = saved?.contains(key) ?? _opened[key] ?? false;
      if (_opened[key] != opened) {
        _opened[key] = opened;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> refreshExports() async {
    if (_disposed) return;
    final revision = ++_scan;
    final files = <GameplayRecordingClip>[];
    try {
      // All profiles publish completed MP4s at the top level. Never
      // descend into a temporary workspace containing an unfinished file.
      await for (final entry in exportDirectory.list(followLinks: false)) {
        if (_disposed || revision != _scan) return;
        if (entry is! File || !entry.path.toLowerCase().endsWith('.mp4')) {
          continue;
        }
        try {
          final clip = await readGameplayRecordingClip(entry);
          if (clip != null) files.add(clip);
        } on FileSystemException {
          // A file may have been removed since the directory listing.
        }
      }
    } on PathNotFoundException {
      // The app creates the export directory on the first export.
    } on FileSystemException catch (error) {
      debugPrint('Could not read the export directory: $error');
      return;
    }
    if (_disposed || revision != _scan) return;
    files.sort(compareRecordingsNewestFirst);
    if (!listEquals(_exports.value, files)) {
      _exports.value = List.unmodifiable(files);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _exports.dispose();
    _catalog.annotatedClips.removeListener(_annotationsChanged);
    super.dispose();
  }
}
