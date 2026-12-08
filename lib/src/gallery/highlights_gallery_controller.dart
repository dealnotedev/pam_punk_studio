import 'dart:async';

import 'package:flutter/foundation.dart';

import 'gameplay_recording_library.dart';

class HighlightsGalleryController
    extends ValueNotifier<GameplayRecordingScan?> {
  HighlightsGalleryController({required this._library}) : super(null);

  static const _refreshInterval = Duration(seconds: 5);

  final RecordingLibrary _library;
  Timer? _timer;
  Future<void>? _refreshWork;
  bool _discoveryRequested = false;
  bool _disposed = false;

  void start() {
    if (_disposed || _timer != null) return;
    _timer = Timer.periodic(_refreshInterval, (_) => unawaited(refresh()));
    unawaited(refresh(discover: true));
  }

  Future<void> refresh({bool discover = false}) {
    if (_disposed) return Future.value();
    _discoveryRequested |= discover;
    return _refreshWork ??= Future<void>.microtask(_refresh);
  }

  Future<void> _refresh() async {
    try {
      while (!_disposed) {
        final discover = _discoveryRequested;
        _discoveryRequested = false;
        final next = await _library.scan(
          discover: discover,
          isCancelled: () => _disposed || _discoveryRequested,
        );
        if (_disposed) return;
        if (!_discoveryRequested && !_sameScan(value, next)) value = next;
        if (!_discoveryRequested) return;
      }
    } finally {
      _refreshWork = null;
    }
  }

  Future<void> addFolder(String path) async {
    if (_disposed) return;
    if (await _library.addFolder(path)) await refresh(discover: true);
  }

  bool _sameScan(GameplayRecordingScan? previous, GameplayRecordingScan next) {
    if (previous == null ||
        previous.hasUnreadableFolders != next.hasUnreadableFolders ||
        previous.folders.length != next.folders.length) {
      return false;
    }
    for (var index = 0; index < next.folders.length; index++) {
      final first = previous.folders[index];
      final second = next.folders[index];
      if (first.path != second.path ||
          !listEquals(first.kinds, second.kinds) ||
          !listEquals(first.clips, second.clips)) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
