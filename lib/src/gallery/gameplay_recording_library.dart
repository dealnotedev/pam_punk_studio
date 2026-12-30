import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;

import '../app/app_settings.dart';
import '../catalog/clip_file_key.dart';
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
  DateTime created,
  DateTime modified,
  int size,
});

extension RecordingFileKey on GameplayRecordingClip {
  ClipFileKey get fileKey => clipFileKey(path, size, modified);
}

class GameplayRecordingFolder {
  const GameplayRecordingFolder({
    required this.path,
    required this.kinds,
    required this.clips,
  });

  final String path;
  final List<GameplayRecordingSourceKind> kinds;

  /// Manually added folders remain visible even without a playable recording.
  final List<GameplayRecordingClip> clips;
}

class GameplayRecordingScan {
  const GameplayRecordingScan({
    required this.folders,
    required this.hasUnreadableFolders,
  });

  final List<GameplayRecordingFolder> folders;
  final bool hasUnreadableFolders;

  GameplayRecordingScan withoutFolder(String path) {
    if (!folders.any((folder) => folder.path == path)) return this;
    return GameplayRecordingScan(
      folders: List.unmodifiable(
        folders.where((folder) => folder.path != path),
      ),
      hasUnreadableFolders: hasUnreadableFolders,
    );
  }

