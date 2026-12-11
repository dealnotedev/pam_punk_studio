import 'dart:io';

typedef ClipFileKey = ({String pathKey, int sizeBytes, int modifiedAtUs});

String absoluteClipPath(String path) =>
    File(path).absolute.uri.normalizePath().toFilePath();

/// Identifies the same file version in the gallery and the catalog.
ClipFileKey clipFileKey(String path, int sizeBytes, DateTime modifiedAt) {
  final absolutePath = absoluteClipPath(path);
  return (
    pathKey: Platform.isWindows ? absolutePath.toLowerCase() : absolutePath,
    sizeBytes: sizeBytes,
    modifiedAtUs: modifiedAt.microsecondsSinceEpoch,
  );
}
