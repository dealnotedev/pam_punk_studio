import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/windows/gameplay_recording_sources.dart';

const gameplayRecordingVideoExtensions = [
  'mp4',
  'mkv',
  'mov',
  'avi',
  'webm',
  'm4v',
  'wmv',
  'mpeg',
  'mpg',
  'mts',
  'm2ts',
  'ts',
  'flv',
];

bool acceptsGameplayRecordingVideo(String path) {
  final name = _fileName(path);
  final dot = name.lastIndexOf('.');
  return dot >= 0 &&
      gameplayRecordingVideoExtensions.contains(
        name.substring(dot + 1).toLowerCase(),
      );
}

typedef GameplayRecordingClip = ({
  String path,
  String name,
  String game,
  DateTime modified,
  int size,
});

class GameplayRecordingFolder {
  const GameplayRecordingFolder({
    required this.path,
    required this.kinds,
    required this.clips,
  });

  final String path;
  final List<GameplayRecordingSourceKind> kinds;
  final List<GameplayRecordingClip> clips;
}

class GameplayRecordingScan {
  const GameplayRecordingScan({
    required this.folders,
    required this.hasUnreadableFolders,
  });

  final List<GameplayRecordingFolder> folders;
  final bool hasUnreadableFolders;

  GameplayRecordingScan withoutClip(String path) {
    if (!folders.any(
      (folder) => folder.clips.any((clip) => clip.path == path),
    )) {
      return this;
    }
    final remaining = <GameplayRecordingFolder>[];
    for (final folder in folders) {
      final clips = folder.clips.where((clip) => clip.path != path).toList();
      if (clips.isEmpty) continue;
      remaining.add(
        clips.length == folder.clips.length
            ? folder
            : GameplayRecordingFolder(
                path: folder.path,
                kinds: folder.kinds,
                clips: List.unmodifiable(clips),
              ),
      );
    }
    remaining.sort(_compareFolders);
    return GameplayRecordingScan(
      folders: List.unmodifiable(remaining),
      hasUnreadableFolders: hasUnreadableFolders,
    );
  }
}

/// Discovers and scans recording folders and stores manually added folders.
class RecordingLibrary {
  RecordingLibrary({
    String? initialFolder,
    Future<List<GameplayRecordingSource>> Function()? discoverSources,
    this._exportDirectory,
    this._persistFolders = false,
    DateTime Function()? now,
  }) : _initialFolder = initialFolder,
       _discoverSources =
           discoverSources ??
           (initialFolder == null
               ? discoverGameplayRecordingSources
               : _noSources),
       _now = now ?? DateTime.now;

  static const _recordingFoldersKey = 'recording_folders';
  static const _recordingCooldown = Duration(seconds: 4);
  static const _emptyScan = GameplayRecordingScan(
    folders: [],
    hasUnreadableFolders: false,
  );

  final String? _initialFolder;
  final Future<List<GameplayRecordingSource>> Function() _discoverSources;
  final Directory? _exportDirectory;
  final bool _persistFolders;
  final DateTime Function() _now;
  late final _preferences = SharedPreferencesAsync();

  Future<List<String>>? _manualFolders;
  Future<void> _pendingAddition = Future<void>.value();
  List<GameplayRecordingSource>? _sources;
  Future<void>? _discovery;
  bool _discoveryFailed = false;
  _RecordingIndex? _index;
  var _lastScan = _emptyScan;

  /// Existing roots include empty folders, which can receive new recordings.
  List<String> get watchRoots => _index?.watchRoots ?? const [];

  DateTime? get nextRecordingCheck {
    final index = _index;
    if (index == null) return null;
    DateTime? earliest;
    for (final folder in index.folders.values) {
      for (final clip in folder.cooling.values) {
        final readyAt = clip.modified.add(_recordingCooldown);
        if (earliest == null || readyAt.isBefore(earliest)) earliest = readyAt;
      }
    }
    return earliest;
  }

  /// Reuses the discovered locations unless discovery is explicitly requested.
  /// Callers can discard the result when [isCancelled] has become true.
  Future<GameplayRecordingScan> scan({
    bool discover = false,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() ?? false) return _emptyScan;
    final manualFolders = await _getManualFolders().onError<Object>(
      (_, _) => [?_initialFolder],
    );
    if (isCancelled?.call() ?? false) return _emptyScan;
    await _ensureSources(discover: discover);
    if (isCancelled?.call() ?? false) return _emptyScan;

    final index = await _indexRecordingFolders(
      [
        ..._sources!,
        for (final path in manualFolders)
          GameplayRecordingSource(
            path: path,
            kind: GameplayRecordingSourceKind.custom,
          ),
      ],
      cutoff: _now().subtract(_recordingCooldown),
      excludedDirectory: _exportDirectory,
      isCancelled: isCancelled,
    );
    if (isCancelled?.call() ?? false) return _lastScan;
    _index = index;
    return _snapshot(index);
  }

