import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/platform/windows/windows_video_move.dart';

void main() {
  late Directory root;
  late Directory destination;
  late File source;
  late File target;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('studio-move-');
    addTearDown(() => root.delete(recursive: true));
    destination = await Directory('${root.path}/My clips').create();
    const name = 'Take #1 %20 – Ü.mp4';
    source = await File('${root.path}/$name').writeAsString('recording');
    target = File('${destination.path}/$name');
  });

  test('a move preserves literal filename characters in the path', () {
    expect(
      videoMovePath(source.path, '${destination.path}/'),
      target.absolute.uri.toFilePath(),
    );
  });

  test('empty or truncated paths do not resolve to a move target', () {
    for (final invalid in ['', 'clip.mp4\u0000ignored']) {
      expect(
        () => videoMovePath(invalid, destination.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        () => videoMovePath(source.path, invalid),
        throwsA(isA<FileSystemException>()),
      );
    }
  });

  group('Windows video move', () {
    Future<void> checkMove(Directory folder) async {
      await source.setLastModified(DateTime.utc(2021, 4, 5, 6, 7, 8, 123));
      final timestamp = await source.lastModified();
      final path = await moveVideoFile(source.path, folder.path);
      expect(path, videoMovePath(source.path, folder.path));
      expect(await source.exists(), isFalse);
      expect(await File(path).readAsString(), 'recording');
      expect(await File(path).lastModified(), timestamp);
    }

    test('keeps the recording and its modification time', () async {
      await checkMove(destination);
    });

    test('rejects another file with the same name', () async {
      await target.writeAsString('existing');
      await expectLater(
        moveVideoFile(source.path, destination.path),
        throwsA(isA<PathExistsException>()),
      );
      expect(await source.readAsString(), 'recording');
      expect(await target.readAsString(), 'existing');
    });

    test('two concurrent moves cannot overwrite each other', () async {
      final otherFolder = await Directory('${root.path}/other').create();
      final other = await File(videoMovePath(source.path, otherFolder.path))
          .writeAsString('second');
      Future<bool> attempt(File file) async {
        try {
          await moveVideoFile(file.path, destination.path);
          return true;
        } on PathExistsException {
          return false;
        }
      }

      final results = await Future.wait([attempt(source), attempt(other)]);
      expect(results, unorderedEquals([true, false]));
      expect(
        await target.readAsString(),
        results.first ? 'recording' : 'second',
      );
      final remaining = results.first ? other : source;
      expect(
        await remaining.readAsString(),
        results.first ? 'second' : 'recording',
      );
    });

    test(
      'rejects missing and current folders without moving the clip',
      () async {
        for (final folder in ['${root.path}/missing', '${root.path}/.']) {
          await expectLater(
            moveVideoFile(source.path, folder),
            throwsA(isA<FileSystemException>()),
          );
          expect(await source.readAsString(), 'recording');
        }
      },
    );

    test('never moves a directory instead of a recording', () async {
      final directory = await Directory('${root.path}/fake.mp4').create();
      await expectLater(
        moveVideoFile(directory.path, destination.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(await directory.exists(), isTrue);
      expect(await destination.list().isEmpty, isTrue);
    });

    test(
      'moves across volumes and respects an existing destination',
      () async {
        final other = await Directory.current.createTemp('studio-move-');
        addTearDown(() => other.delete(recursive: true));
        final conflict = await File(videoMovePath(source.path, other.path))
            .writeAsString('existing');
        await expectLater(
          moveVideoFile(source.path, other.path),
          throwsA(isA<PathExistsException>()),
        );
        expect(await conflict.readAsString(), 'existing');
        expect(await source.readAsString(), 'recording');
        await conflict.delete();
        await checkMove(other);
      },
      skip:
          Directory.systemTemp.absolute.uri.pathSegments.first.toLowerCase() ==
          Directory.current.uri.pathSegments.first.toLowerCase(),
    );
  }, skip: !Platform.isWindows);
}
