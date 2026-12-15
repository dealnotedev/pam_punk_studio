import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  const ClipFileKey key = (pathKey: 'clip.mp4', sizeBytes: 4, modifiedAtUs: 7);
  const ClipFileKey moved = (
    pathKey: 'renamed.mp4',
    sizeBytes: 4,
    modifiedAtUs: 7,
  );
  const video = VideoInfo(
    path: 'clip.mp4',
    duration: Duration(seconds: 5),
    averageFrameRate: 50,
    hasAudio: false,
  );
  const layer = Caption(
    id: 1,
    text: 'Moment',
    start: Duration(seconds: 1),
    end: Duration(seconds: 2),
  );
  late Directory folder;
  late CaptionStore store;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('pam-projects-');
    addTearDown(() => folder.delete(recursive: true));
    store = CaptionStore(directory: folder);
  });

  test('an older editor cannot overwrite a future project', () async {
    await store.write(key, [layer]);
    final file = await folder.list().single as File;
    final future = jsonEncode({'version': 99, 'layers': []});
    await file.writeAsString(future);
    await expectLater(store.write(key, []), throwsFormatException);
    final newer = throwsA(isA<NewerProjectException>());
    await expectLater(store.recover(key, video), newer);
    await expectLater(store.startFresh(key), newer);
    expect(await file.readAsString(), future);
  });

  test(
    'unreadable JSON can be reviewed from the last complete backup',
    () async {
      await store.write(key, [layer]);
      await store.write(key, [layer.copyWith(text: 'Newer edit')]);
      final file = store.projectFile(key);
      await file.writeAsString('{"version":6,');
      final preview = await store.recover(key, video);
      expect(preview.fromBackup, isTrue);
      expect(preview.project.layers, [layer]);
      expect(await file.readAsString(), '{"version":6,');
      await store.restore(key, preview);
      expect(await store.read(key), [layer]);
      await file.writeAsString('{"version":7,"layers":[]}');
      await expectLater(
        store.recover(key, video),
        throwsA(isA<NewerProjectException>()),
      );
    },
  );

  test('starting fresh preserves a malformed original', () async {
    final file = store.projectFile(key);
    await file.writeAsBytes([0xff, 0xfe, 0x61]);
    await expectLater(store.recover(key, video), throwsFormatException);
    await store.startFresh(key);
    expect(await store.readProject(key), isNull);
    final backup = await folder.list().single as File;
    expect(await backup.readAsBytes(), [0xff, 0xfe, 0x61]);
    await store.write(key, [layer]);
    expect(await store.read(key), [layer]);
    expect(await backup.readAsBytes(), [0xff, 0xfe, 0x61]);
  });

  test(
    'starting fresh cannot discard a project fixed before confirmation',
    () async {
      await store.write(key, [layer]);
      await expectLater(
        store.startFresh(key, video: video),
        throwsA(isA<ProjectConflictException>()),
      );
      expect(await store.read(key), [layer]);
    },
  );

  test('a selection and off-center crop survive without layers', () async {
    expect(await store.readProject(key), isNull);
    final project = CaptionProject(
      start: const Duration(microseconds: 234567),
      end: const Duration(microseconds: 3456789),
      crop: VideoCrop.vertical.positioned(.25, .5),
      layers: const [],
    );
    await store.writeProject(key, project);
    final reopened = await CaptionStore(directory: folder).readProject(key);
    expect(reopened!.layers, isEmpty);
    expect(reopened.projectId, project.projectId);
    expect(reopened.start, project.start);
    expect(reopened.end, project.end);
    expect(reopened.crop, project.crop);
    expect(
      await store.read((pathKey: key.pathKey, sizeBytes: 4, modifiedAtUs: 77)),
      isEmpty,
    );
  });

  test('a user-chosen recovery folder keeps separate usable copies', () async {
    await store.write(key, [layer]);
    final draft = CaptionProject(layers: [layer.copyWith(text: 'Draft')]);
    final one = await store.saveCopy(key, draft, folder);
    final two = await store.saveCopy(key, draft, folder);
    expect(one.path, isNot(two.path));
    for (final file in [one, two]) {
      final copies = CaptionStore(directory: file.parent);
      final saved = await copies.readProject(key);
      expect(saved!.projectId, draft.projectId);
      expect(saved.layers.single.text, 'Draft');
    }
    expect(await store.read(key), [layer]);
  });

  test(
    'explicit recovery salvages independent records in a separate copy',
    () async {
      final reverse = layer.copyWith(
        id: 2,
        timing: const TimeEdit(kind: TimeKind.reverse),
      );
      final grouped = layer.copyWith(id: 3, groupId: 1, groupName: 'Text');
      final original = jsonEncode({
        'version': 5,
        'layers': [
          layer,
          layer.copyWith(text: 'Duplicate ID'),
          reverse,
          reverse.copyWith(id: 4, bypassed: true),
          grouped,
          grouped.copyWith(id: 5, groupName: 'Name collision'),
          {'invalid': true},
          layer.copyWith(id: 6, end: const Duration(milliseconds: 5020)),
          layer.copyWith(id: 7, end: const Duration(milliseconds: 5021)),
          layer.copyWith(
            id: 8,
            start: video.duration,
            end: const Duration(milliseconds: 5010),
          ),
        ],
      });
      final file = store.projectFile(key);
      await file.writeAsString(original);
      await expectLater(store.readProject(key), throwsFormatException);
      final recovery = await store.recover(key, video);
      expect(recovery.omitted, [2, 4, 6, 7, 9, 10]);
      expect(recovery.adjusted, [8]);
      expect(recovery.project.layers, [
        reverse,
        layer,
        grouped,
        layer.copyWith(id: 6, end: video.duration),
      ]);
      expect(
        await CaptionStore(directory: recovery.file.parent).read(key),
        recovery.project.layers,
      );
      expect(await file.readAsString(), original);
    },
  );

  test(
    'restoring verifies both files and backs up the original bytes',
    () async {
      final file = store.projectFile(key);
      final damaged = jsonEncode({
        'version': 1,
        'layers': [layer, null],
      });
      await file.writeAsString(damaged);
      final recovery = await store.recover(key, video);
      final copy = await recovery.file.readAsBytes();
      await recovery.file.writeAsString('{}');
      final conflict = throwsA(isA<ProjectConflictException>());
      await expectLater(store.restore(key, recovery), conflict);
      expect(await file.readAsString(), damaged);
      await recovery.file.writeAsBytes(copy);
      await file.writeAsString('changed');
      await expectLater(store.restore(key, recovery), conflict);
      expect(await file.readAsString(), 'changed');
      await file.writeAsString(damaged);
      await store.restore(key, recovery);
      expect(await store.read(key), [layer]);
      final backup = await folder
          .list()
          .where((f) => f.path.endsWith('.bak'))
          .single;
      expect(await (backup as File).readAsString(), damaged);
    },
  );

  test(
    'recovery reports invalid framing and refuses a foreign source',
    () async {
      final file = store.projectFile(key);
      await store.writeProject(
        key,
        CaptionProject(
          layers: [layer],
          start: const Duration(seconds: 6),
          end: const Duration(seconds: 8),
          crop: VideoCrop.square,
        ),
      );
      final recovery = await store.recover(key, video);
      expect(recovery.framingReset, isTrue);
      expect(recovery.project.layers, [layer]);
      expect(recovery.project.start, Duration.zero);
      expect(recovery.project.end, isNull);
      expect(recovery.project.crop, isNull);
      final foreign = jsonDecode(await file.readAsString());
      foreign['source']['modifiedAtUs'] = 8;
      await file.writeAsString(jsonEncode(foreign));
      await expectLater(store.recover(key, video), throwsFormatException);
    },
  );

  test(
    'explicit relink keeps the original until the catalog commits',
    () async {
      final project = CaptionProject(layers: [layer], crop: VideoCrop.wide);
      await store.writeProject(key, project);
      final source = await store.projectFile(key).readAsBytes();
      var calls = 0;
      await store.relink(key, moved, () async {
        calls++;
        expect(await store.projectFile(key).readAsBytes(), source);
        expect((await store.readProject(moved))!.projectId, project.projectId);
      });
      expect(calls, 1);
      expect(await store.readProject(key), isNull);
      expect((await store.readProject(moved))!.crop, project.crop);
      final backup = await folder
          .list()
          .where((f) => f.path.endsWith('.relinked.bak'))
          .single;
      expect(await (backup as File).readAsBytes(), source);
      await store.relink(moved, key, () async {});
      expect((await store.readProject(key))!.projectId, project.projectId);
    },
  );

  test('an incompatible replacement cannot strand the original edit', () async {
    await store.write(key, [layer]);
    const short = VideoInfo(
      path: 'renamed.mp4',
      duration: Duration(seconds: 1),
      hasAudio: false,
    );
    var calls = 0;
    await expectLater(
      store.relink(key, moved, () async {
        calls++;
      }, video: short),
      throwsFormatException,
    );
    expect(calls, 0);
    expect(await store.read(key), [layer]);
    expect(await store.readProject(moved), isNull);
  });

  test('a failed catalog update rolls back only our staged binding', () async {
    await store.write(key, [layer]);
    final source = await store.projectFile(key).readAsBytes();
    await expectLater(
      store.relink(key, moved, () async => throw StateError('Catalog changed')),
      throwsStateError,
    );
    expect(await store.readProject(moved), isNull);
    expect(await store.projectFile(key).readAsBytes(), source);
    await expectLater(
      store.relink(key, moved, () async {
        await store.projectFile(moved).writeAsString('Concurrent change');
        throw StateError('Catalog changed');
      }),
      throwsStateError,
    );
    expect(await store.projectFile(moved).readAsString(), 'Concurrent change');
    expect(await store.projectFile(key).readAsBytes(), source);
  });

  test(
    'existing destination is protected even without rating or tags',
    () async {
      await store.write(moved, [layer]);
      final destination = await store.projectFile(moved).readAsBytes();
      var calls = 0;
      Future<void> commit() async {
        calls++;
      }

      await store.relink(key, moved, commit);
      expect(calls, 1);
      await store.write(key, [layer.copyWith(text: 'Other')]);
      await expectLater(
        store.relink(key, moved, commit),
        throwsA(isA<ProjectConflictException>()),
      );
      expect(calls, 1);
      expect(await store.projectFile(moved).readAsBytes(), destination);
      expect((await store.read(key)).single.text, 'Other');
    },
  );

  for (var version = 1; version <= 5; version++) {
    test('v$version remains untouched until the first verified edit', () async {
      final file = store.projectFile(key);
      final original = jsonEncode({
        'version': version,
        'layers': [layer],
      });
      await file.writeAsString(original);
      final legacy = (await store.readProject(key))!;
      expect(legacy.start, Duration.zero);
      expect(legacy.end, isNull);
      expect(legacy.crop, isNull);
      expect(legacy.layers, [layer]);
      expect(await file.readAsString(), original);
      await store.write(key, [layer.copyWith(text: 'Updated')]);
      final migrated = (await store.readProject(key))!;
      expect(migrated.projectId, legacy.projectId);
      expect(migrated.layers.single.text, 'Updated');
      final first = await file.readAsString();
      expect(jsonDecode(first)['version'], 6);
      await store.write(key, []);
      expect(await File('${file.path}.legacy.bak').readAsString(), original);
      expect(await File('${file.path}.bak').readAsString(), first);
    });
  }
}
