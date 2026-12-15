import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../catalog/clip_file_key.dart';
import '../../catalog/clip_rating_store.dart';
import '../../media/video_engine.dart';
import 'caption.dart';

/// One local project per recording version, using the gallery's file identity.
class CaptionStore {
  CaptionStore({this.directory});

  final Directory? directory;

  Future<ClipFileKey> identify(VideoInfo video) async =>
      (await ClipRatingSource.fromVideo(video)).fileKey;

  Directory _folder() {
    if (directory case final folder?) return folder;
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) {
      throw const FileSystemException('Local application data unavailable');
    }
    return Directory.fromUri(
      Directory(local).absolute.uri.resolve('Pam%20Punk%20Studio/captions/'),
    );
  }

  File _file(ClipFileKey key) {
    final identity = jsonEncode([key.pathKey, key.sizeBytes, key.modifiedAtUs]);
    final name = sha256.convert(utf8.encode(identity));
    return File.fromUri(_folder().uri.resolve('$name.json'));
  }

  Future<List<Caption>> read(ClipFileKey key) async {
    final file = _file(key);
    final String json;
    try {
      json = await file.readAsString();
    } on PathNotFoundException {
      return const [];
    }
    final project = jsonDecode(json) as Map<String, dynamic>;
    final version = project['version'];
    if (version is! int || version < 1 || version > 5) {
      throw const FormatException('Unsupported layer project version');
    }
    final ids = <int>{};
    final groups = <int, String>{};
    final layers = <Caption>[];
    for (final item in project['layers'] as List) {
      final layer = Caption.fromJson(item as Map<String, dynamic>);
      if (!ids.add(layer.id)) {
        throw const FormatException('Duplicate layer');
      }
      if (version < _version(layer)) {
        throw const FormatException('Layer does not match project version');
      }
      if (layer.groupId case final group?) {
        final name = groups.putIfAbsent(group, () => layer.groupName!);
        if (name != layer.groupName) {
          throw const FormatException('Conflicting preset names');
        }
      }
      layers.add(layer);
    }
    if (!Caption.validTimeTrack(layers)) {
      throw const FormatException('Invalid or overlapping time edits');
    }
    return List.unmodifiable(Caption.ordered(layers));
  }

  // Keep older files readable and prevent older editors from turning a
  // layer name into visible text or silently discarding group membership.
  static int _version(Caption layer) {
    if (layer.isTime) return 5;
    if (layer.isSound || layer.groupId != null) return 4;
    if (layer.isEffect) return 3;
    return layer.isSticker ? 2 : 1;
  }

  Future<void> write(ClipFileKey key, List<Caption> layers) async {
    final file = _file(key);
    if (layers.isEmpty) {
      try {
        await file.delete();
      } on PathNotFoundException {
        // Removing the last unsaved layer leaves no file.
      }
      return;
    }
    final version = layers.map(_version).reduce((a, b) => a > b ? a : b);
    if (version == 5 && !Caption.validTimeTrack(layers)) {
      throw const FormatException('Invalid or overlapping time edits');
    }
    final json = jsonEncode({'version': version, 'layers': layers});
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.$pid.tmp');
    try {
      await temp.writeAsString(json, flush: true);
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
