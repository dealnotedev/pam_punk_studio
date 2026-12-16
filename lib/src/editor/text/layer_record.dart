import 'dart:convert';

import 'caption.dart';

String _kind(Caption layer) {
  if (layer.isSticker) return 'sticker';
  if (layer.isEffect) return 'effect';
  if (layer.isTime) return 'time';
  if (layer.isSound) return 'sound';
  return 'text';
}

Map<String, Object?> encodeLayer(
  String projectId,
  int position,
  Caption layer,
) {
  final params = layer.toJson()
    ..remove('id')
    ..remove('startUs')
    ..remove('endUs');
  return {
    'project_id': projectId,
    'layer_id': layer.id,
    'position': position,
    'kind': _kind(layer),
    'start_us': layer.start.inMicroseconds,
    'end_us': layer.end.inMicroseconds,
    'params_json': jsonEncode(params),
  };
}

Caption decodeLayer(Map<String, Object?> row, int expectedPosition) {
  if (row
      case {
        'layer_id': int id,
        'position': int position,
        'kind': String kind,
        'start_us': int start,
        'end_us': int end,
        'params_json': String json,
      }
      when position == expectedPosition) {
    final params = jsonDecode(json);
    if (params is! Map<String, dynamic> ||
        params.containsKey('id') ||
        params.containsKey('startUs') ||
        params.containsKey('endUs')) {
      throw const FormatException('Invalid layer parameters');
    }
    final layer = Caption.fromJson({
      ...params,
      'id': id,
      'startUs': start,
      'endUs': end,
    });
    if (_kind(layer) == kind) return layer;
  }
  throw const FormatException('Invalid layer record');
}
