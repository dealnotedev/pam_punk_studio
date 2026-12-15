part of 'caption_store.dart';

/// Stable across explicit moves. The file lookup still uses the exact source
/// version so replacing the recording cannot silently inherit its edits.
final class CaptionProject {
  CaptionProject({
    required List<Caption> layers,
    String? projectId,
    this.start = Duration.zero,
    this.end,
    this.crop,
  }) : layers = List.unmodifiable(layers),
       projectId = projectId ?? _newId();

  final String projectId;
  final List<Caption> layers;
  final Duration start;

  /// A null end follows the end of the source recording.
  final Duration? end;
  final VideoCrop? crop;

  bool fits(VideoInfo video) =>
      framingFits(video) &&
      layers.every(
        (layer) =>
            layer.start >= Duration.zero &&
            layer.end > layer.start &&
            layer.end <= video.duration,
      );

  bool framingFits(VideoInfo video) {
    final last = end ?? video.duration;
    final span = last - start;
    final size = video.frameSize;
    return !start.isNegative &&
        last <= video.duration &&
        last > start &&
        (span >= const Duration(milliseconds: 100) || span == video.duration) &&
        (size == null || crop?.sourceSize(size).width != 0);
  }

  List<int> _encode(ClipFileKey key) {
    final bytes = utf8.encode(
      jsonEncode({
        'version': 6,
        'projectId': projectId,
        'source': {
          'pathKey': key.pathKey,
          'sizeBytes': key.sizeBytes,
          'modifiedAtUs': key.modifiedAtUs,
        },
        'startUs': start.inMicroseconds,
        'endUs': end?.inMicroseconds,
        'crop': crop == null
            ? null
            : {'ratio': crop!.aspectRatioLabel, 'x': crop!.x, 'y': crop!.y},
        'layers': layers,
      }),
    );
    _decode(key, _parse(bytes));
    return bytes;
  }
}

final class NewerProjectException extends FormatException {
  const NewerProjectException() : super('Saved by a newer version');
}

String _newId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
}

// Use the original lookup for versions 1–5 and keep their ID on migration.
String _binding(ClipFileKey key) {
  final identity = jsonEncode([key.pathKey, key.sizeBytes, key.modifiedAtUs]);
  return sha256.convert(utf8.encode(identity)).toString();
}

VideoCrop? _crop(Object? value) {
  if (value == null) return null;
  if (value case {'ratio': String ratio, 'x': num x, 'y': num y}
      when x >= 0 && x <= 1 && y >= 0 && y <= 1) {
    for (final crop in [VideoCrop.vertical, VideoCrop.wide, VideoCrop.square]) {
      if (crop.aspectRatioLabel == ratio) {
        return crop.positioned(x.toDouble(), y.toDouble());
      }
    }
  }
  throw const FormatException('Invalid crop');
}

Map<String, dynamic> _parse(List<int> bytes) {
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map<String, dynamic>) {
    throw const FormatException('Invalid project');
  }
  final version = data['version'];
  if (version is! int || version < 1) {
    throw const FormatException('Invalid project version');
  }
  if (version > 6) throw const NewerProjectException();
  return data;
}

final class _Salvage {
  _Salvage(this.video);
  final VideoInfo video;
  final omitted = <int>[];
  final adjusted = <int>[];
  bool framingReset = false;

  /// Allow a rounding difference of at most one nominal source frame.
  Caption fit(Caption layer) {
    if (layer.end <= video.duration) return layer;
    final fps = video.averageFrameRate;
    if (layer.start >= video.duration ||
        fps == null ||
        !fps.isFinite ||
        fps <= 0 ||
        (layer.end - video.duration).inMicroseconds >
            (Duration.microsecondsPerSecond / fps).round()) {
      throw const FormatException('Layer exceeds recording');
    }
    return layer.trimTo(layer.start, video.duration);
  }
}

CaptionProject _decode(
  ClipFileKey key,
  Map<String, dynamic> data, {
  _Salvage? salvage,
}) {
  final version = data['version'] as int;
  final records = data['layers'];
  if (records is! List) throw const FormatException('Missing layers');
  final ids = <int>{};
  final groups = <int, String>{};
  final layers = <Caption>[];
  for (final (index, record) in records.indexed) {
    try {
      if (record is! Map<String, dynamic>) {
        throw const FormatException('Invalid layer');
      }
      final source = Caption.fromJson(record);
      final layer = salvage?.fit(source) ?? source;
      if (ids.contains(layer.id)) {
        throw const FormatException('Duplicate layer');
      }
      if (version < _version(layer)) {
        throw const FormatException('Layer does not match project version');
      }
      if (salvage != null &&
          layer.isTime &&
          layers.any(
            (other) =>
                other.isTime &&
                layer.start < other.end &&
                layer.end > other.start,
          )) {
        throw const FormatException('Overlapping time edits');
      }
      if (layer.groupId case final group?) {
        final name = groups.putIfAbsent(group, () => layer.groupName!);
        if (name != layer.groupName) {
          throw const FormatException('Conflicting preset names');
        }
      }
      if (!identical(layer, source)) salvage!.adjusted.add(index + 1);
      ids.add(layer.id);
      layers.add(layer);
    } on FormatException {
      if (salvage == null) rethrow;
      salvage.omitted.add(index + 1);
    }
  }
  if (!Caption.validTimeTrack(layers)) {
    throw const FormatException('Invalid or overlapping time edits');
  }
  final ordered = Caption.ordered(layers);
  if (version < 6) {
    return CaptionProject(projectId: _binding(key), layers: ordered);
  }
  if (data
      case {
        'projectId': String id,
        'source': {
          'pathKey': String path,
          'sizeBytes': int size,
          'modifiedAtUs': int modified,
        },
      }
      when id.trim().isNotEmpty &&
          path == key.pathKey &&
          size == key.sizeBytes &&
          modified == key.modifiedAtUs) {
    try {
      if (data
          case {'startUs': int start, 'endUs': int? end, 'crop': final crop}
          when start >= 0 && (end == null || end > start)) {
        final project = CaptionProject(
          projectId: id,
          start: Duration(microseconds: start),
          end: end == null ? null : Duration(microseconds: end),
          crop: _crop(crop),
          layers: ordered,
        );
        if (salvage == null || project.framingFits(salvage.video)) {
          return project;
        }
      }
      throw const FormatException('Invalid project framing');
    } on FormatException {
      if (salvage == null) rethrow;
      salvage.framingReset = true;
      return CaptionProject(projectId: id, layers: ordered);
    }
  }
  throw const FormatException('Invalid project identity or source');
}

int _version(Caption layer) {
  if (layer.isTime) return 5;
  if (layer.isSound || layer.groupId != null) return 4;
  if (layer.isEffect) return 3;
  return layer.isSticker ? 2 : 1;
}
