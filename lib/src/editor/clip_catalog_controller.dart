import 'dart:async';

import 'package:flutter/foundation.dart';

import '../catalog/clip_rating_store.dart';
import '../media/video_engine.dart';

final class ClipCatalogState {
  const ClipCatalogState({
    this.metadata = const (rating: null, tags: <String>[]),
    this.loading = false,
    this.saving = false,
    this.loadFailed = false,
  });

  final ClipCatalogMetadata metadata;
  final bool loading;
  final bool saving;
  final bool loadFailed;

  int? get rating => metadata.rating;
  List<String> get tags => metadata.tags;
}

final class ClipCatalogController extends ValueNotifier<ClipCatalogState> {
  ClipCatalogController({
    required this._prepare,
    required this._readMetadata,
    required this._toggleRating,
    required this._saveTags,
  }) : super(const ClipCatalogState());

  final Future<ClipRatingSource> Function(VideoInfo) _prepare;
  final Future<ClipCatalogMetadata> Function(ClipRatingSource) _readMetadata;
  final Future<int?> Function(ClipRatingSource, int) _toggleRating;
  final Future<List<String>> Function(ClipRatingSource, List<String>) _saveTags;
  final _writes = <String, Future<void>>{};
  VideoInfo? _video;
  Future<ClipRatingSource>? _preparing;
  ClipRatingSource? _source;
  int _selection = 0;
  bool _disposed = false;

  Future<void> get pendingWrite async {
    await Future.wait(_writes.values.toList(growable: false));
  }

  /// The first decoded frame can arrive before the metadata query finishes.
  /// Reuse the file version already being prepared for this selection.
  Future<ClipRatingSource>? preparedSource(VideoInfo video) =>
      identical(video, _video) ? _preparing : null;

  void select(VideoInfo? video) {
    if (_disposed || identical(_video, video)) return;
    _video = video;
    if (video == null) {
      _selection++;
      _preparing = null;
      _source = null;
      value = const ClipCatalogState();
      return;
    }
    unawaited(_load(video));
  }

  Future<void> retry() async {
    if (value.loadFailed) await reload();
  }

  Future<void> reload() async {
    final video = _video;
    if (_disposed || video == null) return;
    await _load(video);
  }

  Future<void> _load(VideoInfo video) async {
    final selection = ++_selection;
    _source = null;
    _preparing = null;
    value = const ClipCatalogState(loading: true);
    try {
      final preparing = _prepare(video);
      _preparing = preparing;
      final source = await preparing;
      if (!_isActive(selection)) return;
      // The same file may be reopened before its previous write finishes.
      await _writes[source.pathKey];
      if (!_isActive(selection)) return;
      final metadata = await _readMetadata(source);
      if (!_isActive(selection)) return;
      _source = source;
      value = ClipCatalogState(metadata: metadata);
    } catch (_) {
      if (_isActive(selection)) {
        value = const ClipCatalogState(loadFailed: true);
      }
    }
  }

  /// Returns false when an active clip's write fails.
  Future<bool> rate(int stars) async {
    final source = _source;
    if (_disposed || source == null || value.saving) return true;
    final selection = _selection;
    final tags = value.tags;
    try {
      await _save(
        source,
        () async => (rating: await _toggleRating(source, stars), tags: tags),
      );
      return true;
    } catch (_) {
      return !_isActive(selection);
    }
  }

  Future<void> saveTags(VideoInfo video, List<String> tags) async {
    final source = _source;
    if (_disposed ||
        !identical(_video, video) ||
        source == null ||
        value.saving) {
      throw StateError('The clip details are not ready to save.');
    }
    final rating = value.rating;
    await _save(
      source,
      () async => (rating: rating, tags: await _saveTags(source, tags)),
    );
  }

  Future<void> _save(
    ClipRatingSource source,
    Future<ClipCatalogMetadata> Function() save,
  ) async {
    final selection = _selection;
    final previous = value.metadata;
    final write = save();
    final settled = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _writes[source.pathKey] = settled;
    value = ClipCatalogState(metadata: previous, saving: true);
    try {
      final metadata = await write;
      if (_isActive(selection)) value = ClipCatalogState(metadata: metadata);
    } catch (_) {
      if (_isActive(selection)) value = ClipCatalogState(metadata: previous);
      rethrow;
    } finally {
      if (identical(_writes[source.pathKey], settled)) {
        _writes.remove(source.pathKey);
      }
    }
  }

  bool _isActive(int selection) => !_disposed && selection == _selection;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
