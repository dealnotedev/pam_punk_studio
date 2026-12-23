import 'dart:async';

import 'package:flutter/foundation.dart';

import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import 'missing_clip_files.dart';

class MissingClipsController extends ValueNotifier<List<CatalogClip>> {
  MissingClipsController({
    required this._annotatedClips,
    required this._projectSources,
    required this._scanUpdates,
    required this._clearRecycled,
    required this._backfillCreationTimes,
  }) : super(const []) {
    _annotatedClips.addListener(_catalogChanged);
    _projectSources.addListener(_catalogChanged);
    _scanUpdates.addListener(refresh);
    _catalogChanged();
  }

  final ValueListenable<List<CatalogClip>> _annotatedClips;
  final ValueListenable<Map<ClipFileKey, CatalogClip>> _projectSources;
  final Listenable _scanUpdates;
  final Future<void> Function(CatalogClip) _clearRecycled;
  final Future<void> Function(Map<CatalogClip, int>) _backfillCreationTimes;
  final _recycling = <ClipFileKey>{};
  late Map<ClipFileKey, CatalogClip> _candidates;
  Future<void>? _check;
  bool _requested = false;
  bool _disposed = false;

  void beginRecycle(ClipFileKey key) {
    _recycling.add(key);
    _publish([
      for (final clip in value)
        if (clip.key != key) clip,
    ]);
  }

  void finishRecycle(ClipFileKey key) {
    _recycling.remove(key);
    refresh();
  }

  void refresh() {
    if (_disposed) return;
    _requested = true;
    _check ??= Future<void>.microtask(_checkFiles);
  }

  void _catalogChanged() {
    // A recording with edits and annotations needs just one check and card.
    _candidates = {
      ..._projectSources.value,
      for (final clip in _annotatedClips.value) clip.key: clip,
    };
    if (value.isNotEmpty) {
      _publish([
        for (final old in value)
          if (_candidates[old.key] case final clip?)
            if (clip.recycledAt == null) clip,
      ]);
    }
    refresh();
  }

  Future<void> _checkFiles() async {
    try {
      while (_requested && !_disposed) {
        _requested = false;
        final clips = _candidates;
        final result = await checkMissingClipFiles(clips.values);
        if (_disposed) return;
        if (!identical(clips, _candidates)) continue;
        _publish([
          for (final clip in result.missing)
            if (!_recycling.contains(clip.key)) clip,
        ]);
        if (result.creationTimes.isNotEmpty) {
          try {
            await _backfillCreationTimes(result.creationTimes);
          } catch (error) {
            debugPrint('Could not save clip creation times: $error');
          }
        }
        for (final clip in result.restored) {
          if (_disposed) return;
          if (_recycling.contains(clip.key)) continue;
          try {
            await _clearRecycled(clip);
          } catch (error) {
            debugPrint(
              'Could not update a restored clip in the catalog: $error',
            );
          }
        }
      }
    } finally {
      _check = null;
    }
  }

  void _publish(List<CatalogClip> clips) {
    if (!listEquals(value, clips)) value = List.unmodifiable(clips);
  }

  @override
  void dispose() {
    _disposed = true;
    _annotatedClips.removeListener(_catalogChanged);
    _projectSources.removeListener(_catalogChanged);
    _scanUpdates.removeListener(refresh);
    super.dispose();
  }
}
