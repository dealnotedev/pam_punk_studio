import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

enum GameplayRecordingSourceKind {
  nvidiaHighlights,
  nvidiaGallery,
  obs,
  xboxGameBar,
  amdReLive,
  outplayed,
  medal,
  geforceNow,
  custom,
}

class GameplayRecordingSource {
  const GameplayRecordingSource({required this.path, required this.kind});

  final String path;
  final GameplayRecordingSourceKind kind;
}

/// Returns configured and standard roots, including ones not yet created.
Future<List<GameplayRecordingSource>> discoverGameplayRecordingSources() async {
  if (!Platform.isWindows) return const [];

  final environment = Platform.environment;
  final profile = environment['USERPROFILE'];
  final localAppData =
      _knownFolder(FOLDERID_LocalAppData) ?? environment['LOCALAPPDATA'];
  final roamingAppData =
      _knownFolder(FOLDERID_RoamingAppData) ?? environment['APPDATA'];
  final videos = _knownFolder(FOLDERID_Videos) ?? _join(profile, 'Videos');
  final captures =
      _knownFolder(FOLDERID_AppCaptures) ?? _join(videos, 'Captures');

  final ((nvidiaGallery, nvidiaTemp), obsPaths) = await (
    _nvidiaSettings(localAppData),
    _obsRecordingPaths(roamingAppData, videos),
  ).wait;

  const shadowPlay = r'Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS';
  final legacyGallery = _registryPath(shadowPlay, 'DefaultPathW');
  final legacyTemp = _registryPath(shadowPlay, 'TempFilePath');

  final sources = <GameplayRecordingSource>[];
  final seen = <(GameplayRecordingSourceKind, String)>{};
  void add(GameplayRecordingSourceKind kind, String? candidate) {
    final path = _absolutePath(candidate);
    if (path != null && seen.add((kind, path.toLowerCase()))) {
      sources.add(GameplayRecordingSource(path: path, kind: kind));
    }
  }

  for (final temp in [
    nvidiaTemp,
    legacyTemp,
    _join(localAppData, 'Temp'),
    environment['TEMP'],
  ]) {
    add(
      GameplayRecordingSourceKind.nvidiaHighlights,
      _join(temp, 'Highlights'),
    );
  }
  for (final path in [nvidiaGallery, legacyGallery, _join(videos, 'NVIDIA')]) {
    add(GameplayRecordingSourceKind.nvidiaGallery, path);
  }
  for (final path in obsPaths) {
    add(GameplayRecordingSourceKind.obs, path);
  }
  add(GameplayRecordingSourceKind.xboxGameBar, captures);
  add(GameplayRecordingSourceKind.amdReLive, _join(videos, 'Radeon ReLive'));
  add(
    GameplayRecordingSourceKind.outplayed,
    _join(videos, r'Overwolf\Outplayed'),
  );
  add(
    GameplayRecordingSourceKind.medal,
    _join(environment['SystemDrive'], r'Medal\Clips'),
  );
  add(
    GameplayRecordingSourceKind.geforceNow,
    _join(videos, r'NVIDIA\GeForce NOW'),
  );
  return sources;
}

String? _knownFolder(GUID id) {
  try {
    return using((arena) {
      final path = SHGetKnownFolderPath(
        id.toNative(allocator: arena),
        // Recording programs use the user's folders outside our app package.
        KF_FLAG_DONT_VERIFY | KF_FLAG_NO_PACKAGE_REDIRECTION,
        null,
      );
      try {
        return path.toDartString();
      } finally {
        CoTaskMemFree(path);
      }
    });
  } on WindowsException {
    return null;
  }
}

String? _registryPath(String subkey, String name) => using((arena) {
  final key = arena.pcwstr(subkey);
  final value = arena.pcwstr(name);
  final size = arena<Uint32>();
  final flags = RRF_RT_REG_BINARY | RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ;
  final measured = RegGetValue(
    HKEY_CURRENT_USER,
    key,
    value,
    flags,
    null,
    null,
    size,
  );
  final byteCount = size.value;
  if (measured != ERROR_SUCCESS ||
      byteCount == 0 ||
      byteCount.isOdd ||
      byteCount > 32768 * sizeOf<Uint16>()) {
    return null;
  }

  final data = arena<Uint16>(byteCount ~/ 2);
  final read = RegGetValue(
    HKEY_CURRENT_USER,
    key,
    value,
    flags,
    null,
    data,
    size,
  );
  if (read != ERROR_SUCCESS || size.value.isOdd || size.value > byteCount) {
    return null;
  }
  final units = data.asTypedList(size.value ~/ 2);
  return String.fromCharCodes(units.takeWhile((unit) => unit != 0));
});

