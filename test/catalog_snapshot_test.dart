import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/catalog_snapshot.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  late ClipRatingStore catalog;

  setUp(() async {
    final folder = await Directory.systemTemp.createTemp('pam-punk-snapshot-');
    addTearDown(() => folder.delete(recursive: true));
    catalog = ClipRatingStore(
      databasePath: File.fromUri(folder.uri.resolve('catalog.sqlite')).path,
    );
    addTearDown(catalog.close);
  });

  ClipRatingSource source(String name, {int size = 42}) => ClipRatingSource(
    video: VideoInfo(
      path: name,
      duration: const Duration(seconds: 5),
      hasAudio: false,
    ),
    sizeBytes: size,
    createdAt: DateTime.utc(2026, 1, 1),
    modifiedAt: DateTime.utc(2026, 1, 2),
  );

  Future<CatalogSnapshot> read() =>
      catalog.database.use((db) => db.transaction(CatalogSnapshot.read));

  test(
    'the tag dictionary preserves unused names and original casing',
    () async {
      final first = source('First.mp4');
      final second = source('Second.mp4');
      await catalog.saveTags(first, ['Focus', 'Old Tag']);
      await catalog.saveTags(second, ['FOCUS', 'Beta']);
      await catalog.saveTags(first, []);

      final snapshot = await read();
      expect(snapshot.tagNamesByKey, {
        'focus': 'Focus',
        'old tag': 'Old Tag',
        'beta': 'Beta',
      });
      expect(snapshot.clips[first.fileKey]!.tags, isEmpty);
      expect(snapshot.clips[second.fileKey]!.tags, ['Focus', 'Beta']);
      expect(snapshot.tagNamesByKey.clear, throwsUnsupportedError);
    },
  );

  test(
    'a snapshot keeps viewed versions, ordered tags and absence dates',
    () async {
      final original = source('Clip.mp4');
      final replacement = source('Clip.mp4', size: 99);
      await catalog.markViewed(original);
      await catalog.toggleRating(replacement, 7);
      await catalog.saveTags(replacement, ['Alpha', 'Beta']);
      await catalog.saveTags(replacement, ['Beta', 'Alpha']);
      await catalog.markRecycled(replacement.fileKey);
      await catalog.database.use(
        (db) => db.update(
          'clips',
          {'absent_since_us': 123456},
          where: 'size_bytes = ?',
          whereArgs: [original.sizeBytes],
        ),
      );

      final snapshot = await read();
      expect(snapshot.clips.keys, [original.fileKey, replacement.fileKey]);
      expect(snapshot.absentSinceUs, {original.fileKey: 123456});
      final annotated = snapshot.clips[replacement.fileKey]!;
      expect(annotated.rating, 7);
      expect(annotated.tags, ['Beta', 'Alpha']);
      expect(annotated.recycledAt, isNotNull);
      expect(snapshot.clips[original.fileKey]!.tags, isEmpty);
      expect(snapshot.projects, isEmpty);
      expect(snapshot.clips.clear, throwsUnsupportedError);
      expect(snapshot.absentSinceUs.clear, throwsUnsupportedError);
      expect(annotated.tags.clear, throwsUnsupportedError);

      await catalog.saveTags(replacement, ['Changed']);
      expect(snapshot.clips[replacement.fileKey]!.tags, ['Beta', 'Alpha']);
    },
  );

  test(
    'projects preserve paths and include versions without clips or layers',
    () async {
      final store = CaptionStore(database: catalog.database);
      final original = source('Game.mp4');
      final edited = original.fileKey;
      final projectOnly = source('Game.mp4', size: 70).fileKey;
      final trimOnly = source('Cut.mp4').fileKey;
      await catalog.toggleRating(original, 6);
      await catalog.saveTags(original, ['Demo']);
      await catalog.markRecycled(edited);
      const layer = Caption(
        id: 1,
        text: 'Title',
        start: Duration.zero,
        end: Duration(seconds: 1),
      );
      await store.writeProject(
        edited,
        CaptionProject(layers: [layer, layer.copyWith(id: 2, bypassed: true)]),
      );
      await store.writeProject(projectOnly, CaptionProject(layers: [layer]));
      await store.writeProject(
        trimOnly,
        CaptionProject(layers: const [], start: const Duration(seconds: 1)),
      );

      final snapshot = await read();
      expect(
        snapshot.projects.keys,
        unorderedEquals([edited, projectOnly, trimOnly]),
      );
      expect(snapshot.projects[edited]!.path, original.path);
      expect(snapshot.projects[edited]!.layerCount, 2);
      expect(snapshot.projects[edited], store.projects.value[edited]);
      expect(snapshot.projects[projectOnly]!.path, projectOnly.pathKey);
      expect(snapshot.projects[trimOnly]!.layerCount, 0);
      expect(snapshot.clips.keys, [edited]);
      expect(
        snapshot.projectSource(edited),
        store.projectSources.value[edited],
      );
      expect(
        snapshot.projectSource(projectOnly),
        store.projectSources.value[projectOnly],
      );
      expect(snapshot.projects.clear, throwsUnsupportedError);
    },
  );
}
