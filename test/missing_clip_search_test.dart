import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search.dart';

void main() {
  final modified = DateTime.utc(2026, 12, 11, 12);
  late Directory directory;
  late CatalogClip missing;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('missing-search-test-');
    addTearDown(() => directory.delete(recursive: true));
    final original = File.fromUri(directory.uri.resolve('original/Clip.mp4'));
    missing = (
      id: 1,
      path: original.path,
      key: clipFileKey(original.path, 3, modified),
      createdAtUs: null,
      rating: 8,
      tags: const <String>[],
      recycledAt: null,
    );
  });

  Future<String> file(
    String path, {
    Duration modifiedOffset = Duration.zero,
    List<int> bytes = const [1, 2, 3],
  }) async {
    final result = File.fromUri(directory.uri.resolve(path));
    await result.parent.create(recursive: true);
    await result.writeAsBytes(bytes);
    await result.setLastModified(modified.add(modifiedOffset));
    return result.path;
  }

  test(
    'finds nested candidates and ranks the matching name and time first',
    () async {
      final strongest = await file('archive/rounds/CLIP.MP4');
      final renamed = await file('Archive export.mkv');
      final copied = await file(
        'copies/Clip.mp4',
        modifiedOffset: const Duration(days: 1),
      );

      final matches = await searchMissingClipFolder(directory, missing);

      expect(matches, [
        (
          path: strongest,
          key: clipFileKey(strongest, 3, modified),
          sameName: true,
          sameModifiedTime: true,
        ),
        (
          path: copied,
          key: clipFileKey(copied, 3, modified.add(const Duration(days: 1))),
          sameName: true,
          sameModifiedTime: false,
        ),
        (
          path: renamed,
          key: clipFileKey(renamed, 3, modified),
          sameName: false,
          sameModifiedTime: true,
        ),
      ]);
    },
  );

  test(
    'requires a supported file of the same size with matching evidence',
    () async {
      final withinTolerance = await file(
        'renamed/clip-other-name.mp4',
        modifiedOffset: const Duration(seconds: 2),
      );
      await file('wrong/clip.mp4', bytes: [1, 2, 3, 4]);
      await file('not-video.txt');
      await file(
        'outside-tolerance.mp4',
        modifiedOffset: const Duration(seconds: 2, milliseconds: 100),
      );
      await Directory.fromUri(directory.uri.resolve('Clip.mp4/')).create();

      expect(await searchMissingClipFolder(directory, missing), [
        (
          path: withinTolerance,
          key: clipFileKey(
            withinTolerance,
            3,
            modified.add(const Duration(seconds: 2)),
          ),
          sameName: false,
          sameModifiedTime: true,
        ),
      ]);
    },
  );

  test('keeps ambiguous matches in a stable order', () async {
    final second = await file('z/Clip.mp4');
    final first = await file('a/Clip.mp4');

    for (var attempt = 0; attempt < 2; attempt++) {
      final matches = await searchMissingClipFolder(directory, missing);
      expect(matches.map((match) => match.path), [first, second]);
    }
  });

  test('does not follow directory links outside the selected folder', () async {
    final outside = await file('outside/Clip.mp4');
    final selected = await Directory.fromUri(directory.uri.resolve('selected/'))
        .create();
    final shortcut = Link.fromUri(selected.uri.resolve('shortcut'));
    try {
      await shortcut.create(File(outside).parent.path);
    } on FileSystemException catch (error) {
      if (!Platform.isWindows || error.osError?.errorCode != 1314) rethrow;
      markTestSkipped('Windows does not allow symbolic link creation.');
      return;
    }

    expect(await searchMissingClipFolder(selected, missing), isEmpty);
  });

  test('reports a missing selected folder and supports cancellation', () async {
    final absent = Directory.fromUri(directory.uri.resolve('absent/'));
    await expectLater(
      searchMissingClipFolder(absent, missing),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      await searchMissingClipFolder(absent, missing, isCancelled: () => true),
      isEmpty,
    );
  });
}