Future<(String?, String?)> _nvidiaSettings(String? localAppData) async {
  final contents = await _readText(
    _join(
      localAppData,
      r'NVIDIA Corporation\NVIDIA Overlay\GallerySettings.json',
    ),
  );
  if (contents == null) return (null, null);

  try {
    final decoded = jsonDecode(contents);
    if (decoded case {'settings': Map<Object?, Object?> settings}) {
      final gallery = settings['currentDirectoryV2'];
      final temp = settings['tempDirectory'];
      return (gallery is String ? gallery : null, temp is String ? temp : null);
    }
  } on FormatException {
    // Other NVIDIA candidates still work if the overlay is rewriting its JSON.
  }
  return (null, null);
}

Future<List<String>> _obsRecordingPaths(String? roaming, String? videos) async {
  final appConfigRoot = _join(roaming, 'obs-studio');
  final global = await _readObsIni(_join(appConfigRoot, 'global.ini'));
  final configuredProfiles = _absolutePath(global?[('Locations', 'Profiles')]);
  const profileDirectory = r'obs-studio\basic\profiles';
  final profilePaths = {
    _join(roaming, profileDirectory),
    _join(configuredProfiles, profileDirectory),
    for (final root in [
      Platform.environment['ProgramFiles'],
      Platform.environment['ProgramFiles(x86)'],
    ])
      _join(root, 'obs-studio\\config\\$profileDirectory'),
  }.nonNulls;

  final profiles = await Future.wait(profilePaths.map(_readObsProfiles));
  return [
    for (final config in profiles.expand((group) => group))
      if (_obsRecordingPath(config, videos) case final String path) path,
  ];
}

Future<List<Map<(String, String), String>>> _readObsProfiles(
  String root,
) async {
  final reads = <Future<Map<(String, String), String>?>>[];
  try {
    final directory = Directory(root);
    if (!await directory.exists()) return const [];
    await for (final profile in directory.list()) {
      if (profile is Directory) {
        reads.add(_readObsIni(_join(profile.path, 'basic.ini')));
      }
    }
  } on FileSystemException {
    // Keep profiles already found when another one becomes unavailable.
  }
  return (await Future.wait(reads)).nonNulls.toList();
}

String? _obsRecordingPath(
  Map<(String, String), String> config,
  String? videos,
) {
  if (config[('Output', 'Mode')] != 'Advanced') {
    return config[('SimpleOutput', 'FilePath')] ?? videos;
  }
  if (config[('AdvOut', 'RecType')] != 'FFmpeg') {
    return config[('AdvOut', 'RecFilePath')] ?? videos;
  }

  final outputToFile = config[('AdvOut', 'FFOutputToFile')]?.toLowerCase();
  if (outputToFile != null &&
      outputToFile != 'true' &&
      (int.tryParse(outputToFile) ?? 0) == 0) {
    return null;
  }
  return config[('AdvOut', 'FFFilePath')] ?? videos;
}

final _obsEscape = RegExp(r'\\([\\rn])');

Future<Map<(String, String), String>?> _readObsIni(String? path) async {
  final contents = await _readText(path);
  if (contents == null) return null;

  final entries = <(String, String), String>{};
  String? section;
  for (final line in const LineSplitter().convert(contents)) {
    final trimmed = line.trim();
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      section = trimmed.substring(1, trimmed.length - 1);
      continue;
    }
    if (section == null || trimmed.startsWith('#') || trimmed.startsWith(';')) {
      continue;
    }
    final equals = trimmed.indexOf('=');
    if (equals <= 0) continue;
    final key = trimmed.substring(0, equals).trimRight();
    entries[(section, key)] = trimmed
        .substring(equals + 1)
        .replaceAllMapped(
          _obsEscape,
          (match) => switch (match[1]) {
            'r' => '\r',
            'n' => '\n',
            _ => r'\',
          },
        );
  }
  return entries;
}

Future<String?> _readText(String? path) async {
  if (path == null) return null;
  try {
    return await File(path).readAsString();
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

String? _join(String? root, String suffix) {
  if (root == null || root.isEmpty) return null;
  return root.endsWith(r'\') || root.endsWith('/')
      ? '$root$suffix'
      : '$root\\$suffix';
}

final _environmentVariable = RegExp(r'%([^%]+)%');
final _absoluteWindowsPath = RegExp(
  r'^(?:[a-z]:\\|\\\\[^\\]+\\[^\\]+)',
  caseSensitive: false,
);

String? _absolutePath(String? candidate) {
  if (candidate == null) return null;
  final path = candidate
      .trim()
      .replaceAllMapped(_environmentVariable, (match) {
        final name = match[1]!;
        return Platform.environment[name] ??
            Platform.environment[name.toUpperCase()] ??
            match[0]!;
      })
      .replaceAll('/', r'\');
  return _absoluteWindowsPath.hasMatch(path) &&
          !path.contains(RegExp(r'[\x00-\x1f]'))
      ? path
      : null;
}
