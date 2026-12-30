import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/platform/windows/windows_video_move.dart';
import 'package:win32/win32.dart';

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
      // Make a reset to the current clock visible even on a very fast copy.
      final created = DateTime.utc(2021, 4, 5, 6, 0, 0, 123);
      using((arena) {
        final handle = CreateFile(
          arena.pcwstr(source.path),
          FILE_WRITE_ATTRIBUTES,
          FILE_SHARE_READ,
          null,
          OPEN_EXISTING,
          FILE_ATTRIBUTE_NORMAL,
          null,
        ).value;
        expect(handle.isValid, isTrue);
        arena.using(handle, CloseHandle);
        expect(
          SetFileTime(
            handle,
            created.toFILETIME(allocator: arena),
            null,
            null,
          ).value,
          isTrue,
        );
      });
      await source.setLastModified(DateTime.utc(2021, 4, 5, 6, 7, 8, 123));
      final before = await source.stat();
      expect(before.changed.toUtc(), created);
      final path = await moveVideoFile(source.path, folder.path);
      expect(path, videoMovePath(source.path, folder.path));
      expect(await source.exists(), isFalse);
      expect(await File(path).readAsString(), 'recording');
      final moved = await File(path).stat();
      expect(moved.changed, before.changed);
      expect(moved.modified, before.modified);

      final restored = await moveVideoFile(path, root.path);
      expect(restored, source.absolute.uri.toFilePath());
      final afterUndo = await source.stat();
      expect(afterUndo.changed, before.changed);
      expect(afterUndo.modified, before.modified);
    }

    test('move and undo preserve creation and modification times', () async {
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
      'preserves timestamps across volumes and respects an existing destination',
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
