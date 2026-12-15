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
    if (version is! int || version < 1 || version > 3) {
      throw const FormatException('Unsupported layer project version');
    }
    final ids = <int>{};
    final effects = <Caption>[];
    final layers = <Caption>[];
    for (final item in project['layers'] as List) {
      final layer = Caption.fromJson(item as Map<String, dynamic>);
      if (!ids.add(layer.id)) {
        throw const FormatException('Duplicate layer');
      }
      if (layer.isEffect && version < 3 || layer.isSticker && version < 2) {
        throw const FormatException('Layer does not match project version');
      }
      (layer.isEffect ? effects : layers).add(layer);
    }
    return List.unmodifiable([...effects, ...layers]);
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
    // Older readers must not turn sticker or effect labels into visible text.
    final version = layers.any((layer) => layer.isEffect)
        ? 3
        : layers.any((layer) => layer.isSticker)
        ? 2
        : 1;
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
