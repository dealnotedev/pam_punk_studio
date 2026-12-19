part of 'caption_store.dart';

/// Stable across explicit moves. The catalog lookup still uses the exact source
/// version so replacing the recording cannot silently inherit its edits.
final class CaptionProject {
  CaptionProject({
    required List<Caption> layers,
    String? projectId,
    this.start = Duration.zero,
    this.end,
    this.crop,
    this.sourceMuted = false,
  }) : layers = List.unmodifiable(layers),
       projectId = projectId ?? _newId();

  final String projectId;
  final List<Caption> layers;
  final Duration start;

  /// A null end follows the end of the source recording.
  final Duration? end;
  final VideoCrop? crop;
  final bool sourceMuted;

  bool fits(VideoInfo video) {
    final last = end ?? video.duration;
    final span = last - start;
    final size = video.frameSize;
    late final timelineDuration =
        video.duration -
        span +
        TimeMap(layers: layers, start: start, end: last).duration;
    return !start.isNegative &&
        last <= video.duration &&
        last > start &&
        (span >= const Duration(milliseconds: 100) || span == video.duration) &&
        (size == null || crop?.sourceSize(size).width != 0) &&
        layers.every(
          (layer) =>
              layer.start >= Duration.zero &&
              layer.end > layer.start &&
              layer.end <=
                  (layer.outputTime ? timelineDuration : video.duration),
        );
  }

  _Row _header(ClipFileKey key, int updated) => {
    'project_id': projectId,
    ..._sourceFields(key),
    'start_us': start.inMicroseconds,
    'end_us': end?.inMicroseconds,
    'crop_ratio': crop?.aspectRatioLabel,
    'crop_x': crop?.x,
    'crop_y': crop?.y,
    'source_muted': sourceMuted ? 1 : 0,
    'updated_at_us': updated,
  };

  factory CaptionProject._fromRows(_Row header, List<_Row> rows) {
    if (header
        case {
          'project_id': String id,
          'start_us': int start,
          'end_us': int? end,
          'source_muted': int muted,
          'updated_at_us': int _,
        }
        when id.trim().isNotEmpty &&
            (muted == 0 || muted == 1) &&
            start >= 0 &&
            (end == null || end > start)) {
      return CaptionProject(
        projectId: id,
        start: Duration(microseconds: start),
        end: end == null ? null : Duration(microseconds: end),
        crop: _crop(header),
        sourceMuted: muted == 1,
        layers: _decodeLayers(rows),
      );
    }
    throw const FormatException('Invalid project header');
  }
}

String _newId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
}

typedef _Row = Map<String, Object?>;

_Row _sourceFields(ClipFileKey key) => {
  'path_key': key.pathKey,
  'size_bytes': key.sizeBytes,
  'modified_at_us': key.modifiedAtUs,
};

VideoCrop? _crop(_Row row) {
  if (row case {'crop_ratio': null, 'crop_x': null, 'crop_y': null}) {
    return null;
  }
  if (row case {'crop_ratio': String ratio, 'crop_x': num x, 'crop_y': num y}
      when x >= 0 && x <= 1 && y >= 0 && y <= 1) {
    for (final crop in [VideoCrop.vertical, VideoCrop.wide, VideoCrop.square]) {
      if (crop.aspectRatioLabel == ratio) {
        return crop.positioned(x.toDouble(), y.toDouble());
      }
    }
  }
  throw const FormatException('Invalid crop');
}

List<Caption> _decodeLayers(List<_Row> records) {
  final groups = <int, String>{};
  final layers = <Caption>[];
  for (final (index, record) in records.indexed) {
    final layer = decodeLayer(record, index);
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
  return Caption.ordered(layers);
}