  /// Rechecks changed paths and recordings whose write cooldown has elapsed.
  Future<GameplayRecordingScan> scanChanges(
    Map<String, Set<String>> changes, {
    bool Function()? isCancelled,
  }) async {
    final index = _index;
    if (index == null) return scan(isCancelled: isCancelled);
    final cutoff = _now().subtract(_recordingCooldown);
    for (final entry in index.folders.entries) {
      if (isCancelled?.call() ?? false) return _lastScan;
      final folder = entry.value;
      final paths = {
        ...?changes[entry.key],
        for (final clip in folder.cooling.values)
          if (!clip.modified.isAfter(cutoff)) clip.path,
      };
      if (paths.isNotEmpty) {
        await _refreshPaths(index, folder, paths, cutoff, isCancelled);
      }
    }
    if (isCancelled?.call() ?? false) return _lastScan;
    return _snapshot(index);
  }

  GameplayRecordingScan _snapshot(_RecordingIndex index) {
    final folders = [
      for (final folder in index.folders.values) ?folder.snapshot,
    ]..sort(_compareFolders);
    final hasUnreadableFolders =
        _discoveryFailed ||
        index.hasUnreadableRoots ||
        index.folders.values.any((folder) => folder.hasUnreadable);
    final previous = _lastScan;
    if (previous.hasUnreadableFolders == hasUnreadableFolders &&
        listEquals(previous.folders, folders)) {
      return previous;
    }
    return _lastScan = GameplayRecordingScan(
      folders: List.unmodifiable(folders),
      hasUnreadableFolders: hasUnreadableFolders,
    );
  }

  /// Adds and saves a manual folder. Duplicate paths are ignored.
  Future<bool> addFolder(String path) {
    final addition = _pendingAddition.then((_) => _addFolder(path));
    _pendingAddition = addition.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return addition;
  }

  Future<List<String>> _getManualFolders() async {
    final pending = _manualFolders ??= _loadManualFolders();
    try {
      return await pending;
    } catch (_) {
      if (identical(_manualFolders, pending)) _manualFolders = null;
      rethrow;
    }
  }

  Future<List<String>> _loadManualFolders() async {
    try {
      final saved = _persistFolders
          ? await _preferences.getStringList(_recordingFoldersKey)
          : null;
      return [...?saved?.where((path) => path.isNotEmpty), ?_initialFolder];
    } on TypeError {
      return [?_initialFolder];
    }
  }

  Future<bool> _addFolder(String path) async {
    if (path.isEmpty) return false;
    final folders = await _getManualFolders();
    final key = _directoryKey(Directory(path).absolute.path);
    if (folders.any(
      (folder) => _directoryKey(Directory(folder).absolute.path) == key,
    )) {
      return false;
    }
    final updated = [...folders, path];
    if (_persistFolders) {
      await _preferences.setStringList(_recordingFoldersKey, updated);
    }
    _manualFolders = Future.value(updated);
    return true;
  }

  Future<void> _ensureSources({required bool discover}) async {
    if (_discovery case final pending?) {
      await pending;
      return;
    }
    if (!discover && _sources != null) return;
    final pending = _discovery = _refreshSources();
    try {
      await pending;
    } finally {
      _discovery = null;
    }
  }

  Future<void> _refreshSources() async {
    try {
      _sources = List.unmodifiable(await _discoverSources());
      _discoveryFailed = false;
    } catch (_) {
      _sources ??= const [];
      _discoveryFailed = true;
    }
  }

  static Future<List<GameplayRecordingSource>> _noSources() async => [];
}

typedef _RecordingRoot = ({
  Directory directory,
  String canonicalKey,
  Set<GameplayRecordingSourceKind> kinds,
});

final class _RecordingIndex {
  _RecordingIndex(this.folders, this.excludedKey, this.hasUnreadableRoots);

  final Map<String, _IndexedRecordingFolder> folders;
  final String? excludedKey;
  final bool hasUnreadableRoots;
  late final watchRoots = List<String>.unmodifiable(folders.keys);
  late final skippedDirectories = {
    for (final folder in folders.values) folder.root.canonicalKey,
    ?excludedKey,
  };
}

