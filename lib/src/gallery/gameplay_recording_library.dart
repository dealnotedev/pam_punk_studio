import 'dart:io';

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

    final discoveryFailed = _discoveryFailed;
    final scan = await _scanRecordingFolders(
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
    return discoveryFailed && !scan.hasUnreadableFolders
        ? GameplayRecordingScan(
            folders: scan.folders,
            hasUnreadableFolders: true,
          )
        : scan;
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

Future<GameplayRecordingScan> _scanRecordingFolders(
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

  final skippedDirectories = {...roots.keys, ?excludedKey};
  final results = await Future.wait(
    roots.values.map(
      (root) => _scanFolder(root, skippedDirectories, cutoff, isCancelled),
    ),
  );
  final folders = [
    for (final result in results)
      if (result.folder.clips.isNotEmpty) result.folder,
  ]..sort(_compareFolders);
  return GameplayRecordingScan(
    folders: List.unmodifiable(folders),
    hasUnreadableFolders:
        hasUnreadableFolders || results.any((result) => result.hasUnreadable),
  );
}

Future<({GameplayRecordingFolder folder, bool hasUnreadable})> _scanFolder(
  _RecordingRoot root,
  Set<String> skippedDirectories,
  DateTime cutoff,
  bool Function()? isCancelled,
) async {
  final clips = <GameplayRecordingClip>[];
  // Preserve the configured path in clip IDs and open actions. Track the
  // canonical key separately so aliases still share one directory listing.
  final pending = [(root.directory, root.canonicalKey)];
  final separator = Platform.pathSeparator;
  var hasUnreadable = false;
  while (pending.isNotEmpty && !(isCancelled?.call() ?? false)) {
    final (directory, canonicalKey) = pending.removeLast();
    final game = directory == root.directory ? '' : _fileName(directory.path);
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
          final stat = await entry.stat();
          if (stat.type == FileSystemEntityType.file &&
              stat.size > 0 &&
              !stat.modified.isAfter(cutoff)) {
            clips.add((
              path: entry.path,
              name: _fileName(entry.path),
              game: game,
              modified: stat.modified,
              size: stat.size,
            ));
          }
        } on FileSystemException {
          hasUnreadable = true;
        }
      }
    } on FileSystemException {
      hasUnreadable = true;
    }
  }
  clips.sort((a, b) {
    final timeOrder = b.modified.compareTo(a.modified);
    return timeOrder == 0 ? a.path.compareTo(b.path) : timeOrder;
  });
  return (
    folder: GameplayRecordingFolder(
      path: root.directory.path,
      kinds: List.unmodifiable(
        GameplayRecordingSourceKind.values.where(root.kinds.contains),
      ),
      clips: List.unmodifiable(clips),
    ),
    hasUnreadable: hasUnreadable,
  );
}

int _compareFolders(GameplayRecordingFolder a, GameplayRecordingFolder b) {
  final timeOrder = b.clips.first.modified.compareTo(a.clips.first.modified);
  return timeOrder == 0
      ? _directoryKey(a.path).compareTo(_directoryKey(b.path))
      : timeOrder;
}

String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;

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
