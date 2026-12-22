import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/highlights_gallery_controller.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_files.dart';
import 'package:pam_punk_studio/src/gallery/missing_clips_controller.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('missing-clips-test-');
    addTearDown(() => root.delete(recursive: true));
  });

  Future<File> createClip(String path) =>
      File.fromUri(root.uri.resolve(path)).writeAsBytes([1, 2, 3]);

  Future<CatalogClip> record(
    File file,
    int id, {
    DateTime? recycledAt,
    bool tagOnly = false,
  }) async {
    final stat = await file.stat();
    return (
      id: id,
      path: file.path,
      key: clipFileKey(file.path, stat.size, stat.modified),
      createdAtUs: null,
      rating: tagOnly ? null : 8,
      tags: tagOnly ? const ['Test tag'] : const <String>[],
      recycledAt: recycledAt,
    );
  }

  test('checks saved paths and includes missing tag-only clips', () async {
    final available = await createClip('available.mp4');
    final removed = await createClip('removed.mp4');
    final currentRecord = await record(available, 1);
    final missingRecord = await record(removed, 2, tagOnly: true);
    await removed.delete();

    final result = await checkMissingClipFiles([currentRecord, missingRecord]);

    expect(result.missing, [missingRecord]);
    expect(result.restored, isEmpty);
    expect(result.creationTimes, {
      currentRecord: (await available.stat()).changed.microsecondsSinceEpoch,
    });
  });

  test(
    'detects a renamed folder and a replaced version at the saved path',
    () async {
      final clips = await Directory.fromUri(root.uri.resolve('clips/'))
          .create();
      final moved = await createClip('clips/moved.mp4');
      final replaced = await createClip('replaced.mp4');
      final movedRecord = await record(moved, 1);
      final replacedRecord = await record(replaced, 2);
      await clips.rename(Directory.fromUri(root.uri.resolve('renamed/')).path);
      await replaced.writeAsBytes([4, 5, 6, 7]);

      final result = await checkMissingClipFiles([movedRecord, replacedRecord]);

      expect(result.missing, [movedRecord, replacedRecord]);
      expect(result.restored, isEmpty);
      expect(result.creationTimes, isEmpty);
    },
  );

  test(
    'suppresses app-recycled clips and detects exact restorations',
    () async {
      final recycledAt = DateTime.utc(2026, 12, 11);
      final restored = await createClip('restored.mp4');
      final recycled = await createClip('recycled.mp4');
      final restoredRecord = await record(restored, 1, recycledAt: recycledAt);
      final recycledRecord = await record(recycled, 2, recycledAt: recycledAt);
      final stored = await restored.rename(
        File.fromUri(root.uri.resolve('restore-source.mp4')).path,
      );
      await recycled.delete();

      final beforeRestore = await checkMissingClipFiles([
        restoredRecord,
        recycledRecord,
      ]);
      expect(beforeRestore.missing, isEmpty);
      expect(beforeRestore.restored, isEmpty);
      await stored.rename(restored.path);

      final result = await checkMissingClipFiles([
        restoredRecord,
        recycledRecord,
      ]);

      expect(result.missing, isEmpty);
      expect(result.restored, [restoredRecord]);
    },
  );

  test(
    'does not report a file on an unavailable Windows drive as missing',
    () async {
      final path = r'Z:\Clips\offline.mp4';
      final clip = (
        id: 1,
        path: path,
        key: clipFileKey(path, 3, DateTime.utc(2026, 12, 11)),
        createdAtUs: null,
        rating: 8,
        tags: const <String>[],
        recycledAt: null,
      );

      final result = await checkMissingClipFiles([clip]);

      expect(result.missing, isEmpty);
      expect(result.restored, isEmpty);
    },
    skip: !Platform.isWindows || Directory(r'Z:\').existsSync(),
  );

  test(
    'a full refresh checks paths outside unchanged recording folders',
    () async {
      final file = await createClip('outside-recordings.mp4');
      final annotated = await record(file, 1);
      final recordingFolder = await Directory.fromUri(
        root.uri.resolve('gallery/'),
      ).create();
      final catalog = ValueNotifier<List<CatalogClip>>([annotated]);
      final recordings = HighlightsGalleryController(
        library: RecordingLibrary(initialFolder: recordingFolder.path),
      );
      final backfilled = Completer<Map<CatalogClip, int>>();
      final missing = MissingClipsController(
        annotatedClips: catalog,
        scanUpdates: recordings.scanUpdates,
        clearRecycled: (_) async {},
        backfillCreationTimes: (times) async {
          if (!backfilled.isCompleted) backfilled.complete(times);
        },
      );
      addTearDown(catalog.dispose);
      addTearDown(recordings.dispose);
      addTearDown(missing.dispose);

      await recordings.refresh();
      expect(await backfilled.future.timeout(const Duration(seconds: 5)), {
        annotated: (await file.stat()).changed.microsecondsSinceEpoch,
      });
      final originalScan = recordings.value;
      expect(originalScan!.folders.single.path, recordingFolder.path);
      expect(originalScan.folders.single.clips, isEmpty);
      expect(missing.value, isEmpty);

      final detected = Completer<List<CatalogClip>>();
      missing.addListener(() {
        if (!detected.isCompleted) detected.complete(missing.value);
      });
      await file.rename(File.fromUri(root.uri.resolve('moved.mp4')).path);
      await recordings.refresh();

      expect(recordings.value, same(originalScan));
      expect(await detected.future.timeout(const Duration(seconds: 5)), [
        annotated,
      ]);
    },
  );
}
