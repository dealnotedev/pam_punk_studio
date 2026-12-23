import '../catalog/clip_file_check.dart';
import '../catalog/clip_rating_store.dart';

/// Checks the file versions recorded in the catalog, including paths outside
/// the gallery's current sources.
Future<
  ({
    List<CatalogClip> missing,
    List<CatalogClip> restored,
    Map<CatalogClip, int> creationTimes,
  })
>
checkMissingClipFiles(Iterable<CatalogClip> clips) async {
  final missing = <CatalogClip>[];
  final restored = <CatalogClip>[];
  final creationTimes = <CatalogClip, int>{};
  final files = ClipFileCheck();

  for (final clip in clips) {
    final result = await files.check(
      clip.path,
      clip.key,
      verifyAbsence: clip.recycledAt == null,
    );
    if (result.status == ClipFileStatus.present) {
      if (clip.id != null && clip.createdAtUs == null) {
        creationTimes[clip] = result.createdAtUs!;
      }
      if (clip.recycledAt != null) restored.add(clip);
    } else if (clip.recycledAt == null &&
        result.status == ClipFileStatus.absent) {
      missing.add(clip);
    }
  }
  return (missing: missing, restored: restored, creationTimes: creationTimes);
}
