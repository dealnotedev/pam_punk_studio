import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/platform/windows/gameplay_recording_sources.dart';

void main() {
  final now = DateTime.utc(2025, 6, 1);
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('gallery-controller-test-');
    addTearDown(() => root.delete(recursive: true));
  });

  Directory createRecordings(String name) {
    final folder = Directory.fromUri(root.uri.resolve('$name/'))..createSync();
    File.fromUri(folder.uri.resolve('clip.mp4'))
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(now.subtract(const Duration(minutes: 1)));
    return folder;
  }

  test(
    'initial publication waits for cleanup with the scanned file keys',
    () async {
      final folder = createRecordings('recordings');
      final started = Completer<void>();
      final finish = Completer<void>();
      final scans = <Set<ClipFileKey>>[];
      final controller = HighlightsGalleryController(
        library: RecordingLibrary(initialFolder: folder.path, now: () => now),
        now: () => now,
        loadInitialHistory: (found, startedAt) async {
          scans.add(found);
          if (!started.isCompleted) started.complete();
          await finish.future;
        },
      );
      addTearDown(controller.dispose);
      var updates = 0;
      controller.scanUpdates.addListener(() => updates++);
      final initial = controller.refresh();
      await started.future.timeout(const Duration(seconds: 5));
      expect(controller.value, isNull);
      expect(updates, 0);

      finish.complete();
      await initial;
      final clip = controller.value!.folders.single.clips.single;
      expect(updates, 1);
      await controller.refreshFromUser();
      expect(updates, 2);
      expect(scans, [
        {clip.fileKey},
      ]);
    },
  );

  test('recycling during cleanup repeats only the scan', () async {
    final folder = createRecordings('recordings');
    final clip = File.fromUri(folder.uri.resolve('clip.mp4'));
    final started = Completer<void>();
    final finish = Completer<void>();
    var checks = 0;
    final controller = HighlightsGalleryController(
      library: RecordingLibrary(
        discoverSources: () async => [_source(folder)],
        now: () => now,
      ),
      loadInitialHistory: (_, _) async {
        checks++;
        if (!started.isCompleted) started.complete();
        await finish.future;
      },
    );
    addTearDown(controller.dispose);
    final published = <GameplayRecordingScan>[];
    controller.addListener(() {
      if (controller.value case final scan?) published.add(scan);
    });
    final initial = controller.refresh();
    await started.future.timeout(const Duration(seconds: 5));
    await clip.delete();
    controller.removeRecycledClip(clip.path);
    finish.complete();
    await initial;
    expect(published.single.folders, isEmpty);
    expect(checks, 1);
  });

  test('a catalog error does not block the first gallery', () async {
    final folder = createRecordings('recordings');
    final controller = HighlightsGalleryController(
      library: RecordingLibrary(initialFolder: folder.path, now: () => now),
      loadInitialHistory: (_, _) async =>
          throw StateError('Catalog unavailable'),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.value!.folders.single.clips.single.name, 'clip.mp4');
  });

  test(
    'refresh requests await only the latest discovery and publication',
    () async {
      final previous = createRecordings('previous');
      final current = createRecordings('current');
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      final firstScan = Completer<List<GameplayRecordingSource>>();
      final secondScan = Completer<List<GameplayRecordingSource>>();
      final discoveries = [firstScan, secondScan];
      final started = [firstStarted, secondStarted];
      var discoveryCount = 0;
      final checked = <Set<ClipFileKey>>[];
      final controller = HighlightsGalleryController(
        loadInitialHistory: (found, _) async => checked.add(found),
        library: RecordingLibrary(
          discoverSources: () {
            final index = discoveryCount++;
            started[index].complete();
            return discoveries[index].future;
          },
          now: () => now,
        ),
      );
      addTearDown(controller.dispose);

      final publishedPaths = <String>[];
      controller.addListener(() {
        publishedPaths.add(controller.value!.folders.single.path);
      });

      final firstRefresh = controller.refresh();
      await firstStarted.future;
      var rediscoveryFinished = false;
      var repeatedRefreshFinished = false;
      final rediscovery = controller.refresh(discover: true).then((_) {
        rediscoveryFinished = true;
      });
      final repeatedRefresh = controller.refresh().then((_) {
        repeatedRefreshFinished = true;
      });

      firstScan.complete([_source(previous)]);
      await secondStarted.future;
      expect(publishedPaths, isEmpty);
      expect(rediscoveryFinished, isFalse);
      expect(repeatedRefreshFinished, isFalse);

      secondScan.complete([_source(current)]);
      await Future.wait([firstRefresh, rediscovery, repeatedRefresh]);

      expect(discoveryCount, 2);
      expect(publishedPaths, [current.path]);
      expect(checked.single, {
        controller.value!.folders.single.clips.single.fileKey,
      });
      expect(rediscoveryFinished, isTrue);
      expect(repeatedRefreshFinished, isTrue);
    },
  );

  test(
    'unchanged scans keep the same snapshot and publish only once',
    () async {
      final folder = createRecordings('recordings');
      final controller = HighlightsGalleryController(
        library: RecordingLibrary(
          discoverSources: () async => [_source(folder)],
          now: () => now,
        ),
      );
      addTearDown(controller.dispose);
      var publications = 0;
      controller.addListener(() => publications++);

      await controller.refresh();
      final first = controller.value;
      await controller.refresh(discover: true);

      expect(controller.value, same(first));
      expect(controller.value!.folders.single.path, folder.path);
      expect(publications, 1);
    },
  );

  test(
    'adding a folder before the first refresh publishes its recordings',
    () async {
      final folder = createRecordings('custom');
      final controller = HighlightsGalleryController(
        library: RecordingLibrary(
          discoverSources: () async => [],
          now: () => now,
        ),
      );
      addTearDown(controller.dispose);

      expect(
        await controller.folderCoverage(folder.path),
        RecordingFolderCoverage.outside,
      );
      expect(controller.value, isNull);
      await controller.addFolder(folder.path);
      expect(
        await controller.folderCoverage(folder.path),
        RecordingFolderCoverage.included,
      );
      final recordingFolder = controller.value!.folders.single;
      expect(recordingFolder.path, folder.path);
      expect(recordingFolder.kinds, [GameplayRecordingSourceKind.custom]);
      expect(recordingFolder.clips.single.name, 'clip.mp4');
    },
  );

  test('a manual source survives recycling, removal and undo', () async {
    final folder = Directory.fromUri(root.uri.resolve('manual/'))..createSync();
    final controller = HighlightsGalleryController(
      library: RecordingLibrary(
        discoverSources: () async => [],
        now: () => now,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.addFolder(folder.path);
    final empty = controller.value!;
    expect(empty.folders.single.path, folder.path);
    expect(empty.folders.single.clips, isEmpty);
    await controller.refresh();
    expect(controller.value, same(empty));

    final file = File.fromUri(folder.uri.resolve('clip.mp4'))
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(now.subtract(const Duration(minutes: 1)));
    await controller.refresh();
    expect(controller.value!.folders.single.clips.single.path, file.path);
    await file.delete();
    controller.removeRecycledClip(file.path);
    final recycled = controller.value!;
    expect(recycled.folders.single.clips, isEmpty);
    await controller.refresh();
    expect(controller.value, same(recycled));

    final removal = (await controller.removeFolder(folder.path))!;
    expect(controller.value!.folders, isEmpty);
    await controller.restoreFolder(removal);
    expect(controller.value!.folders.single.path, folder.path);
    expect(controller.value!.folders.single.clips, isEmpty);
  });

  test('a move updates both folders together without watch events', () async {
    final source = createRecordings('source');
    final target = Directory.fromUri(root.uri.resolve('archive/'))
      ..createSync();
    final library = _TrackedLibrary([source], () => now);
    final controller = HighlightsGalleryController(library: library);
    addTearDown(controller.dispose);
    // A manual refresh works before start() has installed any watchers.
    await controller.addFolder(target.path);
    final original = controller.value!.folders.first.clips.single;
    expect(controller.value!.folders.last.clips, isEmpty);
    final published = <GameplayRecordingScan>[];
    controller.addListener(() => published.add(controller.value!));

    final destination = File.fromUri(target.uri.resolve(original.name)).path;
    await File(original.path).rename(destination);
    await controller.refreshAfterMove(original.path, destination: destination);

    final moved = published.single.folders.single;
    expect(moved.path, target.path);
    expect(moved.clips.single.path, destination);
    expect(library.batches.single, {
      source.path: {original.path},
      target.path: {destination},
    });

    await File(destination).rename(original.path);
    await controller.refreshAfterMove(destination, destination: original.path);
    expect(published, hasLength(2));
    final restored = published.last.folders;
    expect(restored.first.clips.single.path, original.path);
    expect(restored.last.path, target.path);
    expect(restored.last.clips, isEmpty);
    expect(library.fullScans, 1);
  });

  test('a move supersedes a full scan waiting on initial history', () async {
    final source = createRecordings('source');
    final target = Directory.fromUri(root.uri.resolve('archive/'))
      ..createSync();
    final started = Completer<void>();
    final finish = Completer<void>();
    final controller = HighlightsGalleryController(
      library: _TrackedLibrary([source, target], () => now),
      loadInitialHistory: (_, _) async {
        started.complete();
        await finish.future;
      },
    );
    addTearDown(controller.dispose);
    final published = <GameplayRecordingScan>[];
    controller.addListener(() => published.add(controller.value!));
    final initial = controller.refresh();
    await started.future.timeout(const Duration(seconds: 5));
    final original = File.fromUri(source.uri.resolve('clip.mp4'));
    final destination = File.fromUri(target.uri.resolve('clip.mp4')).path;
    await original.rename(destination);
    final moved = controller.refreshAfterMove(
      original.path,
      destination: destination,
    );
    finish.complete();
    await Future.wait([initial, moved]);
    expect(published.single.folders.single.clips.single.path, destination);
  });

  test('recycled clips are removed before the next scan completes', () async {
    final folder = createRecordings('recordings');
    final controller = HighlightsGalleryController(
      library: RecordingLibrary(
        discoverSources: () async => [_source(folder)],
        now: () => now,
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final clip = controller.value!.folders.single.clips.single;
    await File(clip.path)
        .rename(File.fromUri(root.uri.resolve('recycled')).path);

    final recycledPaths = <String?>[];
    controller.addListener(
      () => recycledPaths.add(controller.publishingRecycledPath),
    );
    controller.removeRecycledClip(clip.path);
    expect(controller.value!.folders, isEmpty);
    expect(recycledPaths, [clip.path]);
    expect(controller.publishingRecycledPath, isNull);

    await controller.refresh();
    expect(controller.value!.folders, isEmpty);
    expect(recycledPaths, [clip.path]);
  });

  test(
    'removing a folder replaces an in-flight scan and stops its watch',
    () async {
      final folder = createRecordings('recordings');
      final discoveries = [_source(folder)];
      final pendingDiscovery = Completer<List<GameplayRecordingSource>>();
      final discoveryStarted = Completer<void>();
      final events = StreamController<FileSystemEvent>.broadcast();
      addTearDown(events.close);
      var discoveryCount = 0;
      final controller = HighlightsGalleryController(
        library: RecordingLibrary(
          discoverSources: () async {
            discoveryCount++;
            if (discoveryCount != 2) return discoveries;
            discoveryStarted.complete();
            return pendingDiscovery.future;
          },
          now: () => now,
        ),
        watchDirectory: (_) => events.stream,
        now: () => now,
      );
      addTearDown(controller.dispose);
      final initial = _nextScan(controller);
      controller.start();
      final clip = (await initial).folders.single.clips.single;
      expect(events.hasListener, isTrue);

      final published = <String?>[];
      controller.addListener(
        () => published.add(controller.publishingRemovedFolderPath),
      );
      final refresh = controller.refresh(discover: true);
      await discoveryStarted.future;
      await controller.removeFolder(folder.path);
      expect(published, [folder.path]);
      expect(controller.value!.folders, isEmpty);
      expect(controller.publishingRemovedFolderPath, isNull);

      pendingDiscovery.complete(discoveries);
      await refresh;
      expect(discoveryCount, 3);
      expect(controller.value!.folders, isEmpty);
      expect(published, hasLength(1));
      expect(events.hasListener, isFalse);
      expect(File(clip.path).existsSync(), isTrue);

      await controller.addFolder(folder.path);
      expect(controller.value!.folders.single.clips, [clip]);
      expect(events.hasListener, isTrue);
    },
  );

  test(
    'disposing during discovery prevents a pending scan from publishing',
    () async {
      final folder = createRecordings('recordings');
      final discoveryStarted = Completer<void>();
      final discovery = Completer<List<GameplayRecordingSource>>();
      final controller = HighlightsGalleryController(
        library: RecordingLibrary(
          discoverSources: () {
            discoveryStarted.complete();
            return discovery.future;
          },
          now: () => now,
        ),
      );
      var publications = 0;
      controller.addListener(() => publications++);

      final refresh = controller.refresh();
      await discoveryStarted.future;
      controller.dispose();
      discovery.complete([_source(folder)]);
      await refresh;

      expect(controller.value, isNull);
      expect(publications, 0);
    },
  );

  test(
    'watch events use a debounced batch and stay buffered while hidden',
    () async {
      final folder = createRecordings('watched');
      final library = _TrackedLibrary([folder], () => now);
      final events = StreamController<FileSystemEvent>.broadcast(sync: true);
      addTearDown(events.close);
      final watched = <String>[];
      final controller = HighlightsGalleryController(
        library: library,
        watchDirectory: (path) {
          watched.add(path);
          return events.stream;
        },
        now: () => now,
        watchDebounce: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      controller.setActive(false);
      controller.start();
      await pumpEventQueue();
      expect(library.fullScans, 0);

      final initial = _nextScan(controller);
      controller.setActive(true);
      final original = (await initial).folders.single.clips.single.path;
      expect(watched, [folder.path]);

      final renamed = File.fromUri(folder.uri.resolve('renamed.mp4')).path;
      final liveUpdate = _nextScan(controller);
      File(original).renameSync(renamed);
      events
        ..add(FileSystemModifyEvent(folder.path, true, false))
        ..add(
          FileSystemModifyEvent(
            File.fromUri(folder.uri.resolve('recorder.log')).path,
            false,
            true,
          ),
        )
        ..add(FileSystemMoveEvent(original, false, renamed))
        ..add(FileSystemModifyEvent(renamed, false, true));
      expect(library.batches, isEmpty);
      expect((await liveUpdate).folders.single.clips.single.path, renamed);
      expect(library.batches, [
        {
          folder.path: {original, renamed},
        },
      ]);

      controller.setActive(false);
      File(renamed).deleteSync();
      events.add(FileSystemDeleteEvent(renamed, false));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(controller.value!.folders.single.clips.single.path, renamed);
      expect(library.batches, hasLength(1));
      expect(events.hasListener, isTrue);

      final resumed = _nextScan(controller);
      controller.setActive(true);
      expect((await resumed).folders, isEmpty);
      expect(library.fullScans, 1);
      expect(library.batches.last, {
        folder.path: {renamed},
      });
      expect(watched, [folder.path]);
    },
  );

  test('the recording cooldown expires without another watch event', () async {
    final folder = createRecordings('recording');
    final path = File.fromUri(folder.uri.resolve('clip.mp4')).path;
    final readyAt = now.add(const Duration(milliseconds: 150));
    File(path)
        .setLastModifiedSync(readyAt.subtract(const Duration(seconds: 4)));
    var clock = now;
    final library = _TrackedLibrary([folder], () => clock);
    final events = StreamController<FileSystemEvent>.broadcast();
    addTearDown(events.close);
    final controller = HighlightsGalleryController(
      library: library,
      watchDirectory: (_) => events.stream,
      now: () => clock,
    );
    addTearDown(controller.dispose);

    final initial = _nextScan(controller);
    controller.start();
    expect((await initial).folders, isEmpty);
    expect(library.nextRecordingCheck?.toUtc(), readyAt);
    final cooled = _nextScan(controller);
    clock = readyAt;

    expect((await cooled).folders.single.clips.single.path, path);
    expect(library.fullScans, 1);
    expect(library.batches, [<String, Set<String>>{}]);
  });

  test('a lost watcher refreshes only its own root', () async {
    final folder = createRecordings('unwatched');
    final healthy = createRecordings('healthy');
    final library = _TrackedLibrary([folder, healthy], () => now);
    final events = StreamController<FileSystemEvent>.broadcast(sync: true);
    final healthyEvents = StreamController<FileSystemEvent>.broadcast();
    addTearDown(events.close);
    addTearDown(healthyEvents.close);
    final registrations = <String, int>{};
    final controller = HighlightsGalleryController(
      library: library,
      watchDirectory: (path) {
        registrations.update(path, (count) => count + 1, ifAbsent: () => 1);
        return path == folder.path ? events.stream : healthyEvents.stream;
      },
      now: () => now,
      fallbackInterval: const Duration(milliseconds: 20),
    );
    addTearDown(controller.dispose);

    final initial = _nextScan(controller);
    controller.start();
    for (final recordings in (await initial).folders) {
      File(recordings.clips.single.path).deleteSync();
    }
    final recovered = _nextScan(controller);
    events.addError(const FileSystemException('Watch stopped'));

    expect((await recovered).folders.single.path, healthy.path);
    expect(library.fullScans, 1);
    expect(registrations, {folder.path: 2, healthy.path: 1});
    expect(library.batches, [
      {
        folder.path: {folder.path},
      },
    ]);
  });
}

GameplayRecordingSource _source(Directory folder) => GameplayRecordingSource(
  path: folder.path,
  kind: GameplayRecordingSourceKind.obs,
);

Future<GameplayRecordingScan> _nextScan(
  HighlightsGalleryController controller,
) {
  final next = Completer<GameplayRecordingScan>();
  void listener() {
    controller.removeListener(listener);
    next.complete(controller.value!);
  }

  controller.addListener(listener);
  return next.future.timeout(const Duration(seconds: 5));
}

final class _TrackedLibrary extends RecordingLibrary {
  _TrackedLibrary(List<Directory> directories, DateTime Function() now)
    : super(
        discoverSources: () async => directories.map(_source).toList(),
        now: now,
      );

  int fullScans = 0;
  final batches = <Map<String, Set<String>>>[];

  @override
  Future<GameplayRecordingScan> scan({
    bool discover = false,
    bool Function()? isCancelled,
  }) {
    fullScans++;
    return super.scan(discover: discover, isCancelled: isCancelled);
  }

  @override
  Future<GameplayRecordingScan> scanChanges(
    Map<String, Set<String>> changes, {
    bool Function()? isCancelled,
  }) {
    batches.add(changes);
    return super.scanChanges(changes, isCancelled: isCancelled);
  }
}
