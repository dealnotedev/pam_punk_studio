import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/catalog_snapshot.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const ClipFileKey key = (pathKey: 'clip.mp4', sizeBytes: 4, modifiedAtUs: 7);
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
  late ClipRatingStore catalog;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('pam-projects-');
    addTearDown(() => folder.delete(recursive: true));
    catalog = ClipRatingStore(
      databasePath: File.fromUri(folder.uri.resolve('catalog.sqlite')).path,
    );
    addTearDown(catalog.close);
    store = CaptionStore(database: catalog.database);
  });

  Future<CatalogSnapshot> snapshot() =>
      catalog.database.use((db) => db.transaction(CatalogSnapshot.read));

  test(
    'a gallery snapshot lists layered projects with their original sources',
    () async {
      const cutOnly = (pathKey: 'cut.mp4', sizeBytes: 5, modifiedAtUs: 7);
      final source = ClipRatingSource(
        video: video,
        sizeBytes: 4,
        modifiedAt: DateTime.utc(2026),
        createdAt: DateTime.utc(2025),
      );
      await catalog.saveTags(source, ['Favorite']);
      await catalog.markRecycled(source.fileKey);
      await store.writeProject(
        source.fileKey,
        CaptionProject(layers: [layer, layer.copyWith(id: 2, bypassed: true)]),
      );
      await store.writeProject(key, CaptionProject(layers: [layer]));
      await store.writeProject(
        cutOnly,
        CaptionProject(layers: const [], start: const Duration(seconds: 1)),
      );

      final initial = await snapshot();
      final reopened = CaptionStore(database: catalog.database);
      reopened.applySnapshot(initial);
      expect(
        reopened.projects.value.keys,
        unorderedEquals([source.fileKey, key]),
      );
      expect(reopened.projects.value, store.projects.value);
      expect(reopened.projectSources.value, store.projectSources.value);
      expect(reopened.projectSources.value[key]!.id, isNull);
      expect(
        reopened.projectSources.value[source.fileKey]!.recycledAt,
        isNotNull,
      );

      final saved = (await reopened.readProject(key))!;
      await reopened.writeProject(
        key,
        CaptionProject(projectId: saved.projectId, layers: const []),
      );
      expect(reopened.projects.value.keys, [source.fileKey]);
      expect(reopened.projectSources.value.keys, [source.fileKey]);
    },
  );

  test('Projects needs one added layer and includes hidden layers', () async {
    final single = CaptionProject(layers: [layer], crop: VideoCrop.vertical);
    await store.writeProject(key, single);
    expect(store.projects.value[key]?.layerCount, 1);

    final project = CaptionProject(
      projectId: single.projectId,
      layers: [
        layer,
        layer.copyWith(id: 2, text: 'Outro', bypassed: true),
      ],
    );
    await store.writeProject(key, project);
    final saved = store.projects.value[key]!;
    expect(saved.layerCount, 2);
    final reopened = CaptionStore(database: catalog.database);
    await reopened.refreshProjects();
    expect(reopened.projects.value[key], saved);
    await store.writeProject(key, single);
    expect(store.projects.value[key]?.layerCount, 1);
    await store.writeProject(
      key,
      CaptionProject(
        projectId: single.projectId,
        layers: [],
        crop: VideoCrop.vertical,
      ),
    );
    expect(store.projects.value, isEmpty);
  });

  test(
    'a restored recording keeps its project without ratings or tags',
    () async {
      final file = File.fromUri(folder.uri.resolve('restored.mp4'));
      await file.writeAsBytes([1, 2, 3]);
      final source = await ClipRatingSource.fromVideo(
        VideoInfo(path: file.path, duration: video.duration, hasAudio: false),
      );
      await catalog.markViewed(source);
      await store.writeProject(
        source.fileKey,
        CaptionProject(layers: [layer, layer.copyWith(id: 2)]),
      );
      final moved = await file.rename('${file.path}.old');
      await catalog.markRecycled(source.fileKey);
      await moved.rename(file.path);
      await store.refreshProjects();
      expect(store.projects.value[source.fileKey]?.path, file.path);
    },
  );

  test(
    'autosave uses the catalog and ignores standalone JSON projects',
    () async {
      final legacy = File.fromUri(folder.uri.resolve('old.json'));
      await legacy.writeAsString('{"version":6}');
      await store.writeProject(key, CaptionProject(layers: [layer]));
      final database = File.fromUri(folder.uri.resolve('catalog.sqlite'));
      expect(await database.exists(), isTrue);
      expect((await store.readProject(key))!.layers, [layer]);
      expect(await legacy.readAsString(), '{"version":6}');
      expect(
        await folder.list().where((f) => f.path.endsWith('.json')).length,
        1,
      );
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
    final path = await catalog.database.path;
    await catalog.close();
    final fresh = ClipRatingStore(databasePath: path);
    addTearDown(fresh.close);
    store = CaptionStore(database: fresh.database);
    final reopened = await store.readProject(key);
    expect(reopened!.layers, isEmpty);
    expect(reopened.projectId, project.projectId);
    expect(reopened.start, project.start);
    expect(reopened.end, project.end);
    expect(reopened.crop, project.crop);
    expect(
      await store.readProject((
        pathKey: key.pathKey,
        sizeBytes: 4,
        modifiedAtUs: 77,
      )),
      isNull,
    );
  });

  group('catalog relink', () {
    late ClipRatingSource destination;
    late CatalogClip original;

    ClipRatingSource source(String name, {int seconds = 5}) => ClipRatingSource(
      video: VideoInfo(
        path: name,
        duration: Duration(seconds: seconds),
        hasAudio: false,
      ),
      sizeBytes: 4,
      modifiedAt: DateTime.fromMicrosecondsSinceEpoch(7),
      createdAt: DateTime.utc(2026),
    );

    setUp(() async {
      final clip = source('clip.mp4');
      destination = source('renamed.mp4');
      await catalog.toggleRating(clip, 5);
      await catalog.saveTags(clip, ['Favorite']);
      original = catalog.annotatedClips.value.single;
    });

    Future<void> move() => catalog.relink(
      original,
      destination,
      relinkProject: (txn) => store.relink(
        txn,
        original.key,
        destination.fileKey,
        video: destination.video,
      ),
    );

    test(
      'moves trim, layers, rating and tags in a single transaction',
      () async {
        final project = CaptionProject(
          layers: [layer],
          crop: VideoCrop.wide,
          start: const Duration(microseconds: 111111),
        );
        await store.writeProject(original.key, project);
        await move();
        expect(await store.readProject(original.key), isNull);
        final saved = (await store.readProject(destination.fileKey))!;
        expect(saved.projectId, project.projectId);
        expect(saved.start, project.start);
        expect(saved.crop, project.crop);
        expect(saved.layers, [layer]);
        expect(catalog.ratings.value, {destination.fileKey: 5});
        expect((await catalog.readMetadata(destination)).tags, ['Favorite']);
      },
    );

    test('a stale catalog entry rolls back the project move', () async {
      await store.writeProject(original.key, CaptionProject(layers: [layer]));
      await catalog.markRecycled(original.key);
      await expectLater(move(), throwsStateError);
      expect(await store.readProject(destination.fileKey), isNull);
      expect((await store.readProject(original.key))!.layers, [layer]);
      expect(catalog.ratings.value, {original.key: 5});
    });

    test('relinks a project without a clip row to a viewed file', () async {
      final project = CaptionProject(layers: [layer]);
      await store.writeProject(key, project);
      original = store.projectSources.value[key]!;
      expect(original.id, isNull);
      await catalog.markViewed(destination);

      await move();
      await store.refreshProjects();
      expect(store.projects.value.keys, [destination.fileKey]);
      expect(await store.readProject(key), isNull);
      final saved = (await store.readProject(destination.fileKey))!;
      expect(saved.projectId, project.projectId);
      expect(saved.layers, [layer]);
      expect(await catalog.readViewed([destination.fileKey]), {
        destination.fileKey,
      });
      expect(catalog.annotatedClips.value.single.rating, 5);
    });

    test(
      'a missing project cannot be relinked twice from a stale card',
      () async {
        await store.writeProject(key, CaptionProject(layers: [layer]));
        original = store.projectSources.value[key]!;
        await move();
        destination = source('another.mp4');
        await expectLater(move(), throwsStateError);
        expect(await store.readProject(destination.fileKey), isNull);
      },
    );

    test('refuses an incompatible replacement', () async {
      await store.writeProject(original.key, CaptionProject(layers: [layer]));
      destination = source('short.mp4', seconds: 1);
      await expectLater(move(), throwsFormatException);
      expect((await store.readProject(original.key))!.layers, [layer]);
      expect(catalog.ratings.value, {original.key: 5});
    });

    test('the latest edit opens and an autosave only changes its own project', () async {
      final older = CaptionProject(layers: [layer], sourceMuted: true);
      final newer = CaptionProject(
        layers: [
          layer.copyWith(text: 'Other'),
          layer.copyWith(id: 2, text: 'Second'),
        ],
      );
      await store.writeProject(destination.fileKey, older);
      final otherWindow = CaptionStore(database: catalog.database);
      final otherEdit = (await otherWindow.readProject(destination.fileKey))!;
      await store.writeProject(original.key, newer);
      // Set explicit timestamps to cover the case where the moved edit wins.
      await catalog.database.use(
        (db) => db.rawUpdate(
          'UPDATE projects SET updated_at_us = ? WHERE project_id = ?',
          [DateTime.utc(2099).microsecondsSinceEpoch, newer.projectId],
        ),
      );
      final before = (await snapshot()).projects;
      await move();
      await store.refreshProjects();
      final saved = store.projects.value[destination.fileKey]!;
      expect(saved.projects, [
        before[original.key]!.projects.single,
        before[destination.fileKey]!.projects.single,
      ]);
      expect(saved.layerCount, 2);
      expect((await snapshot()).projects, store.projects.value);
      expect(await store.readProject(original.key), isNull);
      final separate = ClipRatingStore(
        databasePath: await catalog.database.path,
      );
      addTearDown(separate.close);
      final reopened = CaptionStore(database: separate.database);
      expect(
        (await reopened.readProject(destination.fileKey))!.projectId,
        newer.projectId,
      );
      expect(catalog.ratings.value, {destination.fileKey: 5});
      expect(
        await otherWindow.isLatest(destination.fileKey, older.projectId),
        isFalse,
      );

      // Saving the older, still-open edit must not overwrite its newer sibling.
      await otherWindow.writeProject(
        destination.fileKey,
        CaptionProject(
          projectId: otherEdit.projectId,
          layers: [layer.copyWith(text: 'Changed')],
        ),
      );
      final latest = (await reopened.readProject(destination.fileKey))!;
      expect(latest.projectId, older.projectId);
      expect(latest.layers.single.text, 'Changed');
      final after = (await snapshot()).projects[destination.fileKey]!;
      expect(after.projects, hasLength(2));
      expect(after.projects.last, saved.projects.first);
      expect(after.updatedAtUs, greaterThan(saved.updatedAtUs));
      expect(after.layerCount, 1);
    });

    test(
      'a newer trim-only edit opens without hiding a layered project',
      () async {
        final first = CaptionProject(layers: [layer]);
        final trim = CaptionProject(
          layers: const [],
          start: const Duration(seconds: 1),
        );
        await store.writeProject(original.key, first);
        await store.writeProject(destination.fileKey, trim);
        await catalog.database.use(
          (db) => db.rawUpdate(
            'UPDATE projects SET updated_at_us = 1 WHERE project_id = ?',
            [first.projectId],
          ),
        );
        await move();
        await store.refreshProjects();
        expect(
          (await store.readProject(destination.fileKey))!.projectId,
          trim.projectId,
        );
        final cards = store.projects.value;
        expect(cards.keys, [destination.fileKey]);
        expect(cards.values.single.hasLayers, isTrue);
        expect(cards.values.single.layerCount, 0);
        store.applySnapshot(await snapshot());
        expect(store.projects.value, cards);
        expect(store.projectSources.value.keys, [destination.fileKey]);
      },
    );

    test(
      'ties are deterministic and a second move carries all projects',
      () async {
        await store.writeProject(
          destination.fileKey,
          CaptionProject(projectId: 'b', layers: [layer]),
        );
        await store.writeProject(
          original.key,
          CaptionProject(
            projectId: 'a',
            layers: [layer, layer.copyWith(id: 2)],
          ),
        );
        await catalog.database.use(
          (db) => db.update('projects', {'updated_at_us': 42}),
        );
        await move();
        original = catalog.annotatedClips.value.single;
        destination = source('moved-again.mp4');
        await move();
        expect((await store.readProject(destination.fileKey))!.projectId, 'b');
        final saved = (await snapshot()).projects;
        expect(saved.keys, [destination.fileKey]);
        expect(saved.values.single.projects.map((p) => p.id), ['b', 'a']);
        expect(saved.values.single.layerCount, 1);
        expect(saved.values.single.updatedAtUs, 42);
      },
    );

    test(
      'an incompatible older project prevents a partial second move',
      () async {
        await store.writeProject(original.key, CaptionProject(layers: [layer]));
        await store.writeProject(
          destination.fileKey,
          CaptionProject(layers: const [], sourceMuted: true),
        );
        await move();
        original = catalog.annotatedClips.value.single;
        destination = source('short.mp4', seconds: 1);
        final previous = await snapshot();
        await expectLater(move(), throwsFormatException);
        final current = await snapshot();
        expect(current.projects, previous.projects);
        expect(current.projects[original.key]!.projects, hasLength(2));
        expect(current.clips[original.key]!.tags, ['Favorite']);
        expect(current.clips.containsKey(destination.fileKey), isFalse);
      },
    );

    test('resetting a damaged active project preserves its sibling', () async {
      final intact = CaptionProject(projectId: 'a', layers: [layer]);
      await store.writeProject(original.key, intact);
      await store.writeProject(
        destination.fileKey,
        CaptionProject(projectId: 'b', layers: [layer]),
      );
      await move();
      await catalog.database.use(
        (db) => db.update('projects', {'updated_at_us': 42}),
      );
      await catalog.database.use(
        (db) => db.update(
          'layers',
          {'params_json': 'broken'},
          where: 'project_id = ?',
          whereArgs: ['b'],
        ),
      );
      await expectLater(
        store.readProject(destination.fileKey),
        throwsFormatException,
      );
      await store.startFresh(destination.fileKey, video: destination.video);
      final remaining = (await store.readProject(destination.fileKey))!;
      expect(remaining.projectId, intact.projectId);
      expect(remaining.layers, [layer]);
      expect(store.projects.value[destination.fileKey]!.projects, hasLength(1));
    });
  });

  Future<void> damage(String sql) =>
      catalog.database.use((db) => db.execute(sql));

  test('time layers require common settings and store IDs and times only in columns', () async {
    final reverse = layer.copyWith(
      timing: const TimeEdit(kind: TimeKind.reverse),
    );
    await store.writeProject(key, CaptionProject(layers: [reverse]));
    final row = await catalog.database.use(
      (db) async => (await db.query('layers')).single,
    );
    expect(row['layer_id'], 1);
    expect(row['start_us'], 1000000);
    expect(row['end_us'], 2000000);
    final params =
        jsonDecode(row['params_json'] as String) as Map<String, dynamic>;
    expect(params.keys, containsAll(['x', 'font', 'opacity', 'timing']));
    for (final field in ['id', 'startUs', 'endUs']) {
      expect(params.containsKey(field), isFalse, reason: field);
    }
    expect((await store.readProject(key))!.layers, [reverse]);

    params.remove('font');
    await catalog.database.use(
      (db) => db.update('layers', {'params_json': jsonEncode(params)}),
    );
    await expectLater(store.readProject(key), throwsFormatException);
  });

  test('a failed layer replacement rolls back all rows and framing', () async {
    final other = layer.copyWith(id: 2, text: 'Other');
    final project = CaptionProject(layers: [layer, other]);
    await store.writeProject(key, project);
    await damage('''
      CREATE TRIGGER fail_second_layer BEFORE INSERT ON layers
      WHEN NEW.position = 1
        AND (SELECT count(*) FROM layers WHERE project_id = NEW.project_id) = 1
      BEGIN SELECT RAISE(ABORT, 'write failed'); END
    ''');
    final edit = CaptionProject(
      projectId: project.projectId,
      crop: VideoCrop.square,
      start: const Duration(milliseconds: 300),
      layers: [
        layer.copyWith(text: 'Edited'),
        other,
      ],
    );
    await expectLater(
      store.writeProject(key, edit),
      throwsA(isA<DatabaseException>()),
    );
    final saved = (await store.readProject(key))!;
    expect(saved.layers, [layer, other]);
    expect(saved.start, Duration.zero);
    expect(saved.crop, isNull);
    await damage('DROP TRIGGER fail_second_layer');
    await store.writeProject(key, edit);
    expect((await store.readProject(key))!.layers, edit.layers);
  });

  test(
    'replacing the layer list preserves order and only changes this project',
    () async {
      const another = (pathKey: 'other.mp4', sizeBytes: 4, modifiedAtUs: 7);
      final second = layer.copyWith(id: 2, text: 'Second');
      final third = layer.copyWith(id: 3, text: 'Third');
      final original = CaptionProject(layers: [layer, second]);
      await store.writeProject(key, original);
      await store.writeProject(another, CaptionProject(layers: [layer]));
      final edit = CaptionProject(
        projectId: original.projectId,
        layers: [third, second],
      );
      await store.writeProject(key, edit);
      expect((await store.readProject(key))!.layers, [third, second]);

      await store.writeProject(
        key,
        CaptionProject(
          projectId: original.projectId,
          layers: [],
          crop: VideoCrop.square,
        ),
      );
      final saved = (await store.readProject(key))!;
      expect(saved.layers, isEmpty);
      expect(saved.crop, VideoCrop.square);
      expect((await store.readProject(another))!.layers, [layer]);
    },
  );

  test('starting fresh deletes a damaged project and its layers', () async {
    final original = CaptionProject(layers: [layer, layer.copyWith(id: 2)]);
    await store.writeProject(key, original);
    await damage(
      "UPDATE layers SET params_json = 'malformed' WHERE layer_id = 2",
    );
    await expectLater(store.readProject(key), throwsFormatException);
    await store.startFresh(key, video: video);
    expect(await store.readProject(key), isNull);
    final dangling = await catalog.database.use(
      (db) => db.query(
        'layers',
        where: 'project_id = ?',
        whereArgs: [original.projectId],
      ),
    );
    expect(dangling, isEmpty);

    final fresh = CaptionProject(layers: [layer]);
    await store.writeProject(key, fresh);
    expect((await store.readProject(key))!.projectId, fresh.projectId);
  });

  test('starting fresh rechecks the project after confirmation', () async {
    await store.writeProject(key, CaptionProject(layers: [layer]));
    await damage('UPDATE projects SET start_us = -1');
    await expectLater(store.readProject(key), throwsFormatException);
    await damage('UPDATE projects SET start_us = 0');
    await expectLater(
      store.startFresh(key, video: video),
      throwsA(isA<ProjectConflictException>()),
    );
    expect((await store.readProject(key))!.layers, [layer]);
  });

  test(
    'starting fresh can clear a saved range outside the recording',
    () async {
      await store.writeProject(key, CaptionProject(layers: [layer]));
      await damage('UPDATE projects SET start_us = 6000000');
      expect((await store.readProject(key))!.fits(video), isFalse);
      await store.startFresh(key, video: video);
      expect(await store.readProject(key), isNull);
    },
  );

  test('checkReadable applies the reader rules before a project is saved', () {
    Duration ms(int value) => Duration(milliseconds: value);
    final reverse = layer.copyWith(
      timing: const TimeEdit(kind: TimeKind.reverse),
    );
    CaptionProject(
      start: ms(500),
      end: ms(4000),
      layers: [
        layer,
        reverse.copyWith(id: 2, start: ms(2000), end: ms(3000)),
      ],
    ).checkReadable(video);
    for (final (problem, project) in [
      (
        'negative start',
        CaptionProject(layers: [layer.copyWith(start: -ms(1))]),
      ),
      (
        'text too long',
        CaptionProject(
          layers: [layer.copyWith(text: 'x' * (Caption.maxLength + 1))],
        ),
      ),
      (
        'two names for one group',
        CaptionProject(
          layers: [
            layer.copyWith(groupId: 1, groupName: 'Intro'),
            layer.copyWith(id: 2, groupId: 1, groupName: 'Outro'),
          ],
        ),
      ),
      (
        'overlapping time edits',
        CaptionProject(
          layers: [
            reverse,
            reverse.copyWith(id: 2, start: ms(1500)),
          ],
        ),
      ),
      (
        'past the recording',
        CaptionProject(layers: [layer.copyWith(end: ms(6000))]),
      ),
      (
        'past the video',
        CaptionProject(
          layers: [layer.copyWith(end: ms(6000), outputTime: true)],
        ),
      ),
      (
        'too short a cut',
        CaptionProject(start: ms(1000), end: ms(1050), layers: []),
      ),
    ]) {
      expect(
        () => project.checkReadable(video),
        throwsFormatException,
        reason: problem,
      );
    }
  });

  test('overlapping time edits make the whole project unreadable', () async {
    final reverse = layer.copyWith(
      timing: const TimeEdit(kind: TimeKind.reverse),
    );
    final next = reverse.copyWith(
      id: 2,
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 3),
    );
    await store.writeProject(key, CaptionProject(layers: [reverse, next]));
    await damage('UPDATE layers SET start_us = 1500000 WHERE layer_id = 2');
    await expectLater(store.readProject(key), throwsFormatException);
  });

  test('inconsistent group names make the whole project unreadable', () async {
    final grouped = layer.copyWith(groupId: 1, groupName: 'Intro');
    await store.writeProject(
      key,
      CaptionProject(layers: [grouped, grouped.copyWith(id: 2)]),
    );
    await damage(
      "UPDATE layers SET params_json = replace(params_json, 'Intro', 'Other') WHERE layer_id = 2",
    );
    await expectLater(store.readProject(key), throwsFormatException);
  });

  test(
    'a different project cannot replace the same recording’s edits',
    () async {
      final original = CaptionProject(layers: [layer]);
      await store.writeProject(key, original);
      await expectLater(
        store.writeProject(key, CaptionProject(layers: [])),
        throwsA(isA<ProjectConflictException>()),
      );
      final saved = (await store.readProject(key))!;
      expect(saved.projectId, original.projectId);
      expect(saved.layers, [layer]);
    },
  );

  test(
    'a second editor cannot silently overwrite edits made after it opened',
    () async {
      final project = CaptionProject(layers: [layer]);
      await store.writeProject(key, project);
      final otherCatalog = ClipRatingStore(
        databasePath: await catalog.database.path,
      );
      addTearDown(otherCatalog.close);
      final other = CaptionStore(database: otherCatalog.database);
      final opened = (await other.readProject(key))!;
      final edited = layer.copyWith(text: 'First editor');
      await store.writeProject(
        key,
        CaptionProject(projectId: project.projectId, layers: [edited]),
      );
      // Seeing the latest card in the gallery does not reload the open edit.
      other.applySnapshot(await snapshot());
      await expectLater(
        other.writeProject(
          key,
          CaptionProject(
            projectId: opened.projectId,
            layers: [layer.copyWith(text: 'Second editor')],
          ),
        ),
        throwsA(isA<ProjectConflictException>()),
      );
      expect((await other.readProject(key))!.layers, [edited]);
    },
  );
}
