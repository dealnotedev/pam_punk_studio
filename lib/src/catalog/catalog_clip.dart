import 'clip_file_key.dart';

/// A saved project can predate the corresponding row in the clips table.
typedef CatalogClip = ({
  int? id,
  String path,
  ClipFileKey key,
  int? createdAtUs,
  int? rating,
  List<String> tags,
  DateTime? recycledAt,
});

ClipFileKey clipFileKeyFromRow(Map<String, Object?> row) => (
  pathKey: row['path_key'] as String,
  sizeBytes: row['size_bytes'] as int,
  modifiedAtUs: row['modified_at_us'] as int,
);

CatalogClip catalogClipFromRow(
  Map<String, Object?> row, {
  List<String> tags = const [],
}) {
  final recycledAtUs = row['recycled_at_us'] as int?;
  return (
    id: row['id'] as int?,
    path: row['path'] as String,
    key: clipFileKeyFromRow(row),
    createdAtUs: row['created_at_us'] as int?,
    rating: row['rating'] as int?,
    tags: tags,
    recycledAt: recycledAtUs == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(recycledAtUs, isUtc: true),
  );
}
