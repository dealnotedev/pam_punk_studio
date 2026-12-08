import 'dart:convert';
import 'dart:io';

import 'gameplay_recording_sources.dart';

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
}

typedef _RecordingRoot = ({
  Directory directory,
  String canonicalKey,
  Set<GameplayRecordingSourceKind> kinds,
});

Future<GameplayRecordingScan> scanGameplayRecordingFolders(
  List<GameplayRecordingSource> sources, {
  DateTime? cutoff,
  Directory? excludedDirectory,
  bool Function()? isCancelled,
}) async {
  final latestAllowed = cutoff ?? DateTime.now();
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
      (root) =>
          _scanFolder(root, skippedDirectories, latestAllowed, isCancelled),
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

File? _savedFoldersFile() {
  final environment = Platform.environment;
  final base = environment['LOCALAPPDATA'] ?? environment['APPDATA'];
  if (base == null || base.isEmpty) return null;
  return File.fromUri(
    Directory(base).uri.resolve('Pam Punk Studio/recording-folders.json'),
  );
}

Future<List<String>> loadGameplayRecordingFolders() async {
  final file = _savedFoldersFile();
  if (file == null) return const [];
  try {
    final value = jsonDecode(await file.readAsString());
    if (value is List) {
      return value
          .whereType<String>()
          .where((path) => path.isNotEmpty)
          .toList();
    }
  } on FileSystemException {
    // A first launch has no saved folders yet.
  } on FormatException {
    // Discovery still works if the saved settings are unreadable.
  }
  return const [];
}

Future<void> saveGameplayRecordingFolders(List<String> paths) async {
  final file = _savedFoldersFile();
  if (file == null) {
    throw const FileSystemException('Application data folder unavailable');
  }
  final parent = await file.parent.create(recursive: true);
  // Keep the replacement on the same volume as the destination.
  final temporary = await parent.createTemp('.recording-folders-');
  final pending = File.fromUri(temporary.uri.resolve('folders.json'));
  try {
    await pending.writeAsString(jsonEncode(paths), flush: true);
    await pending.rename(file.path);
  } finally {
    try {
      if (await pending.exists()) await pending.delete();
      await temporary.delete();
    } on FileSystemException {
      // A leftover temporary file does not affect the saved settings.
    }
  }
}
