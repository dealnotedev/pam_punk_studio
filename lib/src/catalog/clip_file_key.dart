import 'dart:io';

typedef ClipFileKey = ({String pathKey, int sizeBytes, int modifiedAtUs});

String absoluteClipPath(String path) =>
    File(path).absolute.uri.normalizePath().toFilePath();

String clipPathKey(String path) {
  final absolutePath = absoluteClipPath(path);
  return Platform.isWindows ? absolutePath.toLowerCase() : absolutePath;
}

/// Identifies the same file version in the gallery and the catalog.
ClipFileKey clipFileKey(String path, int sizeBytes, DateTime modifiedAt) => (
  pathKey: clipPathKey(path),
  sizeBytes: sizeBytes,
  modifiedAtUs: modifiedAt.microsecondsSinceEpoch,
);
