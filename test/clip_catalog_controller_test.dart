import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/clip_catalog_controller.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _first = VideoInfo(
  path: 'first.mp4',
  duration: Duration(seconds: 24),
  hasAudio: true,
);
const _second = VideoInfo(
  path: 'second.mp4',
  duration: Duration(seconds: 45),
  hasAudio: true,
);

Future<ClipRatingSource> _prepare(VideoInfo video) async => ClipRatingSource(
  video: video,
  sizeBytes: 320,
  modifiedAt: DateTime.utc(2025),
  createdAt: DateTime.utc(2025),
);

void main() {
  test('a late read cannot replace the newly opened clip details', () async {
    final firstDetails = Completer<ClipCatalogMetadata>();
    final first = await _prepare(_first);
    final controller = ClipCatalogController(
      prepare: _prepare,
      readMetadata: (source) async => source.pathKey == first.pathKey
          ? firstDetails.future
          : (rating: 3, tags: ['Other']),
      toggleRating: (_, stars) async => stars,
      saveTags: (_, tags) async => tags,
    );
    addTearDown(controller.dispose);

    controller.select(_first);
    await pumpEventQueue();
    expect(controller.value.loading, isTrue);

    controller.select(_second);
    await pumpEventQueue();
    expect(controller.value.rating, 3);

    firstDetails.complete((rating: 8, tags: ['First']));
    await pumpEventQueue();
    expect(controller.value.rating, 3);
    expect(controller.value.tags, ['Other']);
    expect(controller.value.loading, isFalse);
  });

  test('reopening a clip waits for its pending rating change', () async {
    final first = await _prepare(_first);
    final cleared = Completer<int?>();
    var reads = 0;
    int? storedRating = 8;
    final presses = <int>[];
    final controller = ClipCatalogController(
      prepare: _prepare,
      readMetadata: (source) async {
        if (source.pathKey != first.pathKey) {
          return (rating: 3, tags: ['Other']);
        }
        reads++;
        return (rating: storedRating, tags: ['Clutch']);
      },
      toggleRating: (_, stars) async {
        presses.add(stars);
        return storedRating = await cleared.future;
      },
      saveTags: (_, tags) async => tags,
    );
    addTearDown(controller.dispose);

    controller.select(_first);
    await pumpEventQueue();
    expect(controller.value.rating, 8);

    final write = controller.rate(8);
    expect(controller.value.saving, isTrue);
    expect(controller.value.rating, 8);
    controller.select(_second);
    await pumpEventQueue();
    expect(controller.value.rating, 3);

    controller.select(_first);
    await pumpEventQueue();
    expect(controller.value.loading, isTrue);
    expect(reads, 1);

    cleared.complete(null);
    await controller.pendingWrite;
    expect(await write, isTrue);
    await pumpEventQueue();
    expect(presses, [8]);
    expect(reads, 2);
    expect(controller.value.rating, isNull);
    expect(controller.value.tags, ['Clutch']);
    expect(controller.value.loading, isFalse);
  });

  test(
    'a failed read can be retried and a failed write leaves the saved score',
    () async {
      var shouldFailRead = true;
      final controller = ClipCatalogController(
        prepare: _prepare,
        readMetadata: (_) async {
          if (shouldFailRead) throw StateError('The rating could not be read');
          return (rating: 6, tags: ['Clutch']);
        },
        toggleRating: (_, _) =>
            throw StateError('The rating could not be saved'),
        saveTags: (_, _) => throw StateError('The tags could not be saved'),
      );
      addTearDown(controller.dispose);

      controller.select(_first);
      await pumpEventQueue();
      expect(controller.value.loadFailed, isTrue);
      expect(controller.value.loading, isFalse);

      shouldFailRead = false;
      await controller.retry();
      expect(controller.value.loadFailed, isFalse);
      expect(controller.value.rating, 6);

      expect(await controller.rate(8), isFalse);
      expect(controller.value.saving, isFalse);
      expect(controller.value.rating, 6);
      await expectLater(controller.saveTags(_first, ['New']), throwsStateError);
      expect(controller.value.tags, ['Clutch']);
      await controller.pendingWrite;
    },
  );

  test('an open tag dialog can only save to its original clip', () async {
    final first = await _prepare(_first);
    final writes = <String>[];
    final controller = ClipCatalogController(
      prepare: _prepare,
      readMetadata: (source) async => source.pathKey == first.pathKey
          ? (rating: 8, tags: ['Old'])
          : (rating: 3, tags: ['Other']),
      toggleRating: (_, stars) async => stars,
      saveTags: (source, tags) async {
        writes.add(source.pathKey);
        return ['New'];
      },
    );
    addTearDown(controller.dispose);

    controller.select(_first);
    await pumpEventQueue();
    await controller.saveTags(_first, ['new']);
    expect(controller.value.rating, 8);
    expect(controller.value.tags, ['New']);

    controller.select(_second);
    await pumpEventQueue();
    await expectLater(controller.saveTags(_first, ['Wrong']), throwsStateError);
    expect(writes, [first.pathKey]);
    expect(controller.value.rating, 3);
    expect(controller.value.tags, ['Other']);
  });
}
