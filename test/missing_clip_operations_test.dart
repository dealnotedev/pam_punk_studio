import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/missing_clip_operations.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search.dart';
import 'package:pam_punk_studio/src/gallery/missing_clips_controller.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  late Directory root;
  late ClipRatingStore catalog;
  late CaptionStore projects;
  late MissingClipOperations operations;
  late Set<ClipFileKey> dirty;
  late bool cancelled;
  const title = Caption(
    id: 1,
    text: 'Intro',
    start: Duration.zero,
    end: Duration(seconds: 1),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('studio-batch-');
    addTearDown(() => root.delete(recursive: true));
    catalog = ClipRatingStore(
      databasePath: File.fromUri(root.uri.resolve('catalog.sqlite')).path,
    );
    addTearDown(catalog.close);
    projects = CaptionStore(database: catalog.database);
    dirty = {};
    cancelled = false;
    operations = MissingClipOperations(
      catalog: catalog,
      projects: projects,
      hasUnsavedEdits: dirty.contains,
      isCancelled: () => cancelled,
    );
  });

  Future<VideoInfo> probe(String path) async => VideoInfo(
    path: path,
    duration: const Duration(seconds: 5),
    hasAudio: false,
  );

  Future<({CatalogClip clip, MissingClipMatch match})> move(
    String name, {
    bool annotated = true,
  }) async {
    final file = File.fromUri(root.uri.resolve('$name.mp4'));
    await file.writeAsBytes([1, 2, 3]);
    final source = await ClipRatingSource.fromVideo(await probe(file.path));
    if (annotated) {
      await catalog.toggleRating(source, 8);
      await catalog.saveTags(source, ['Favorites']);
    }
    await projects.writeProject(
      source.fileKey,
      CaptionProject(layers: [title]),
    );
    final clip = annotated
        ? catalog.annotatedClips.value.singleWhere(
            (c) => c.key == source.fileKey,
          )
        : projects.projectSources.value[source.fileKey]!;
    final folder = await Directory.fromUri(root.uri.resolve('$name/')).create();
    await file.rename(File.fromUri(folder.uri.resolve('$name.mp4')).path);
    final matches = await findMissingClipsInFolder(folder, [clip]);
    return (clip: clip, match: matches.automatic[clip.key]!);
  }

  test(
    'relinks matches and combines both catalogs while skipping changed files',
    () async {
      final first = await move('first');
      final bare = await move('project', annotated: false);
      final merged = await move('merged');
      final changed = await move('changed');
      final last = await move('last');
      final pairs = [first, bare, merged, changed, last];
      final existing = CaptionProject(layers: [title.copyWith(text: 'Other')]);
      final destination = await ClipRatingSource.fromVideo(
        await probe(merged.match.path),
      );
      await catalog.saveTags(destination, ['New', 'FAVORITES']);
      await catalog.toggleRating(destination, 9);
      await projects.writeProject(merged.match.key, existing);
      await File(changed.match.path).writeAsBytes([4, 5, 6, 7]);
      var annotationUpdates = 0;
      var historyUpdates = 0;
      catalog.annotatedClips.addListener(() => annotationUpdates++);
      catalog.viewedChanges.addListener(() => historyUpdates++);

      final result = await operations.relinkSelected(
        [for (final pair in pairs) pair.clip],
        {for (final pair in pairs) pair.clip.key: pair.match},
        probe: probe,
      );
      expect(result, {
        first.clip.key,
        bare.clip.key,
        merged.clip.key,
        last.clip.key,
      });
      expect(annotationUpdates, 1);
      expect(historyUpdates, 1);
      for (final pair in [first, last]) {
        expect(catalog.ratings.value[pair.match.key], 8);
        expect(catalog.tags.value[pair.match.key], ['Favorites']);
        expect(catalog.viewedChanges.value[pair.clip.key], isFalse);
        expect(catalog.viewedChanges.value[pair.match.key], isTrue);
      }
      for (final pair in [first, bare, last]) {
        expect(projects.projects.value.containsKey(pair.clip.key), isFalse);
        expect((await projects.readProject(pair.match.key))!.layers, [title]);
      }
      expect(
        (await projects.readProject(merged.match.key))!.projectId,
        existing.projectId,
      );
      expect(projects.projects.value[merged.match.key]!.projects, hasLength(2));
      expect(await projects.readProject(merged.clip.key), isNull);
      expect(catalog.ratings.value[merged.match.key], 9);
      expect(catalog.tags.value[merged.match.key], ['New', 'Favorites']);
      expect((await projects.readProject(changed.clip.key))!.layers, [title]);
      expect(catalog.ratings.value[changed.clip.key], 8);
    },
  );

  test('only the chosen copy receives the missing data and edits', () async {
    final pair = await move('copies');
    final backup = await Directory.fromUri(root.uri.resolve('backup/'))
        .create();
    final copy = await File(pair.match.path)
        .copy(File.fromUri(backup.uri.resolve('copies.mp4')).path);
    await copy.setLastModified(await File(pair.match.path).lastModified());
    final chosen = await ClipRatingSource.fromVideo(await probe(copy.path));
    final other = await ClipRatingSource.fromVideo(
      await probe(pair.match.path),
    );
    await catalog.saveTags(other, ['Other']);
    await catalog.saveTags(chosen, ['Backup']);
    await projects.writeProject(
      chosen.fileKey,
      CaptionProject(layers: const [], start: const Duration(seconds: 1)),
    );

    final matches = await findMissingClipsInFolder(root, [pair.clip]);
    expect(matches.automatic, isEmpty);
    final copies = matches.choices[pair.clip.key]!;
    expect(copies, hasLength(2));
    final summaries = await catalog.readProjects(
      copies.map((file) => file.key),
    );
    expect(summaries.keys, [chosen.fileKey]);
    expect(summaries[chosen.fileKey]!.hasLayers, isFalse);
    final selected = copies.singleWhere((file) => file.key == chosen.fileKey);
    expect(
      await operations.relinkSelected(
        [pair.clip],
        {pair.clip.key: selected},
        probe: probe,
      ),
      {pair.clip.key},
    );
    expect(catalog.tags.value[other.fileKey], ['Other']);
    expect(
      catalog.tags.value[chosen.fileKey],
      containsAll(['Favorites', 'Backup']),
    );
    expect(catalog.ratings.value[chosen.fileKey], 8);
    expect(projects.projects.value[chosen.fileKey]!.projects, hasLength(2));
    expect(await projects.readProject(other.fileKey), isNull);
  });

  test(
    'a folder scan removes only relinked clips from Missing clips',
    () async {
      final found = await move('found');
      final bare = await move('bare', annotated: false);
      final missing = await move('missing');
      await File(missing.match.path).delete();
      final scans = ChangeNotifier();
      addTearDown(scans.dispose);
      final controller = MissingClipsController(
        annotatedClips: catalog.annotatedClips,
        projectSources: projects.projectSources,
        scanUpdates: scans,
        clearRecycled: catalog.clearRecycled,
        backfillCreationTimes: catalog.backfillCreationTimes,
      );
      addTearDown(controller.dispose);
      final detected = Completer<void>();
      controller.addListener(() {
        if (!detected.isCompleted) detected.complete();
      });
      await detected.future.timeout(const Duration(seconds: 10));
      final clips = controller.value;
      expect(clips, hasLength(3));
      final matches = await findMissingClipsInFolder(root, clips);
      final relinked = await operations.relinkSelected(
        clips,
        matches.automatic,
        probe: probe,
      );
      expect(relinked, {found.clip.key, bare.clip.key});
      expect(controller.value.single.key, missing.clip.key);
    },
  );

  test('an open destination loads the latest edit and keeps its own undo history on a no-op', () async {
    final pair = await move('open');
    final previous = CaptionProject(layers: [title.copyWith(text: 'Previous')]);
    await projects.writeProject(pair.match.key, previous);
    await catalog.database.use(
      (db) => db.rawUpdate(
        'UPDATE projects SET updated_at_us = 1 WHERE project_id = ?',
        [previous.projectId],
      ),
    );
    final editor = CaptionController(store: projects);
    addTearDown(editor.dispose);
    final video = await probe(pair.match.path);
    await editor.open(video);
    expect(editor.layers.single.text, 'Previous');
    await operations.relink(pair.clip, await ClipRatingSource.fromVideo(video));
    await editor.reloadIfChanged();
    expect(editor.layers.single.text, 'Intro');
    editor.setSourceMuted(true);
    await editor.flush();
    await editor.reloadIfChanged();
    expect(editor.canUndo, isTrue);
    final saved = (await projects.readProject(pair.match.key))!;
    expect(saved.sourceMuted, isTrue);
    expect(saved.projectId, isNot(previous.projectId));
    expect(projects.projects.value[pair.match.key]!.projects, hasLength(2));
  });

  test(
    'deletion checks older projects too and removes every confirmed project',
    () async {
      final pair = await move('combined');
      final older = (await projects.readProject(pair.clip.key))!;
      await projects.writeProject(
        pair.match.key,
        CaptionProject(layers: [title]),
      );
      await operations.relink(
        pair.clip,
        await ClipRatingSource.fromVideo(await probe(pair.match.path)),
      );
      await projects.refreshProjects();
      await File(pair.match.path).delete();
      final combined = catalog.annotatedClips.value.single;
      final clips = [combined];
      final before = await catalog.projectUpdatesForRemoval(
        clips,
        displayedProjects: projects.projects.value,
      );
      expect(before.values.single.projects, hasLength(2));
      await catalog.database.use(
        (db) => db.rawUpdate(
          'UPDATE projects SET updated_at_us = 1 WHERE project_id = ?',
          [older.projectId],
        ),
      );
      expect(await operations.removeSelected(clips, before), isEmpty);
      final confirmed = await catalog.projectUpdatesForRemoval(
        clips,
        displayedProjects: projects.projects.value,
      );
      expect(await operations.removeSelected(clips, confirmed), {combined.key});
      final after = await catalog.loadSnapshot();
      expect(after.clips, isEmpty);
      expect(after.projects, isEmpty);
      expect(await catalog.database.use((db) => db.query('layers')), isEmpty);
    },
  );

  test('stopping during a probe cannot relink the file', () async {
    final pair = await move('interrupted');
    final result = await operations.relinkSelected(
      [pair.clip],
      {pair.clip.key: pair.match},
      probe: (path) {
        cancelled = true;
        return probe(path);
      },
    );
    expect(result, isEmpty);
    expect(catalog.annotatedClips.value.single.key, pair.clip.key);
    expect(await projects.readProject(pair.match.key), isNull);
  });

  test(
    'deletion preserves layers added or changed in another window',
    () async {
      final edited = (await move('edited')).clip;
      final added = (await move('added')).clip;
      final displayed = Map.of(projects.projects.value)..remove(added.key);
      final otherWindow = CaptionStore(database: catalog.database);
      final previous = (await otherWindow.readProject(edited.key))!;
      final replacement = title.copyWith(text: 'Latest edit');
      await otherWindow.writeProject(
        edited.key,
        CaptionProject(projectId: previous.projectId, layers: [replacement]),
      );

      final clips = [edited, added];
      final revisions = await catalog.projectUpdatesForRemoval(
        clips,
        displayedProjects: displayed,
      );
      expect(await operations.removeSelected(clips, revisions), isEmpty);
      expect((await projects.readProject(edited.key))!.layers, [replacement]);
      expect((await projects.readProject(added.key))!.layers, [title]);
    },
  );

  test('deletion skips restored files and clips with unsaved edits', () async {
    final restored = await move('restored');
    final pending = await move('pending');
    final removed = await move('gone', annotated: false);
    final clips = [restored.clip, pending.clip, removed.clip];
    final revisions = await catalog.projectUpdatesForRemoval(
      clips,
      displayedProjects: projects.projects.value,
    );
    await File(restored.match.path).rename(restored.clip.path);
    dirty.add(pending.clip.key);
    expect(await operations.removeSelected(clips, revisions), {
      removed.clip.key,
    });
    expect(
      projects.projects.value.keys,
      unorderedEquals([restored.clip.key, pending.clip.key]),
    );
    expect(await projects.readProject(removed.clip.key), isNull);
    expect(await File(restored.clip.path).readAsBytes(), [1, 2, 3]);
  });
}
