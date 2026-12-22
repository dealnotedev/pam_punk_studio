import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'update_failure.dart';

const studioExecutable = 'pam_punk_studio.exe';
const updateWorkDirectory = '.pam-punk-update';

final _invalidWindowsCharacters = RegExp(r'[<>:"|?*\x00-\x1f]');
final _deviceName = RegExp(
  r'^(CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[0-9¹²³]|LPT[0-9¹²³]) *(?:\.|$)',
  caseSensitive: false,
);

bool _safePart(String part) =>
    part.isNotEmpty &&
    part != '.' &&
    part != '..' &&
    !part.endsWith('.') &&
    !part.endsWith(' ') &&
    !_invalidWindowsCharacters.hasMatch(part) &&
    !_deviceName.hasMatch(part);

bool isProtectedRoot(String name) => switch (name.toLowerCase()) {
  'updater' || 'highlights-thumbnails' => true,
  _ => false,
};

bool isReplaceableRoot(String name) =>
    _safePart(name) &&
    !name.contains('/') &&
    !name.contains(r'\') &&
    !isProtectedRoot(name) &&
    name.toLowerCase() != updateWorkDirectory;

String safePath(String root, String relative) {
  final parts = relative.replaceAll(r'\', '/').split('/');
  if (parts.any((part) => !_safePart(part))) {
    throw UpdateFailure(UpdateIssue.unsafePath, rejectedPath: relative);
  }
  final directory = p.absolute(root);
  final result = p.normalize(p.joinAll([directory, ...parts]));
  if (!p.isWithin(directory, result)) {
    throw UpdateFailure(UpdateIssue.unsafePath, rejectedPath: relative);
  }
  return result;
}

/// Refuses links and junctions anywhere in a tree the updater will move.
void rejectLinks(String path) {
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.link) {
    throw const UpdateFileFailure(UpdateIssue.linksUnsupported);
  }
  if (type == FileSystemEntityType.directory) {
    for (final child in Directory(path).listSync(followLinks: false)) {
      rejectLinks(child.path);
    }
  }
}

void ensureStudioExecutable(String directory) {
  final path = p.join(directory, studioExecutable);
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file ||
      File(path).lengthSync() == 0) {
    throw const UpdateFailure(UpdateIssue.missingRuntime);
  }
}

/// Stages the payload and returns its case-insensitive top-level names.
/// The two preserved folders are skipped even if supplied by the archive.
Set<String> extractPackage(String zipPath, String stage) {
  rejectLinks(stage);
  final staging = Directory(stage)..createSync(recursive: true);
  if (staging.listSync(followLinks: false).isNotEmpty) {
    throw const UpdateFailure(UpdateIssue.invalidPackage);
  }
  final input = InputFileStream(zipPath);
  try {
    final zip = ZipDirectory()..read(input);
    if (zip.numberOfThisDisk != 0 ||
        zip.diskWithTheStartOfTheCentralDirectory != 0 ||
        zip.totalCentralDirectoryEntries != zip.fileHeaders.length ||
        zip.centralDirectoryOffset + zip.centralDirectorySize >
            zip.filePosition) {
      throw const UpdateFailure(UpdateIssue.invalidPackage);
    }
    if (zip.fileHeaders.length > 30000) {
      throw const UpdateFailure(UpdateIssue.tooManyFiles);
    }

    final entries = <(String, bool, ZipFileHeader)>[];
    final names = <String>{};
    final roots = <String>{};
    var expandedSize = 0;
    for (final entry in zip.fileHeaders) {
      final path = entry.filename.replaceAll(r'\', '/');
      final directory = path.endsWith('/');
      final relative = directory ? path.substring(0, path.length - 1) : path;
      final target = safePath(stage, relative);
      final root = relative.split('/').first;
      if (!names.add(relative.toLowerCase())) {
        throw const UpdateFailure(UpdateIssue.invalidPackage);
      }
      if (isProtectedRoot(root)) continue;
      if (!isReplaceableRoot(root)) {
        throw UpdateFailure(UpdateIssue.unsafePath, rejectedPath: relative);
      }
      roots.add(root.toLowerCase());
      if (((entry.externalFileAttributes >> 16) & 0xf000) == 0xa000 ||
          (entry.externalFileAttributes & 0x400) != 0) {
        throw const UpdateFailure(UpdateIssue.linksUnsupported);
      }
      final file = entry.file!;
      if (file.filename.replaceAll(r'\', '/') != path ||
          (entry.generalPurposeBitFlag & 1) != 0 ||
          (file.flags & 1) != 0 ||
          entry.uncompressedSize < 0 ||
          entry.compressedSize < 0 ||
          entry.localHeaderOffset >= zip.centralDirectoryOffset ||
          entry.localHeaderOffset < 0 ||
          directory && entry.uncompressedSize != 0) {
        throw const UpdateFailure(UpdateIssue.invalidPackage);
      }
      final compression = switch (entry.compressionMethod) {
        ZipFile.zipCompressionStore => CompressionType.none,
        ZipFile.zipCompressionDeflate => CompressionType.deflate,
        ZipFile.zipCompressionBZip2 => CompressionType.bzip2,
        ZipFile.zipCompressionZstd => CompressionType.zstd,
        _ => null,
      };
      if (compression != file.compressionMethod) {
        throw const UpdateFailure(UpdateIssue.invalidPackage);
      }
      expandedSize += entry.uncompressedSize;
      if (expandedSize > 2 * 1024 * 1024 * 1024) {
        throw const UpdateFailure(UpdateIssue.packageTooLarge);
      }
      entries.add((target, directory, entry));
    }

    if (!roots.contains(studioExecutable)) {
      throw const UpdateFailure(UpdateIssue.missingRuntime);
    }
    for (final (target, directory, entry) in entries) {
      if (directory) {
        Directory(target).createSync(recursive: true);
        continue;
      }
      Directory(p.dirname(target)).createSync(recursive: true);
      File(target).createSync(exclusive: true);
      final output = _ArchiveOutput(target, entry.uncompressedSize);
      try {
        entry.file!.decompress(output);
        if (output.length != entry.uncompressedSize ||
            output.crc != entry.crc32) {
          throw const UpdateFailure(UpdateIssue.invalidPackage);
        }
      } finally {
        output.closeSync();
      }
    }
    ensureStudioExecutable(stage);
    return roots;
  } on ArchiveException {
    throw const UpdateFailure(UpdateIssue.invalidPackage);
  } on RangeError {
    throw const UpdateFailure(UpdateIssue.invalidPackage);
  } finally {
    input.closeSync();
  }
}

/// Enforces the per-entry size during decompression and checks its ZIP CRC.
final class _ArchiveOutput extends OutputFileStream {
  _ArchiveOutput(String target, this.limit)
    : super.withFileHandle(FileHandle(target, mode: FileAccess.write));

  final int limit;
  int crc = 0;

  @override
  void writeByte(int value) {
    _checkLength(1);
    crc = getCrc32Byte(crc ^ 0xffffffff, value) ^ 0xffffffff;
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    _checkLength(count);
    final data = count == bytes.length
        ? bytes
        : bytes is Uint8List
        ? Uint8List.sublistView(bytes, 0, count)
        : bytes.sublist(0, count);
    crc = getCrc32(data, crc);
    super.writeBytes(bytes, length: count);
  }

  void _checkLength(int requested) {
    if (requested > limit - length) {
      throw const UpdateFailure(UpdateIssue.invalidPackage);
    }
  }
}
