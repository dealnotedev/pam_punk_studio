import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'gameplay_recording_library.dart';
import 'gameplay_recording_sources.dart';
import 'video_engine.dart';

class HighlightsGalleryController
    extends ValueNotifier<GameplayRecordingScan?> {
  HighlightsGalleryController({
    this.initialFolder,
    this.discoverSources,
    this.persistFolders = false,
    Directory? exportDirectory,
  }) : _exportDirectory = exportDirectory ?? VideoEngine.exportDirectory,
       super(null);

  static const _refreshInterval = Duration(seconds: 5);
  static const _recordingCooldown = Duration(seconds: 4);

  final String? initialFolder;
  final Future<List<GameplayRecordingSource>> Function()? discoverSources;
  final bool persistFolders;
  final Directory _exportDirectory;

  List<String>? _manualFolders;
  List<GameplayRecordingSource>? _sources;
  Timer? _timer;
  bool _discoveryFailed = false;
  bool _scanning = false;
  bool _refreshRequested = false;
  bool _disposed = false;

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(_refreshInterval, (_) => unawaited(refresh()));
    unawaited(refresh(discover: true));
  }

  Future<void> refresh({bool discover = false}) async {
    if (_disposed) return;
    _refreshRequested |= discover;
    if (_scanning) return;
    _scanning = true;
    try {
      do {
        final findSources = _refreshRequested || _sources == null;
        _refreshRequested = false;
        _manualFolders ??= [
          if (persistFolders) ...await loadGameplayRecordingFolders(),
          ?initialFolder,
        ];
        if (_disposed) return;
        if (findSources) await _discover();
        if (_disposed) return;
        final scan = await scanGameplayRecordingFolders(
          [
            ..._sources!,
            for (final path in _manualFolders!)
              GameplayRecordingSource(
                path: path,
                kind: GameplayRecordingSourceKind.custom,
              ),
          ],
          cutoff: DateTime.now().subtract(_recordingCooldown),
          excludedDirectory: _exportDirectory,
          isCancelled: () => _disposed || _refreshRequested,
        );
        if (_disposed) return;
        if (_refreshRequested) continue;
        final next = GameplayRecordingScan(
          folders: scan.folders,
          hasUnreadableFolders: _discoveryFailed || scan.hasUnreadableFolders,
        );
        if (!_sameScan(value, next)) value = next;
      } while (_refreshRequested);
    } finally {
      _scanning = false;
    }
  }

  Future<void> _discover() async {
    try {
      _sources =
          await (discoverSources?.call() ??
              (initialFolder == null
                  ? discoverGameplayRecordingSources()
                  : Future.value(const <GameplayRecordingSource>[])));
      _discoveryFailed = false;
    } catch (_) {
      _sources ??= const [];
      _discoveryFailed = true;
    }
  }

  Future<void> addFolder(String path) async {
    final folders = _manualFolders!;
    if (folders.any((folder) => _sameFolder(folder, path))) return;
    final updated = [...folders, path];
    if (persistFolders) await saveGameplayRecordingFolders(updated);
    if (_disposed) return;
    _manualFolders = updated;
    await refresh(discover: true);
  }

  bool _sameFolder(String first, String second) {
    if (!Platform.isWindows) return first == second;
    return first.replaceAll('/', '\\').toLowerCase() ==
        second.replaceAll('/', '\\').toLowerCase();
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
