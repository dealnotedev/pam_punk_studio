import 'dart:io';

import 'package:flutter/foundation.dart';

import '../catalog/clip_file_check.dart';
import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../catalog/project_summary.dart';
import '../gallery/missing_clip_search.dart';
import '../media/video_engine.dart';
import 'text/caption_store.dart';

/// Apply matches to the same recording versions the user selected.
/// A file may have returned or changed while the picker was open.
final class MissingClipOperations {
  MissingClipOperations({
    required this.catalog,
    required this.projects,
    required this.hasUnsavedEdits,
    required this.isCancelled,
  });

  final ClipRatingStore catalog;
  final CaptionStore projects;
  final bool Function(ClipFileKey) hasUnsavedEdits;
  final bool Function() isCancelled;

  Future<void> relink(CatalogClip clip, ClipRatingSource source) =>
      catalog.relink(
        clip,
        source,
        relinkProject: (txn) async {
          final hadProject = await projects.relink(
            txn,
            clip.key,
            source.fileKey,
            video: source.video,
          );
          if (await projects.identify(source.video) != source.fileKey) {
            throw FileSystemException(
              'Recording changed during relink',
              source.path,
            );
          }
          return hadProject;
        },
      );

  Future<Set<ClipFileKey>> relinkSelected(
    List<CatalogClip> clips,
    Map<ClipFileKey, MissingClipMatch> selected, {
    required Future<VideoInfo> Function(String path) probe,
  }) async {
    final files = ClipFileCheck();
    final relinked = <ClipFileKey>{};
    final destinations = <ClipFileKey>{};
    await catalog.batchNotifications(() async {
      for (final clip in clips) {
        if (isCancelled()) break;
        final match = selected[clip.key];
        if (match == null ||
            hasUnsavedEdits(clip.key) ||
            hasUnsavedEdits(match.key) ||
            !destinations.add(match.key)) {
          continue;
        }
        try {
          final original = await files.check(clip.path, clip.key);
          if (original.status != ClipFileStatus.absent) continue;
          final source = await ClipRatingSource.fromVideo(
            await probe(match.path),
          );
          if (isCancelled()) break;
          if (source.fileKey != match.key) continue;
          await relink(clip, source);
          relinked.add(clip.key);
        } catch (error) {
          // Each pair has its own transaction. Leave conflicts and unreadable
          // videos selected so the user can try another folder.
          debugPrint('Could not relink ${clip.path}: $error');
        }
      }
      if (relinked.isNotEmpty) await projects.refreshProjects();
    });
    return relinked;
  }

  Future<Set<ClipFileKey>> removeSelected(
    List<CatalogClip> clips,
    Map<ClipFileKey, ProjectSummary> expectedProjectUpdates,
  ) async {
    final files = ClipFileCheck();
    final verified = <CatalogClip>[];
    for (final clip in clips) {
      if (isCancelled()) return const {};
      if (hasUnsavedEdits(clip.key)) continue;
      final file = await files.check(clip.path, clip.key);
      if (file.status == ClipFileStatus.absent) verified.add(clip);
    }
    if (verified.isEmpty || isCancelled()) return const {};
    final removed = await catalog.removeClipsFromCatalog(
      verified,
      expectedProjectUpdates: expectedProjectUpdates,
    );
    await projects.refreshProjects(clips.singleOrNull?.key);
    return removed;
  }
}