  GameplayRecordingScan withoutClip(String path) {
    if (!folders.any(
      (folder) => folder.clips.any((clip) => clip.path == path),
    )) {
      return this;
    }
    final remaining = <GameplayRecordingFolder>[];
    for (final folder in folders) {
      final clips = folder.clips.where((clip) => clip.path != path).toList();
      if (clips.isEmpty &&
          !folder.kinds.contains(GameplayRecordingSourceKind.custom)) {
        continue;
      }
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

/// Identifies one successful removal so it can be undone once.
final class RecordingFolderRemoval {
  RecordingFolderRemoval._(this._key);

  final String _key;
}

/// Only [outside] folders can be suggested as additional recording sources.
enum RecordingFolderCoverage { included, excluded, outside }

/// Discovers and scans recording folders and stores additions and exclusions.
class RecordingLibrary {
  RecordingLibrary({
    String? initialFolder,
    Future<List<GameplayRecordingSource>> Function()? discoverSources,
    this._exportDirectory,
    AppSettings? settings,
    DateTime Function()? now,
  }) : _initialFolder = initialFolder,
       _settings = settings ?? AppSettings.inMemory(),
       _discoverSources =
           discoverSources ??
           (initialFolder == null
               ? discoverGameplayRecordingSources
               : _noSources),
       _now = now ?? DateTime.now;

  static const _recordingCooldown = Duration(seconds: 4);
  static const _emptyScan = GameplayRecordingScan(
    folders: [],
    hasUnreadableFolders: false,
  );
  static const _unreadableScan = GameplayRecordingScan(
    folders: [],
    hasUnreadableFolders: true,
  );

  final String? _initialFolder;
  final AppSettings _settings;
  final Future<List<GameplayRecordingSource>> Function() _discoverSources;
  final Directory? _exportDirectory;
  final DateTime Function() _now;
  final _removals = <String, RecordingFolderRemoval>{};

  Future<void> _pendingFolderChange = Future<void>.value();
  List<GameplayRecordingSource>? _sources;
  Future<void>? _discovery;
  bool _discoveryFailed = false;
  _RecordingIndex? _index;
  var _lastScan = _emptyScan;

  /// Existing roots include empty folders, which can receive new recordings.
  List<String> get watchRoots => _index?.watchRoots ?? const [];

  List<String> get _manualFolders {
    final folders = _settings.recordingFolders;
    final initialFolder = _initialFolder;
    return initialFolder == null || folders.contains(initialFolder)
        ? folders
        : [...folders, initialFolder];
  }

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
    if (!_settings.foldersReady) return _unreadableScan;
    await _ensureSources(discover: discover);
    if (isCancelled?.call() ?? false) return _emptyScan;

    final cutoff = _now().subtract(_recordingCooldown);
    final index = await _recordingRoots(isCancelled: isCancelled);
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
    if (isCancelled?.call() ?? false) return _lastScan;
    _index = index;
    return _snapshot(index);
  }

  Future<_RecordingIndex> _recordingRoots({bool Function()? isCancelled}) =>
      _indexRecordingRoots(
        [
          ..._sources!,
          for (final path in _manualFolders)
            GameplayRecordingSource(
              path: path,
              kind: GameplayRecordingSourceKind.custom,
            ),
        ],
        excludedDirectory: _exportDirectory,
        hiddenFolders: _settings.hiddenRecordingFolders,
        isCancelled: isCancelled,
      );

  /// Check the directory containing a match without rescanning its videos.
  Future<RecordingFolderCoverage> folderCoverage(String folderPath) async {
    await _pendingFolderChange;
    if (!_settings.foldersReady || folderPath.isEmpty) {
      return RecordingFolderCoverage.excluded;
    }
    final directory = Directory(folderPath).absolute;
    if (!await directory.exists()) return RecordingFolderCoverage.excluded;
    final key = await _canonicalDirectoryKey(directory);
    if (_index == null) await _ensureSources(discover: false);
    final index = _index ?? await _recordingRoots();

    // The closest root wins: a hidden subtree may itself contain an
    // independently configured recording source.
    String? closest;
    for (final root in index.skippedDirectories) {
      if ((closest == null || root.length > closest.length) &&
          _isWithinDirectory(key, root)) {
        closest = root;
      }
    }
    if (closest != null) {
      return index.folders.values.any((f) => f.root.canonicalKey == closest)
          ? RecordingFolderCoverage.included
          : RecordingFolderCoverage.excluded;
    }
    // Canonical keys omit trailing separators. Avoid suggesting a scan of
    // an entire drive or network share, even via an alias.
    final isRoot = Platform.isWindows
        ? key.endsWith(':') ||
              (key.startsWith(r'\\') && key.split(r'\').length == 4)
        : key.isEmpty;
    return isRoot
        ? RecordingFolderCoverage.excluded
        : RecordingFolderCoverage.outside;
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

  /// Adds and saves a manual folder, clearing any exclusion for the same path.
  Future<bool> addFolder(String path) => _changeFolders(() => _addFolder(path));

  /// Excludes a folder from the gallery by its canonical directory path.
  Future<RecordingFolderRemoval?> removeFolder(String path) =>
      _changeFolders(() => _removeFolder(path));

  /// Reverses a removal and preserves the folder's original sources.
  Future<bool> restoreFolder(RecordingFolderRemoval removal) =>
      _changeFolders(() async {
        final key = removal._key;
        if (!identical(_removals[key], removal)) return false;
        await _clearExclusion(key);
        return true;
      });

  /// A user-requested refresh can recover from a startup settings read failure.
  Future<void> retrySettings() async {
    if (!_settings.foldersReady) await _settings.retryLoad();
  }

  Future<T> _changeFolders<T>(Future<T> Function() change) {
    final pending = _pendingFolderChange.then((_) => change());
    _pendingFolderChange = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return pending;
  }

  Future<bool> _addFolder(String path) async {
    if (path.isEmpty) return false;
    final folders = _manualFolders;
    final key = await _canonicalDirectoryKey(Directory(path).absolute);
    final wasHidden = _settings.hiddenRecordingFolders.contains(key);
    var alreadyAdded = false;
    for (final folder in folders) {
      if (await _canonicalDirectoryKey(Directory(folder).absolute) == key) {
        alreadyAdded = true;
        break;
      }
    }
    if (alreadyAdded && !wasHidden) return false;
    if (!alreadyAdded) {
      await _settings.setRecordingFolders([...folders, path]);
      _index = null;
    }
    // Save the manual entry first so a failed restore still leaves it hidden.
    if (wasHidden) await _clearExclusion(key);
    return true;
  }

  Future<RecordingFolderRemoval?> _removeFolder(String path) async {
    if (path.isEmpty) return null;
    final hiddenFolders = _settings.hiddenRecordingFolders;
    final key =
        _index?.folders[path]?.root.canonicalKey ??
        await _canonicalDirectoryKey(Directory(path).absolute);
    if (hiddenFolders.contains(key)) return null;
    await _saveHiddenFolders({...hiddenFolders, key});
    return _removals[key] = RecordingFolderRemoval._(key);
  }

  Future<void> _clearExclusion(String key) async {
    final hidden = {..._settings.hiddenRecordingFolders}..remove(key);
    await _saveHiddenFolders(hidden);
    _removals.remove(key);
  }

  Future<void> _saveHiddenFolders(Set<String> folders) async {
    await _settings.setHiddenRecordingFolders(folders);
    _index = null;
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
  _RecordingIndex(
    this.folders,
    String? excludedKey,
    Set<String> hiddenFolders,
    this.hasUnreadableRoots,
  ) : skippedDirectories = {
        for (final folder in folders.values) folder.root.canonicalKey,
        ...hiddenFolders,
        ?excludedKey,
      };

  final Map<String, _IndexedRecordingFolder> folders;
  final bool hasUnreadableRoots;
  final Set<String> skippedDirectories;
  late final watchRoots = List<String>.unmodifiable(folders.keys);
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
    if (_ready.isEmpty &&
        (!root.kinds.contains(GameplayRecordingSourceKind.custom) ||
            !directories.contains(root.canonicalKey))) {
      return null;
    }
    return _snapshot ??= GameplayRecordingFolder(
      path: root.directory.path,
      kinds: List.unmodifiable(
        GameplayRecordingSourceKind.values.where(root.kinds.contains),
      ),
      clips: List.unmodifiable(
        _ready.values.toList()..sort(compareRecordingsNewestFirst),
      ),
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

Future<_RecordingIndex> _indexRecordingRoots(
  List<GameplayRecordingSource> sources, {
  required Set<String> hiddenFolders,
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
      if (hiddenFolders.contains(canonicalKey)) continue;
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

  return _RecordingIndex(
    {
      for (final root in roots.values)
        root.directory.path: _IndexedRecordingFolder(root),
    },
    excludedKey,
    hiddenFolders,
    hasUnreadableFolders,
  );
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
            ? await readGameplayRecordingClip(
                entry,
                game: _gameName(folder, entry.parent),
              )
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
          final clip = await readGameplayRecordingClip(entry, game: game);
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

Future<GameplayRecordingClip?> readGameplayRecordingClip(
  File file, {
  String game = '',
}) async {
  final stat = await file.stat();
  if (stat.type != FileSystemEntityType.file || stat.size == 0) return null;
  final path = Platform.isWindows ? file.path.replaceAll('/', r'\') : file.path;
  return (
    path: path,
    name: _fileName(path),
    game: game,
    created: stat.changed,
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

int compareRecordingsNewestFirst(
  GameplayRecordingClip a,
  GameplayRecordingClip b,
) {
  final timeOrder = b.modified.compareTo(a.modified);
  return timeOrder == 0 ? a.path.compareTo(b.path) : timeOrder;
}

int _compareFolders(GameplayRecordingFolder a, GameplayRecordingFolder b) {
  if (a.clips.isEmpty != b.clips.isEmpty) return a.clips.isEmpty ? 1 : -1;
  if (a.clips.isNotEmpty) {
    final order = b.clips.first.modified.compareTo(a.clips.first.modified);
    if (order != 0) return order;
  }
  return _directoryKey(a.path).compareTo(_directoryKey(b.path));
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
