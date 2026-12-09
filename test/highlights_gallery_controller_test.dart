import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
      final controller = HighlightsGalleryController(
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

      await controller.addFolder(folder.path);

      final recordingFolder = controller.value!.folders.single;
      expect(recordingFolder.path, folder.path);
      expect(recordingFolder.kinds, [GameplayRecordingSourceKind.custom]);
      expect(recordingFolder.clips.single.name, 'clip.mp4');
    },
  );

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
}

GameplayRecordingSource _source(Directory folder) => GameplayRecordingSource(
  path: folder.path,
  kind: GameplayRecordingSourceKind.obs,
);
