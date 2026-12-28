import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/gallery/recording_move.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/platform/windows/windows_video_move.dart';

void main() {
  late ClipRatingStore catalog;
  late File original;
  late File target;
  late RecordingLocation source;

  Future<ClipRatingSource> identify(File file) => ClipRatingSource.fromVideo(
    VideoInfo(
      path: file.path,
      duration: const Duration(seconds: 5),
      hasAudio: false,
    ),
  );

  setUp(() async {
    final root = await Directory.systemTemp.createTemp(
      'studio-recording-move-',
    );
    addTearDown(() => root.delete(recursive: true));
    catalog = ClipRatingStore(databasePath: '${root.path}/catalog.sqlite');
    addTearDown(catalog.close);
    original = await File.fromUri(root.uri.resolve('clip.mp4'))
        .writeAsString('recording');
    await original.setLastModified(DateTime.utc(2024));
    target = File.fromUri(root.uri.resolve('highlights/clip.mp4'));
    await target.parent.create();
    final clip = await identify(original);
    source = (path: clip.path, key: clip.fileKey);
    await catalog.saveTags(clip, ['Clutch', 'Duo']);
    await catalog.toggleRating(clip, 9);
  });

  Future<String> transfer(String path, String folder) async {
    if (Platform.isWindows) return moveVideoFile(path, folder);
    // Reserve the name exclusively inside the same temporary test volume.
    final output = await File(videoMovePath(path, folder))
        .create(exclusive: true);
    return (await File(path).rename(output.path)).path;
  }

  Future<RecordingLocation> move(RecordingLocation from, File to) =>
      moveRecordingFile(from, to.parent.path, catalog, moveFile: transfer);

  Future<void> expectRecording(RecordingLocation location) async {
    final snapshot = await catalog.loadSnapshot();
    final clip = snapshot.clips.values.single;
    expect(clip.key, location.key);
    expect(clip.path, location.path);
    expect(clip.rating, 9);
    expect(clip.tags, ['Clutch', 'Duo']);
    expect(await File(location.path).readAsString(), 'recording');
  }

  test('moving and undoing keep the same recording and annotations', () async {
    final moved = await move(source, target);
    expect(moved.path, target.path);
    expect(moved.key, (await identify(target)).fileKey);
    expect(await original.exists(), isFalse);
    await expectRecording(moved);

    final restored = await move(moved, original);
    expect(restored, source);
    expect(await target.exists(), isFalse);
    await expectRecording(restored);
  });

  test('a stale gallery card cannot move a replacement recording', () async {
    await original.writeAsString('replaced file');
    await expectLater(move(source, target), throwsA(isA<RecordingChanged>()));
    expect(await target.exists(), isFalse);
    expect(await original.readAsString(), 'replaced file');
    expect(catalog.annotatedClips.value.single.key, source.key);
  });

  test('Undo rejects a destination modified without changing size', () async {
    final moved = await move(source, target);
    await target.setLastModified(DateTime.utc(2025));
    await expectLater(move(moved, original), throwsA(isA<RecordingChanged>()));
    expect(await original.exists(), isFalse);
    await expectRecording(moved);
  });

  test('Undo leaves a newly occupied original path alone', () async {
    final moved = await move(source, target);
    await original.writeAsString('new recording');
    await expectLater(
      move(moved, original),
      throwsA(isA<PathExistsException>()),
    );
    expect(await original.readAsString(), 'new recording');
    await expectRecording(moved);
  });

  Future<void> seedConflict() async {
    // A missing recording still owns this exact destination version.
    await target.writeAsString('unrelated');
    await target.setLastModified(await original.lastModified());
    await catalog.saveTags(await identify(target), ['Existing']);
    await target.delete();
  }

  test(
    'a catalog conflict moves the file back and preserves both rows',
    () async {
      await seedConflict();
      final before = catalog.tags.value;
      await expectLater(
        move(source, target),
        throwsA(isA<CatalogRelinkConflict>()),
      );
      expect(await target.exists(), isFalse);
      expect(await original.readAsString(), 'recording');
      expect((await identify(original)).fileKey, source.key);
      await catalog.loadSnapshot();
      expect(catalog.tags.value, before);
    },
  );

  test(
    'failed rollback reports the surviving file without overwriting another',
    () async {
      await seedConflict();
      final before = catalog.tags.value;
      await expectLater(
        moveRecordingFile(
          source,
          target.parent.path,
          catalog,
          moveFile: (path, folder) async {
            final output = await transfer(path, folder);
            if (path == source.path) {
              await original.writeAsString('new recording');
            }
            return output;
          },
        ),
        throwsA(
          isA<RecordingRecoveryFailure>()
              .having((e) => e.path, 'recovery path', target.path)
              .having(
                (e) => e.cause,
                'rollback error',
                isA<PathExistsException>(),
              ),
        ),
      );
      expect(await original.readAsString(), 'new recording');
      expect(await target.readAsString(), 'recording');
      await catalog.loadSnapshot();
      expect(catalog.tags.value, before);
    },
  );
}
