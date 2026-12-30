import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart'
    show GetPreferencesParameters;

const _recordingFoldersKey = 'recording_folders';
const _hiddenFoldersKey = 'hidden_recording_folders';

void main() {
  final now = DateTime.utc(2026, 1, 15, 12);
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('recording-library-test-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('only new recording folders are suggested after relinking', () async {
    final source = _directory(root, 'Clips');
    final sibling = _directory(root, 'Clips old');
    final exports = _directory(source, 'Exports');
    final nested = _directory(exports, 'Game');
    final library = RecordingLibrary(
      exportDirectory: exports,
      discoverSources: () async => [
        _source(source, GameplayRecordingSourceKind.obs),
        _source(nested, GameplayRecordingSourceKind.medal),
      ],
    );
    expect((await library.scan()).folders, isEmpty);
    final game = _directory(source, 'Game');
    final alias = Platform.isWindows
        ? game.path.toUpperCase().replaceAll(r'\', '/')
        : '${game.path}/';
    const included = RecordingFolderCoverage.included;
    const excluded = RecordingFolderCoverage.excluded;
    expect(await library.folderCoverage(source.path), included);
    expect(await library.folderCoverage(alias), included);
    expect(await library.folderCoverage(exports.path), excluded);
    expect(await library.folderCoverage(nested.path), excluded);
    expect(
      await library.folderCoverage(sibling.path),
      RecordingFolderCoverage.outside,
    );
    expect(await library.folderCoverage(_file(root, 'gone').path), excluded);
    expect(await library.folderCoverage(''), excluded);
    var drive = root.absolute;
    while (drive.path != drive.parent.path) {
      drive = drive.parent;
    }
    expect(await library.folderCoverage(drive.path), excluded);
  });

  test('a nested source takes priority over a hidden parent', () async {
    final hidden = _directory(root, 'Hidden');
    final child = _directory(hidden, 'Game');
    final other = _directory(hidden, 'Other');
    final library = RecordingLibrary(initialFolder: root.path);
    await library.removeFolder(hidden.path);
    await library.addFolder(child.path);

    Future<void> checkCoverage() async {
      const excluded = RecordingFolderCoverage.excluded;
      expect(await library.folderCoverage(hidden.path), excluded);
      expect(await library.folderCoverage(other.path), excluded);
      expect(
        await library.folderCoverage(child.path),
        RecordingFolderCoverage.included,
      );
    }

    await checkCoverage();
    await library.scan();
    await checkCoverage();
  });

  test('scans creation time separately from last modification', () async {
    _clip(root, 'clip.mp4', DateTime.utc(2001));
    final stat = await _file(root, 'clip.mp4').stat();
    final library = RecordingLibrary(initialFolder: root.path, now: () => now);

    final clip = (await library.scan()).folders.single.clips.single;
    expect(clip.created, stat.changed);
    expect(clip.modified, stat.modified);
    expect(clip.created, isNot(clip.modified));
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
      expect(
        library.watchRoots,
        unorderedEquals([recordings.path, emptyFolder.path]),
      );
    },
  );

  test('a path delta only updates the reported recordings', () async {
    final first = _directory(root, 'First');
    final second = _directory(root, 'Second');
    final old = now.subtract(const Duration(seconds: 20));
    _clip(first, 'updated.mp4', old);
    _clip(second, 'unchanged.mp4', old);
    final library = RecordingLibrary(
      now: () => now,
      discoverSources: () async => [
        _source(first, GameplayRecordingSourceKind.obs),
        _source(second, GameplayRecordingSourceKind.nvidiaGallery),
      ],
    );

    final initial = await library.scan();
    final unchanged = initial.folders.singleWhere(
      (folder) => folder.path == second.path,
    );
    final updated = _file(first, 'updated.mp4')
      ..writeAsBytesSync([1, 2])
      ..setLastModifiedSync(old.add(const Duration(seconds: 1)));
    _clip(first, 'unreported.mp4', old);

    final delta = await library.scanChanges({
      first.path: {updated.path},
    });

    expect(delta.folders, hasLength(2));
    expect(delta.folders.first.path, first.path);
    expect(delta.folders.first.clips.single.name, 'updated.mp4');
    expect(delta.folders.first.clips.single.size, 2);
    expect(delta.folders.last, same(unchanged));
    expect(await library.scanChanges({}), same(delta));

    final reconciled = await library.scan();
    expect(reconciled.folders.first.clips.map((clip) => clip.name), [
      'updated.mp4',
      'unreported.mp4',
    ]);
  });

  test(
    'an active recording is rechecked without another watch event',
    () async {
      final recordings = _directory(root, 'Recordings');
      var clock = now;
      final library = RecordingLibrary(
        initialFolder: recordings.path,
        now: () => clock,
      );
      final initial = await library.scan();
      expect(initial.folders.single.clips, isEmpty);

      _clip(recordings, 'active.mp4', now);
      final active = _file(recordings, 'active.mp4');
      final pending = await library.scanChanges({
        recordings.path: {active.path},
      });
      expect(pending, same(initial));
      expect(
        library.nextRecordingCheck?.toUtc(),
        now.add(const Duration(seconds: 4)),
      );

      active.setLastModifiedSync(now.add(const Duration(seconds: 2)));
      clock = now.add(const Duration(seconds: 4));
      final rechecked = await library.scanChanges({});
      expect(rechecked, same(initial));
      expect(
        library.nextRecordingCheck?.toUtc(),
        now.add(const Duration(seconds: 6)),
      );

      clock = now.add(const Duration(seconds: 6));
      final finished = await library.scanChanges({});
      expect(finished.folders.single.clips.single.path, active.path);
      expect(library.nextRecordingCheck, isNull);
    },
  );

  test('empty manual sources persist behind populated folders', () async {
    final first = _directory(root, 'First');
    final second = _directory(root, 'Second');
    final recordings = _directory(root, 'Recordings');
    final auto = _directory(root, 'Auto');
    _clip(recordings, 'clip.mp4', now.subtract(const Duration(minutes: 1)));
    _usePreferences(InMemorySharedPreferencesAsync.empty());
    Future<RecordingLibrary> openLibrary() async => RecordingLibrary(
      settings: await AppSettings.load(),
      discoverSources: () async => [
        _source(first, GameplayRecordingSourceKind.obs),
        _source(auto, GameplayRecordingSourceKind.nvidiaGallery),
        _source(recordings, GameplayRecordingSourceKind.medal),
      ],
      now: () => now,
    );

    final library = await openLibrary();
    await library.addFolder(second.path);
    await library.addFolder(first.path);
    final restarted = await openLibrary();
    final scan = await restarted.scan();
    expect(scan.hasUnreadableFolders, isFalse);
    expect(scan.folders.map((folder) => folder.path), [
      recordings.path,
      first.path,
      second.path,
    ]);
    expect(scan.folders[1].kinds, [
      GameplayRecordingSourceKind.obs,
      GameplayRecordingSourceKind.custom,
    ]);
    expect(scan.folders[1].clips, isEmpty);
    expect(scan.folders[2].clips, isEmpty);
    expect(restarted.watchRoots, contains(auto.path));

    await first.delete();
    final delta = await restarted.scanChanges({
      first.path: {first.path},
    });
    expect(delta.folders.map((folder) => folder.path), [
      recordings.path,
      second.path,
    ]);
  });

  test('directory deltas keep clips in their owning recording root', () async {
    final recordings = _directory(root, 'Recordings');
    final nestedSource = _directory(recordings, 'Nested source');
    final exports = _directory(recordings, 'Exports');
    final original = _directory(recordings, 'Game.mp4');
    final old = now.subtract(const Duration(seconds: 20));
    _clip(original, 'play.mp4', old);
    _clip(nestedSource, 'existing.mp4', old);
    final library = RecordingLibrary(
      exportDirectory: exports,
      now: () => now,
      discoverSources: () async => [
        _source(recordings, GameplayRecordingSourceKind.obs),
        _source(nestedSource, GameplayRecordingSourceKind.nvidiaGallery),
      ],
    );
    await library.scan();

    final renamed = await original.rename(_file(recordings, 'Renamed').path);
    _clip(exports, 'exported.mp4', old);
    _clip(nestedSource, 'added.mp4', old);
    final added = _file(nestedSource, 'added.mp4');
    final moved = await library.scanChanges({
      recordings.path: {
        original.path,
        renamed.path,
        exports.path,
        _file(exports, 'exported.mp4').path,
        added.path,
      },
      nestedSource.path: {added.path},
    });

    expect(moved.folders, hasLength(2));
    final outer = moved.folders.singleWhere(
      (folder) => folder.path == recordings.path,
    );
    expect(outer.clips.single.path, _file(renamed, 'play.mp4').path);
    expect(outer.clips.single.game, 'Renamed');
    final nested = moved.folders.singleWhere(
      (folder) => folder.path == nestedSource.path,
    );
    expect(nested.clips.map((clip) => clip.name), [
      'added.mp4',
      'existing.mp4',
    ]);

    await _file(renamed, 'play.mp4').delete();
    await renamed.delete();
    final removed = await library.scanChanges({
      recordings.path: {renamed.path},
    });
    expect(removed.folders.single, same(nested));
  });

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
      Future<RecordingLibrary> openLibrary() async => RecordingLibrary(
        settings: await AppSettings.load(),
        discoverSources: () async => [],
        now: () => now,
      );

      final library = await openLibrary();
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

      final restarted = await openLibrary();
      final restartedScan = await restarted.scan();
      expect(
        restartedScan.folders.map((folder) => folder.path),
        unorderedEquals([saved.path, first.path, second.path]),
      );
      expect(
        restartedScan.folders.every(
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
        settings: await AppSettings.load(),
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

  test(
    'keeps a shared recording path hidden until it is added again',
    () async {
      final previous = _directory(root, 'Old recordings');
      final current = _directory(root, 'New recordings');
      final old = now.subtract(const Duration(seconds: 10));
      _clip(previous, 'original.mp4', old);
      _clip(current, 'recent.mp4', old);
      _usePreferences(InMemorySharedPreferencesAsync.empty());
      var obsFolder = previous;
      Future<RecordingLibrary> openLibrary() async => RecordingLibrary(
        settings: await AppSettings.load(),
        now: () => now,
        discoverSources: () async => [
          _source(previous, GameplayRecordingSourceKind.nvidiaGallery),
          _source(obsFolder, GameplayRecordingSourceKind.obs),
        ],
      );

      final library = await openLibrary();
      expect(await library.addFolder(previous.path), isTrue);
      final initial = await library.scan();
      expect(initial.folders.single.kinds, [
        GameplayRecordingSourceKind.nvidiaGallery,
        GameplayRecordingSourceKind.obs,
        GameplayRecordingSourceKind.custom,
      ]);

      final alternatePath = Platform.isWindows
          ? previous.path.toUpperCase().replaceAll(r'\', '/')
          : '${previous.path}/';
      expect(
        await Future.wait([
          library.removeFolder(previous.path),
          library.removeFolder(alternatePath),
        ]),
        [isA<RecordingFolderRemoval>(), isNull],
      );
      expect((await library.scan(discover: true)).folders, isEmpty);
      expect(library.watchRoots, isEmpty);

      obsFolder = current;
      final restarted = await openLibrary();
      expect((await restarted.scan()).folders.single.path, current.path);
      expect(await restarted.addFolder(alternatePath), isTrue);
      final restored = await openLibrary();
      expect(
        (await restored.scan()).folders.map((folder) => folder.path),
        unorderedEquals([previous.path, current.path]),
      );
      expect(
        await SharedPreferencesAsync().getStringList(_recordingFoldersKey),
        [previous.path],
      );
    },
  );

  test('undo restores the original automatic source across restarts', () async {
    final recordings = _directory(root, 'Recordings');
    _clip(recordings, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
    _usePreferences(InMemorySharedPreferencesAsync.empty());
    Future<RecordingLibrary> openLibrary() async => RecordingLibrary(
      settings: await AppSettings.load(),
      now: () => now,
      discoverSources: () async => [
        _source(recordings, GameplayRecordingSourceKind.obs),
      ],
    );

    final library = await openLibrary();
    await library.scan();
    final removal = (await library.removeFolder(recordings.path))!;
    final hidden = await openLibrary();
    expect((await hidden.scan()).folders, isEmpty);

    expect(await library.restoreFolder(removal), isTrue);
    final restored = await openLibrary();
    expect((await restored.scan()).folders.single.kinds, [
      GameplayRecordingSourceKind.obs,
    ]);
    expect(await library.restoreFolder(removal), isFalse);
  });

  test('undo applies only to the current removal of a folder', () async {
    final recordings = _directory(root, 'Recordings');
    _clip(recordings, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
    final library = RecordingLibrary(
      discoverSources: () async => [],
      now: () => now,
    );
    await library.addFolder(recordings.path);
    final first = (await library.removeFolder(recordings.path))!;
    await library.addFolder(recordings.path);
    final second = (await library.removeFolder(recordings.path))!;

    expect(await library.restoreFolder(first), isFalse);
    expect((await library.scan()).folders, isEmpty);
    expect(await library.restoreFolder(second), isTrue);
    expect((await library.scan()).folders.single.kinds, [
      GameplayRecordingSourceKind.custom,
    ]);
  });

  test('skips hidden subfolders in full scans and directory deltas', () async {
    final recordings = _directory(root, 'Recordings');
    final games = _directory(recordings, 'Games');
    final hidden = _directory(games, 'Highlights');
    final child = _directory(hidden, 'Separate source');
    final old = now.subtract(const Duration(seconds: 10));
    _clip(recordings, 'parent.mp4', old);
    _clip(hidden, 'hidden.mp4', old);
    _clip(child, 'child.mp4', old);
    final library = RecordingLibrary(
      now: () => now,
      discoverSources: () async => [
        _source(recordings, GameplayRecordingSourceKind.obs),
        _source(hidden, GameplayRecordingSourceKind.nvidiaGallery),
        _source(child, GameplayRecordingSourceKind.geforceNow),
      ],
    );
    expect((await library.scan()).folders, hasLength(3));
    expect(
      await library.removeFolder(hidden.path),
      isA<RecordingFolderRemoval>(),
    );

    final reconciled = await library.scanChanges({});
    expect(
      reconciled.folders.expand(
        (folder) => folder.clips.map((clip) => clip.name),
      ),
      unorderedEquals(['parent.mp4', 'child.mp4']),
    );
    expect(library.watchRoots, unorderedEquals([recordings.path, child.path]));

    _clip(games, 'new-game.mp4', old);
    _clip(hidden, 'new-hidden.mp4', old);
    _clip(child, 'new-child.mp4', old);
    final delta = await library.scanChanges({
      recordings.path: {games.path, _file(hidden, 'new-hidden.mp4').path},
      child.path: {_file(child, 'new-child.mp4').path},
    });
    expect(
      delta.folders.expand((folder) => folder.clips.map((clip) => clip.name)),
      unorderedEquals([
        'new-game.mp4',
        'parent.mp4',
        'new-child.mp4',
        'child.mp4',
      ]),
    );
  });

  test('a failed folder preference change can be retried safely', () async {
    final recordings = _directory(root, 'Recordings');
    _clip(recordings, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
    final preferences = _FailingPreferences()..failSaves = false;
    _usePreferences(preferences);
    Future<RecordingLibrary> openLibrary() async => RecordingLibrary(
      settings: await AppSettings.load(),
      now: () => now,
      discoverSources: () async => [
        _source(recordings, GameplayRecordingSourceKind.obs),
      ],
    );

    final library = await openLibrary();
    await library.scan();
    preferences.failingKey = _hiddenFoldersKey;
    await expectLater(library.removeFolder(recordings.path), throwsStateError);
    expect((await library.scan()).folders.single.path, recordings.path);

    preferences.failingKey = null;
    final removal = (await library.removeFolder(recordings.path))!;
    preferences.failingKey = _hiddenFoldersKey;
    await expectLater(library.restoreFolder(removal), throwsStateError);
    await expectLater(library.addFolder(recordings.path), throwsStateError);
    expect((await library.scan()).folders, isEmpty);
    expect(preferences.reads, 1);

    preferences.failReads = true;
    final restarted = await openLibrary();
    final failedRead = await restarted.scan();
    expect(failedRead.folders, isEmpty);
    expect(failedRead.hasUnreadableFolders, isTrue);
    expect(
      await restarted.folderCoverage(recordings.path),
      RecordingFolderCoverage.excluded,
    );

    preferences.failReads = false;
    expect((await restarted.scan(discover: true)).hasUnreadableFolders, isTrue);
    expect(preferences.reads, 2);
    await restarted.retrySettings();
    final reloaded = await restarted.scan();
    expect(reloaded.folders, isEmpty);
    expect(reloaded.hasUnreadableFolders, isFalse);
    expect(preferences.reads, 3);

    preferences.failingKey = null;
    expect(await restarted.addFolder(recordings.path), isTrue);
    expect((await restarted.scan()).folders.single.path, recordings.path);
  });

  test('a failed save leaves the folder absent and permits a retry', () async {
    final recordings = _directory(root, 'Recordings');
    _clip(recordings, 'clip.mp4', now.subtract(const Duration(seconds: 10)));
    final preferences = _FailingPreferences();
    _usePreferences(preferences);
    final library = RecordingLibrary(
      settings: await AppSettings.load(),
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
  bool failReads = false;
  String? failingKey;
  int reads = 0;

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    reads++;
    if (failReads) throw StateError('Could not read preferences');
    return super.getPreferences(parameters, options);
  }

  @override
  Future<bool> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) async {
    if (failSaves || key == failingKey) {
      throw StateError('Could not save preferences');
    }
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