final class _IndexedRecordingFolder {
  _IndexedRecordingFolder(this.root);

  final _RecordingRoot root;
  final directories = <String>{};
  final cooling = <String, GameplayRecordingClip>{};
  final _ready = <String, GameplayRecordingClip>{};
  bool hasUnreadable = false;
  GameplayRecordingFolder? _snapshot;

  GameplayRecordingFolder? get snapshot {
    if (_ready.isEmpty) return null;
    return _snapshot ??= GameplayRecordingFolder(
      path: root.directory.path,
      kinds: List.unmodifiable(
        GameplayRecordingSourceKind.values.where(root.kinds.contains),
      ),
      clips: List.unmodifiable(_ready.values.toList()..sort(_compareClips)),
    );
  }

  void updateClip(String key, GameplayRecordingClip? clip, DateTime cutoff) {
    if (clip != null && clip.modified.isAfter(cutoff)) {
      cooling[key] = clip;
      clip = null;
    } else {
      cooling.remove(key);
    }
    if (_ready[key] == clip) return;
    if (clip == null) {
      _ready.remove(key);
    } else {
      _ready[key] = clip;
    }
    _snapshot = null;
  }

  void removeSubtree(String key) {
    bool contains(String path) => _isWithinDirectory(path, key);
    directories.removeWhere(contains);
    cooling.removeWhere((path, _) => contains(path));
    final count = _ready.length;
    _ready.removeWhere((path, _) => contains(path));
    if (_ready.length != count) _snapshot = null;
  }
}

Future<_RecordingIndex> _indexRecordingFolders(
  List<GameplayRecordingSource> sources, {
  required DateTime cutoff,
  Directory? excludedDirectory,
  bool Function()? isCancelled,
}) async {
  final excludedKey = excludedDirectory == null
      ? null
      : await _canonicalDirectoryKey(excludedDirectory.absolute);
  final excludedPrefix = excludedKey == null
      ? null
      : excludedKey + Platform.pathSeparator;
  final roots = <String, _RecordingRoot>{};
  var hasUnreadableFolders = false;
  for (final source in sources) {
    if (isCancelled?.call() ?? false) break;
    if (source.path.isEmpty) continue;
    final root = Directory(source.path).absolute;
    try {
      if (!await root.exists()) continue;
      final canonicalKey = await _canonicalDirectoryKey(root);
      if (excludedPrefix != null &&
          (canonicalKey == excludedKey ||
              canonicalKey.startsWith(excludedPrefix))) {
        continue;
      }
      final existing = roots.putIfAbsent(
        canonicalKey,
        () => (directory: root, canonicalKey: canonicalKey, kinds: {}),
      );
      existing.kinds.add(source.kind);
    } on FileSystemException {
      hasUnreadableFolders = true;
    }
  }

  final index = _RecordingIndex(
    {
      for (final root in roots.values)
        root.directory.path: _IndexedRecordingFolder(root),
    },
    excludedKey,
    hasUnreadableFolders,
  );
  await Future.wait([
    for (final folder in index.folders.values)
      _scanDirectory(
        folder,
        folder.root.directory,
        folder.root.canonicalKey,
        index.skippedDirectories,
        cutoff,
        isCancelled,
      ),
  ]);
  return index;
}

Future<void> _refreshPaths(
  _RecordingIndex index,
  _IndexedRecordingFolder folder,
  Set<String> paths,
  DateTime cutoff,
  bool Function()? isCancelled,
) async {
  final rootKey = folder.root.canonicalKey;
  final watchedPath = _directoryKey(folder.root.directory.path);
  final nestedRoots = index.skippedDirectories
      .where((key) => key != rootKey && _isWithinDirectory(key, rootKey))
      .toList();
  final scannedDirectories = <String>{};

  for (final path in paths) {
    if (isCancelled?.call() ?? false) return;
    var entry = File(path).absolute;
    final eventPath = _directoryKey(entry.path);
    if (!_isWithinDirectory(eventPath, watchedPath)) continue;
    var key = rootKey + eventPath.substring(watchedPath.length);
    if (nestedRoots.any((root) => _isWithinDirectory(key, root))) continue;

    // Some watchers deliver a child event before the new parent directory.
    while (key != rootKey) {
      final parent = entry.parent;
      final parentKey =
          rootKey + _directoryKey(parent.path).substring(watchedPath.length);
      if (folder.directories.contains(parentKey)) break;
      entry = File(parent.path);
      key = parentKey;
    }
    if (scannedDirectories.any((dir) => _isWithinDirectory(key, dir))) continue;

    try {
      final type = await FileSystemEntity.type(entry.path, followLinks: false);
      if (isCancelled?.call() ?? false) return;
      if (folder.directories.contains(key) || key == rootKey) {
        folder.removeSubtree(key);
      }
      if (type == FileSystemEntityType.directory) {
        scannedDirectories.add(key);
        await _scanDirectory(
          folder,
          Directory(entry.path),
          key,
          index.skippedDirectories,
          cutoff,
          isCancelled,
        );
      } else {
        final clip =
            type == FileSystemEntityType.file &&
                acceptsGameplayRecordingVideo(entry.path)
            ? await _readClip(entry, _gameName(folder, entry.parent))
            : null;
        if (isCancelled?.call() ?? false) return;
        folder.updateClip(key, clip, cutoff);
      }
    } on FileSystemException {
      folder.hasUnreadable = true;
    }
  }
}

