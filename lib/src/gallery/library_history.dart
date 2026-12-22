import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import 'gameplay_recording_library.dart';
import 'recording_groups.dart';

/// The editor and the gallery share a view of opened recordings and the
/// published MP4s that are still present in the app's export directory.
final class LibraryHistory extends ChangeNotifier {
  LibraryHistory({required this._catalog, required this.exportDirectory}) {
    _annotations = _annotationKeys();
    _catalog.annotatedClips.addListener(_annotationsChanged);
  }

  final Directory exportDirectory;
  final ClipRatingStore _catalog;
  final _viewed = <ClipFileKey>{};
  final _pending = <ClipFileKey>{};
  Set<ClipFileKey> _recordings = const {};
  late Set<ClipFileKey> _annotations;
  int _revision = 0;
  List<GameplayRecordingClip> _exports = const [];
  int _scan = 0;
  bool _disposed = false;

  late final Set<ClipFileKey> viewed = UnmodifiableSetView(_viewed);
  List<GameplayRecordingClip> get exports => _exports;

  /// Do not flash a New marker or retain an old file in New recordings
  /// while its first lookup is still in flight.
  bool isUnseen(ClipFileKey key) =>
      !_pending.contains(key) && !_viewed.contains(key);

  Future<void> markViewed(ClipRatingSource source) async {
    final key = source.fileKey;
    if (_disposed || !_viewed.add(key)) return;
    _pending.remove(key);
    _revision++;
    notifyListeners();
    try {
      await _catalog.markViewed(source);
    } catch (error) {
      if (!_disposed && _viewed.remove(key)) notifyListeners();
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
    if (changes.isNotEmpty) {
      _revision++;
      unawaited(
        _readViewed(
          changes.where(
            (key) => _recordings.contains(key) || _viewed.contains(key),
          ),
        ),
      );
    }
  }

  Future<void> refresh() async {
    if (_disposed) return;
    await Future.wait([_readViewed(_recordings), _refreshExports()]);
  }

  /// A folder scan only needs lookups for new or replaced files. Resume
  /// and manual refresh also check for opens made in another window.
  Future<void> loadViewed(Iterable<ClipFileKey> keys) async {
    if (_disposed) return;
    final previous = _recordings;
    _recordings = keys.toSet();
    final added = _recordings.difference(previous);
    _pending.addAll(added);
    await _readViewed(added);
  }

  Future<void> _readViewed(Iterable<ClipFileKey> keys) async {
    final requested = keys.toList();
    if (requested.isEmpty) return;
    final revision = _revision;
    try {
      final saved = await _catalog.readViewed(requested);
      if (_disposed) return;
      if (revision != _revision) {
        await _readViewed(requested);
        return;
      }
      var changed = false;
      for (final key in requested) {
        if (_pending.remove(key)) changed = true;
        if (saved.contains(key) ? _viewed.add(key) : _viewed.remove(key)) {
          changed = true;
        }
      }
      if (changed) notifyListeners();
    } catch (error) {
      debugPrint('Could not read recording history: $error');
      final before = _pending.length;
      _pending.removeAll(requested);
      if (!_disposed && _pending.length != before) notifyListeners();
    }
  }

  Future<void> _refreshExports() async {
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
    final sorted = sortedRecordings(files);
    if (listEquals(_exports, sorted)) return;
    _exports = List.unmodifiable(sorted);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _catalog.annotatedClips.removeListener(_annotationsChanged);
    super.dispose();
  }
}
