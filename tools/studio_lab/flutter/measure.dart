import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'scene.dart';

typedef _Timing = ({int record, int raster, int copy, int total});

Future<_Timing> _frame(
  Scene scene,
  Size size,
  DrawMode mode,
  int frame,
  int captions,
  int stickers,
) async {
  final timer = Stopwatch()..start();
  final picture = scene.record(size, mode, frame / 60, captions, stickers);
  final record = timer.elapsedMicroseconds;
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final rasterized = timer.elapsedMicroseconds;
  // Demand the pixels even if a backend defers raster work until readback.
  final bytes = await image.toByteData();
  final total = timer.elapsedMicroseconds;
  if (bytes?.lengthInBytes != image.height * image.width * 4) {
    throw StateError('Incomplete RGBA frame');
  }
  picture.dispose();
  image.dispose();
  return (
    record: record,
    raster: rasterized - record,
    copy: total - rasterized,
    total: total,
  );
}

Future<Uint8List> pixels(Picture picture, Size size) async {
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final bytes = await image.toByteData();
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

/// Compare premultiplied RGBA only over the union of covered pixels.
({double mae, double over16}) difference(
  Uint8List reference,
  Uint8List actual,
) {
  var covered = 0;
  var error = 0;
  var over16 = 0;
  for (var i = 0; i < reference.length; i += 4) {
    if (reference[i + 3] == 0 && actual[i + 3] == 0) continue;
    covered++;
    var max = 0;
    for (var j = i; j < i + 4; j++) {
      final delta = (reference[j] - actual[j]).abs();
      error += delta;
      max = math.max(max, delta);
    }
    if (max > 16) over16++;
  }
  return (mae: error / (covered * 4), over16: 100 * over16 / covered);
}

Future<void> measure(Scene scene, Directory output, int samples) async {
  const cases = [(0, 0), (1, 1), (1, 9), (10, 0), (1, 29)];
  final raw = StringBuffer(
    'width,height,captions,stickers,mode,frame,record_us,to_image_us,copy_us,total_us\n',
  );
  final summary = StringBuffer(
    'width,height,captions,stickers,mode,n,record_p50_us,to_image_p50_us,'
    'copy_p50_us,total_p50_us,total_p95_us,total_max_us\n',
  );
  final quality = StringBuffer(
    'width,height,mode,mae_rgba,pct_pixels_delta_gt16\n',
  );
  const mixed = bool.fromEnvironment('STUDIO_MIXED');
  for (final width in mixed ? [1080] : [720, 1080, 2160]) {
    final height = width * 16 ~/ 9;
    final size = Size(width.toDouble(), height.toDouble());
    for (final (captions, stickers) in cases) {
      final baseline = captions + stickers == 0;
      final modes = baseline
          ? [DrawMode.direct]
          : DrawMode.values.where((m) => mixed || m != DrawMode.mixed).toList();
      final timings = {for (final mode in modes) mode: <_Timing>[]};
      for (var frame = -8; frame < samples; frame++) {
        // Rotate which variant goes first. Each paints the same animation frames.
        for (var j = 0; j < modes.length; j++) {
          final mode = modes[(frame + j) % modes.length];
          final t = await _frame(scene, size, mode, frame, captions, stickers);
          if (frame < 0) continue;
          timings[mode]!.add(t);
          raw.writeln(
            '$width,$height,$captions,$stickers,${mode.name},$frame,'
            '${t.record},${t.raster},${t.copy},${t.total}',
          );
        }
      }
      for (final MapEntry(:key, :value) in timings.entries) {
        int percentile(int Function(_Timing) field, double p) {
          final sorted = value.map(field).toList()..sort();
          return sorted[(p * sorted.length).ceil() - 1];
        }

        summary.writeln(
          [
            width,
            height,
            captions,
            stickers,
            baseline ? 'empty' : key.name,
            samples,
            percentile((t) => t.record, .5),
            percentile((t) => t.raster, .5),
            percentile((t) => t.copy, .5),
            percentile((t) => t.total, .5),
            percentile((t) => t.total, .95),
            percentile((t) => t.total, 1),
          ].join(','),
        );
      }
    }
    Future<Uint8List> snapshot(DrawMode mode) =>
        pixels(scene.record(size, mode, .31, 1, 1), size);
    final reference = await snapshot(DrawMode.direct);
    for (final mode
        in DrawMode.values.skip(1).where((m) => mixed || m != DrawMode.mixed)) {
      final diff = difference(reference, await snapshot(mode));
      quality.writeln(
        '$width,$height,${mode.name},'
        '${diff.mae.toStringAsFixed(4)},${diff.over16.toStringAsFixed(4)}',
      );
    }
  }
  for (final (name, csv) in [
    ('frames', raw),
    ('summary', summary),
    ('quality', quality),
  ]) {
    final prefix = mixed ? 'mixed-' : '';
    await File('${output.path}/$prefix$name.csv').writeAsString(csv.toString());
  }
}
