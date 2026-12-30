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

  CatalogClip otherClip(
    String name,
    int size, {
    Duration modifiedOffset = Duration.zero,
  }) {
    final path = File.fromUri(directory.uri.resolve('original/$name')).path;
    return (
      id: null,
      path: path,
      key: clipFileKey(path, size, modified.add(modifiedOffset)),
      createdAtUs: null,
      rating: null,
      tags: const [],
      recycledAt: null,
    );
  }

  void expectEmpty(MissingClipSearchResult result) {
    expect(result.automatic, isEmpty);
    expect(result.choices, isEmpty);
  }

  test(
    'one recursive scan returns only unique matches for selected versions',
    () async {
      final second = otherClip('Second.mp4', 3);
      final otherSize = otherClip('Other.mp4', 4);
      final absent = otherClip('Absent.mp4', 5);
      final firstPath = await file('nested/Clip.mp4');
      final secondPath = await file('Second.mp4');
      final otherPath = await file('copies/Other.mp4', bytes: [1, 2, 3, 4]);
      final clips = [missing, second, otherSize, absent, missing];
      final matches = await findMissingClipsInFolder(directory, clips);
      expect(matches.choices, isEmpty);
      expect(matches.automatic, {
        missing.key: (
          path: firstPath,
          key: clipFileKey(firstPath, 3, modified),
        ),
        second.key: (
          path: secondPath,
          key: clipFileKey(secondPath, 3, modified),
        ),
        otherSize.key: (
          path: otherPath,
          key: clipFileKey(otherPath, 4, modified),
        ),
      });
    },
  );

  test('cancelling a batch discards partially collected candidates', () async {
    await file('Clip.mp4');
    await file('Second.mp4');
    var checks = 0;
    final matches = await findMissingClipsInFolder(directory, [
      missing,
      otherClip('Second.mp4', 3),
    ], isCancelled: () => ++checks >= 3);
    expectEmpty(matches);
  });

  test('skips weak matches, unsupported files and directories', () async {
    await file('renamed.mp4');
    await file('wrong-size/Clip.mp4', bytes: [1, 2, 3, 4]);
    await file('not-video.txt');
    await file('copies/Clip.mp4', modifiedOffset: const Duration(seconds: 3));
    await Directory.fromUri(directory.uri.resolve('Clip.mp4/')).create();
    expectEmpty(
      await findMissingClipsInFolder(directory, [
        missing,
        otherClip('not-video.txt', 3),
      ]),
    );
  });

  test(
    'names ignore case and file times allow a two-second difference',
    () async {
      final withinTolerance = await file(
        'archive/rounds/CLIP.MP4',
        modifiedOffset: const Duration(seconds: 2),
      );
      await file(
        'older/Clip.mp4',
        modifiedOffset: const Duration(seconds: 2, milliseconds: 100),
      );
      final result = await findMissingClipsInFolder(directory, [missing]);
      expect(result.choices, isEmpty);
      expect(result.automatic, {
        missing.key: (
          path: withinTolerance,
          key: clipFileKey(
            withinTolerance,
            3,
            modified.add(const Duration(seconds: 2)),
          ),
        ),
      });
    },
  );

  test('offers all matching copies in path order and keeps unique matches automatic', () async {
    final z = await file('z/Clip.mp4');
    final a = await file('a/Clip.mp4');
    final b = await file('b/Clip.mp4');
    await file('old/Clip.mp4', modifiedOffset: const Duration(seconds: -3));
    final other = otherClip('Second.mp4', 3);
    final path = await file('Second.mp4');
    final result = await findMissingClipsInFolder(directory, [missing, other]);
    expect(result.automatic, {
      other.key: (path: path, key: clipFileKey(path, 3, modified)),
    });
    expect(result.choices, {
      missing.key: [
        for (final copy in [a, b, z])
          (path: copy, key: clipFileKey(copy, 3, modified)),
      ],
    });
  });

  test('shared files require a choice for each competing original', () async {
    final other = otherClip('archive/Clip.mp4', 3);
    final path = await file('new/Clip.mp4');
    final shared = (path: path, key: clipFileKey(path, 3, modified));
    for (final clips in [
      [missing, other],
      [other, missing],
    ]) {
      final result = await findMissingClipsInFolder(directory, clips);
      expect(result.automatic, isEmpty);
      expect(result.choices, {
        missing.key: [shared],
        other.key: [shared],
      });
    }
  });

  test('a shared match keeps even a unique alternative manual', () async {
    final other = otherClip(
      'archive/Clip.mp4',
      3,
      modifiedOffset: const Duration(seconds: 3),
    );
    final exclusive = await file('Clip.mp4');
    final shared = await file(
      'backup/Clip.mp4',
      modifiedOffset: const Duration(seconds: 1),
    );
    final result = await findMissingClipsInFolder(directory, [missing, other]);
    expect(result.automatic, isEmpty);
    expect(
      result.choices[missing.key]!.map((m) => m.path),
      unorderedEquals([exclusive, shared]),
    );
    expect(result.choices[other.key]!.single.path, shared);
  });

  test(
    'distinguishes recordings with the same name and different sizes',
    () async {
      final other = otherClip('archive/Clip.mp4', 4);
      final chosen = await file('new/Clip.mp4');
      final larger = await file('older/Clip.mp4', bytes: [1, 2, 3, 4]);
      final result = await findMissingClipsInFolder(directory, [
        missing,
        other,
      ]);
      expect(result.choices, isEmpty);
      expect(result.automatic, {
        missing.key: (path: chosen, key: clipFileKey(chosen, 3, modified)),
        other.key: (path: larger, key: clipFileKey(larger, 4, modified)),
      });
    },
  );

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

    expectEmpty(await findMissingClipsInFolder(selected, [missing]));
  });

  test('reports a missing selected folder and supports cancellation', () async {
    final absent = Directory.fromUri(directory.uri.resolve('absent/'));
    await expectLater(
      findMissingClipsInFolder(absent, [missing]),
      throwsA(isA<FileSystemException>()),
    );
    expectEmpty(
      await findMissingClipsInFolder(absent, [
        missing,
      ], isCancelled: () => true),
    );
    expectEmpty(await findMissingClipsInFolder(absent, []));
  });
}
