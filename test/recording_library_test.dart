import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _recordingFoldersKey = 'recording_folders';

void main() {
  final now = DateTime.utc(2026, 1, 15, 12);
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('recording-library-test-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'merges recording sources and excludes active clips and exports',
    () async {
      final recordings = _directory(root, 'Recordings');
      final exports = _directory(recordings, 'Exports');
      final review = _directory(exports, 'Review');
      final otherRecordings = _directory(recordings, 'Exports old');
      final emptyFolder = _directory(root, 'Empty');
      _clip(recordings, 'old.mp4', now.subtract(const Duration(seconds: 20)));
      _clip(
        otherRecordings,
        'new.MKV',
        now.subtract(const Duration(seconds: 4)),
      );
      _clip(recordings, 'active.mp4', now.subtract(const Duration(seconds: 2)));
      _clip(recordings, 'notes.txt', now.subtract(const Duration(seconds: 20)));
      _file(recordings, 'empty.mp4')
        ..createSync()
        ..setLastModifiedSync(now.subtract(const Duration(seconds: 20)));
      _clip(exports, 'output.mp4', now.subtract(const Duration(seconds: 10)));
      _clip(review, 'nested.mp4', now.subtract(const Duration(seconds: 10)));

      final library = RecordingLibrary(
        exportDirectory: exports,
        now: () => now,
        discoverSources: () async => [
          _source(recordings, GameplayRecordingSourceKind.obs),
          _source(recordings, GameplayRecordingSourceKind.nvidiaGallery),
          _source(exports, GameplayRecordingSourceKind.outplayed),
          _source(review, GameplayRecordingSourceKind.medal),
          _source(emptyFolder, GameplayRecordingSourceKind.amdReLive),
        ],
      );

      final scan = await library.scan();
      expect(scan.hasUnreadableFolders, isFalse);
      final folder = scan.folders.single;
      expect(folder.path, recordings.path);
      expect(folder.kinds, [
        GameplayRecordingSourceKind.nvidiaGallery,
        GameplayRecordingSourceKind.obs,
      ]);
      expect(folder.clips.map((clip) => clip.name), ['new.MKV', 'old.mp4']);
      expect(folder.clips.first.game, 'Exports old');
    },
  );

  test(
    'keeps the last discovered roots after a failure and can recover',
    () async {
      final first = _directory(root, 'First');
      final second = _directory(root, 'Second');
      _clip(first, 'first.mp4', now.subtract(const Duration(seconds: 10)));
      _clip(second, 'second.mp4', now.subtract(const Duration(seconds: 10)));
      var discoveryCount = 0;
      final library = RecordingLibrary(
        now: () => now,
        discoverSources: () async => switch (++discoveryCount) {
          1 => [_source(first, GameplayRecordingSourceKind.obs)],
          2 => throw StateError('Discovery failed'),
          _ => [_source(second, GameplayRecordingSourceKind.obs)],
        },
      );

      final initialScan = await library.scan();
      expect(initialScan.folders.single.path, first.path);
      expect(initialScan.hasUnreadableFolders, isFalse);
      await library.scan();
      expect(discoveryCount, 1);

      final failedScan = await library.scan(discover: true);
      expect(failedScan.folders.single.path, first.path);
      expect(failedScan.hasUnreadableFolders, isTrue);

      final recoveredScan = await library.scan(discover: true);
      expect(recoveredScan.folders.single.path, second.path);
      expect(recoveredScan.hasUnreadableFolders, isFalse);
    },
  );

  test(
    'persists concurrent additions once and reads them on restart',
    () async {
      final saved = _directory(root, 'Saved');
      final first = _directory(root, 'First');
      final second = _directory(root, 'Second');
      for (final folder in [saved, first, second]) {
        _clip(folder, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
      }
      _usePreferences(InMemorySharedPreferencesAsync.empty());
      final preferences = SharedPreferencesAsync();
      await preferences.setStringList(_recordingFoldersKey, [saved.path]);
      RecordingLibrary openLibrary() => RecordingLibrary(
        persistFolders: true,
        discoverSources: () async => [],
        now: () => now,
      );

      final library = openLibrary();
      expect(
        await Future.wait([
          library.addFolder(first.path),
          library.addFolder(second.path),
          library.addFolder(first.path),
        ]),
        [true, true, false],
      );
      if (Platform.isWindows) {
        expect(
          await library.addFolder(
            first.path.toUpperCase().replaceAll(r'\', '/'),
          ),
          isFalse,
        );
      }
      expect(await preferences.getStringList(_recordingFoldersKey), [
        saved.path,
        first.path,
        second.path,
      ]);

      final restarted = await openLibrary().scan();
      expect(
        restarted.folders.map((folder) => folder.path),
        unorderedEquals([saved.path, first.path, second.path]),
      );
      expect(
        restarted.folders.every(
          (folder) => folder.kinds.single == GameplayRecordingSourceKind.custom,
        ),
        isTrue,
      );
    },
  );

  test(
    'keeps a configured folder when the saved preference has the wrong type',
    () async {
      final configured = _directory(root, 'Configured');
      final added = _directory(root, 'Added');
      _usePreferences(InMemorySharedPreferencesAsync.empty());
      final preferences = SharedPreferencesAsync();
      await preferences.setString(_recordingFoldersKey, 'unexpected value');
      _clip(configured, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
      final library = RecordingLibrary(
        initialFolder: configured.path,
        persistFolders: true,
        now: () => now,
      );

      final scan = await library.scan();
      expect(scan.folders.single.path, configured.path);
      expect(scan.hasUnreadableFolders, isFalse);
      expect(await library.addFolder(added.path), isTrue);
      expect(await preferences.getStringList(_recordingFoldersKey), [
        configured.path,
        added.path,
      ]);
    },
  );

  test('a failed save leaves the folder absent and permits a retry', () async {
    final recordings = _directory(root, 'Recordings');
    _clip(recordings, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
    final preferences = _FailingPreferences();
    _usePreferences(preferences);
    final library = RecordingLibrary(
      persistFolders: true,
      discoverSources: () async => [],
      now: () => now,
    );

    await expectLater(library.addFolder(recordings.path), throwsStateError);
    expect((await library.scan()).folders, isEmpty);
    expect(
      await SharedPreferencesAsync().getStringList(_recordingFoldersKey),
      isNull,
    );

    preferences.failSaves = false;
    expect(await library.addFolder(recordings.path), isTrue);
    expect((await library.scan()).folders.single.path, recordings.path);
    expect(await SharedPreferencesAsync().getStringList(_recordingFoldersKey), [
      recordings.path,
    ]);
  });
}

void _usePreferences(SharedPreferencesAsyncPlatform preferences) {
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance = preferences;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
}

final class _FailingPreferences extends InMemorySharedPreferencesAsync {
  _FailingPreferences() : super.empty();

  bool failSaves = true;

  @override
  Future<bool> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) async {
    if (failSaves) throw StateError('Could not save preferences');
    return super.setStringList(key, value, options);
  }
}

Directory _directory(Directory parent, String name) =>
    Directory.fromUri(parent.uri.resolve('$name/'))..createSync();

File _file(Directory parent, String name) =>
    File.fromUri(parent.uri.resolve(name));

void _clip(Directory parent, String name, DateTime modified) {
  _file(parent, name)
    ..writeAsBytesSync([1])
    ..setLastModifiedSync(modified);
}

GameplayRecordingSource _source(
  Directory path,
  GameplayRecordingSourceKind kind,
) => GameplayRecordingSource(path: path.path, kind: kind);