Future<void> _scanDirectory(
  _IndexedRecordingFolder folder,
  Directory directory,
  String canonicalKey,
  Set<String> skippedDirectories,
  DateTime cutoff,
  bool Function()? isCancelled,
) async {
  // Preserve the configured path in clip IDs and open actions. Track the
  // canonical key separately so aliases still share one directory listing.
  final pending = [(directory, canonicalKey)];
  final separator = Platform.pathSeparator;
  while (pending.isNotEmpty && !(isCancelled?.call() ?? false)) {
    final (directory, canonicalKey) = pending.removeLast();
    folder.directories.add(canonicalKey);
    final game = _gameName(folder, directory);
    try {
      await for (final entry in directory.list(followLinks: false)) {
        if (isCancelled?.call() ?? false) break;
        if (entry is Directory) {
          final name = _fileName(entry.path);
          final childName = Platform.isWindows ? name.toLowerCase() : name;
          final childKey = canonicalKey + separator + childName;
          if (!skippedDirectories.contains(childKey)) {
            pending.add((entry, childKey));
          }
          continue;
        }
        if (entry is! File || !acceptsGameplayRecordingVideo(entry.path)) {
          continue;
        }
        try {
          final clip = await _readClip(entry, game);
          if (clip != null) {
            final name = Platform.isWindows
                ? clip.name.toLowerCase()
                : clip.name;
            folder.updateClip(canonicalKey + separator + name, clip, cutoff);
          }
        } on FileSystemException {
          folder.hasUnreadable = true;
        }
      }
    } on FileSystemException {
      folder.hasUnreadable = true;
    }
  }
}

Future<GameplayRecordingClip?> _readClip(File file, String game) async {
  final stat = await file.stat();
  if (stat.type != FileSystemEntityType.file || stat.size == 0) return null;
  final path = Platform.isWindows ? file.path.replaceAll('/', r'\') : file.path;
  return (
    path: path,
    name: _fileName(path),
    game: game,
    modified: stat.modified,
    size: stat.size,
  );
}

String _gameName(_IndexedRecordingFolder folder, Directory directory) =>
    _directoryKey(directory.path) == _directoryKey(folder.root.directory.path)
    ? ''
    : _fileName(directory.path);

bool _isWithinDirectory(String path, String directory) =>
    path == directory || path.startsWith(directory + Platform.pathSeparator);

int _compareClips(GameplayRecordingClip a, GameplayRecordingClip b) {
  final timeOrder = b.modified.compareTo(a.modified);
  return timeOrder == 0 ? a.path.compareTo(b.path) : timeOrder;
}

int _compareFolders(GameplayRecordingFolder a, GameplayRecordingFolder b) {
  final timeOrder = b.clips.first.modified.compareTo(a.clips.first.modified);
  return timeOrder == 0
      ? _directoryKey(a.path).compareTo(_directoryKey(b.path))
      : timeOrder;
}

String _fileName(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  return path.substring((slash > backslash ? slash : backslash) + 1);
}

Future<String> _canonicalDirectoryKey(Directory directory) async {
  try {
    return _directoryKey(await directory.resolveSymbolicLinks());
  } on FileSystemException {
    return _directoryKey(directory.path);
  }
}

String _directoryKey(String path) {
  if (!Platform.isWindows) return path.replaceFirst(RegExp(r'/+$'), '');
  final normalized = path.replaceAll('/', r'\').toLowerCase();
  final unprefixed = switch (normalized) {
    final value when value.startsWith(r'\\?\unc\') =>
      r'\\' + value.substring(8),
    final value when value.startsWith(r'\\?\') => value.substring(4),
    _ => normalized,
  };
  return unprefixed.replaceFirst(RegExp(r'\\+$'), '');
}
