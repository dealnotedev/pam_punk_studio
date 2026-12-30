import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../catalog/catalog_snapshot.dart';
import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../export/encoding_plan.dart' show AudioFormat;
import 'gameplay_recording_library.dart';

/// The editor and the gallery share a view of opened recordings and the
/// finished files that are still present in the app's export directory.
final class LibraryHistory extends ChangeNotifier {
  LibraryHistory({
    required this._catalog,
    required this.exportDirectory,
    this._applyProjects,
  }) {
    _catalog.viewedChanges.addListener(_viewedChanged);
  }

  final Directory exportDirectory;
  final ClipRatingStore _catalog;
  final void Function(CatalogSnapshot)? _applyProjects;
  // A null entry is a recording awaiting its first catalog lookup.
  final _opened = <ClipFileKey, bool?>{};
  final _reads = <ClipFileKey, Object>{};
  final _exports = ValueNotifier<List<GameplayRecordingClip>>(const []);
  int _scan = 0;
  bool _initialLoadStarted = false;
  bool _disposed = false;

  ValueListenable<List<GameplayRecordingClip>> get exports => _exports;

  /// Do not flash a New marker or retain an old file in New recordings
  /// while its first lookup is still in flight.
  bool isUnseen(ClipFileKey key) => _opened[key] == false;

  /// Explicit gallery commands report failures and update the badge only
  /// after the catalog publishes the committed change.
  Future<void> setViewed(ClipRatingSource source, bool viewed) =>
      viewed ? _catalog.markViewed(source) : _catalog.markNew(source.fileKey);

  Future<void> markViewed(ClipRatingSource source) async {
    final key = source.fileKey;
    if (_disposed) return;
    final alreadyViewed = _opened[key] == true;
    _reads.remove(key);
    if (!alreadyViewed) {
      _opened[key] = true;
      notifyListeners();
    }
    try {
      await _catalog.markViewed(source);
    } catch (error) {
      if (!alreadyViewed && !_disposed && _opened.containsKey(key)) {
        _opened[key] = false;
        notifyListeners();
      }
      debugPrint('Could not save recording history: $error');
    }
  }

  void _viewedChanged() {
    var changed = false;
    for (final MapEntry(:key, :value) in _catalog.viewedChanges.value.entries) {
      if (_reads.remove(key) == null && !_opened.containsKey(key)) continue;
      if (_opened[key] == value) continue;
      _opened[key] = value;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    await Future.wait([_refreshCatalog(), refreshExports()]);
  }

  Future<void> _refreshCatalog() async {
    if (!_initialLoadStarted) return _readViewed(_opened.keys);
    try {
      await _loadSnapshot(_opened.keys.toSet());
    } catch (error) {
      debugPrint('Could not refresh the catalog: $error');
    }
  }

  /// Resolve every version before the first gallery is published. Even an
  /// empty scan needs to check history for paths outside the gallery.
  Future<void> loadInitial(Set<ClipFileKey> found, DateTime startedAt) {
    _initialLoadStarted = true;
    return _loadSnapshot(found, startedAt: startedAt);
  }

  Future<void> _loadSnapshot(
    Set<ClipFileKey> found, {
    DateTime? startedAt,
  }) async {
    if (_disposed) return;
    final request = _beginRead(found);
    try {
      if (startedAt == null && !await _catalog.snapshotNeedsRefresh()) return;
      if (_disposed) return;
      final snapshot = await _catalog.loadSnapshot(
        applyProjects: _applyProjects,
      );
      if (!_disposed && startedAt != null) {
        await _catalog.cleanUpHistory(snapshot, found, startedAt);
      }
    } finally {
      if (_catalog.hasSnapshot) {
        _finishRead(found, request, _catalog.wasViewed);
      } else {
        // Leave unknown keys for the ordinary lookup when the gallery opens.
        _reads.removeWhere((_, pending) => pending == request);
      }
    }
  }

  /// Folder changes reuse the in-memory index. Resume and manual refresh
  /// also check for recordings opened in another window.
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
    final request = _beginRead(requested);
    if (_catalog.hasSnapshot) {
      _finishRead(requested, request, _catalog.wasViewed);
      return;
    }
    Set<ClipFileKey>? saved;
    try {
      saved = await _catalog.readViewed(requested);
    } catch (error) {
      debugPrint('Could not read recording history: $error');
    }
    _finishRead(requested, request, saved?.contains);
  }

  // A new lookup or a local open supersedes just that file. Never restart
  // a full library read because one recording changed mid-scan.
  Object _beginRead(Iterable<ClipFileKey> keys) {
    final request = Object();
    for (final key in keys) {
      _reads[key] = request;
    }
    return request;
  }

  void _finishRead(
    Iterable<ClipFileKey> requested,
    Object request,
    bool? Function(ClipFileKey)? wasViewed,
  ) {
    if (_disposed) return;
    var changed = false;
    for (final key in requested) {
      if (_reads[key] != request) continue;
      _reads.remove(key);
      final opened = wasViewed?.call(key) ?? _opened[key] ?? false;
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
      // All profiles publish completed files at the top level. Never
      // descend into a temporary workspace containing an unfinished file.
      await for (final entry in exportDirectory.list(followLinks: false)) {
        if (_disposed || revision != _scan) return;
        if (entry is! File) continue;
        if (!entry.path.toLowerCase().endsWith('.mp4') &&
            AudioFormat.fromPath(entry.path) == null) {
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
    _catalog.viewedChanges.removeListener(_viewedChanged);
    super.dispose();
  }
}
