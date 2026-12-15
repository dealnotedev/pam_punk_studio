import 'dart:io';
import 'dart:typed_data';

import 'frame_grid.dart';

typedef EffectInterval = ({Duration start, Duration end});

/// Frame parameters for the bundled pamfx filter. Only active frames are
/// stored. This file is generated once per export and reused by every pass.
final class VideoEffects {
  const VideoEffects({
    required this.intervals,
    required this.sample,
    this.sampleTogether,
  });

  static const uniformCount = 24;
  static const _rowBytes = 4 + uniformCount * 4;

  final List<EffectInterval> intervals;
  final Float32List? Function(Duration position) sample;

  /// A stack may include several brief, disjoint effects on one output frame.
  /// Each one has its own phase. Ordinary effects keep the exact grid time.
  final Float32List? Function(
    Duration position,
    Map<EffectInterval, Duration> representatives,
  )?
  sampleTogether;

  bool overlaps(Duration start, Duration end) =>
      intervals.any((s) => s.end > s.start && s.end > start && s.start < end);

  Future<bool> prepare({
    required Directory work,
    required Duration start,
    required Duration end,
    required double frameRate,
    required void Function() checkCancelled,
  }) async {
    final grid = FrameGrid(start, end, frameRate);
    final spans = <FrameSpan>[];
    final brief = <int, Map<EffectInterval, Duration>>{};
    for (final interval in intervals) {
      final span = grid.span(interval.start, interval.end);
      if (span == null) continue;
      spans.add(span);
      if (span.representative case final time?) {
        (brief[span.first] ??= {})[interval] = time;
      } else if (sampleTogether != null &&
          span.end == span.first + 1 &&
          grid.time(span.first) == interval.start) {
        // Some transitions begin with an identity transform. Make an
        // interior sample available when there is no second frame.
        final until = interval.end < end ? interval.end : end;
        (brief[span.first] ??= {})[interval] =
            interval.start + (until - interval.start) ~/ 2;
      }
    }
    if (spans.isEmpty) return false;
    spans.sort((a, b) => a.first.compareTo(b.first));
    final file = await File.fromUri(work.uri.resolve('effects.bin'))
        .open(mode: FileMode.write);
    var count = 0;
    try {
      final header = ByteData(16)
        ..setUint32(0, 0x50465831)
        ..setFloat64(8, frameRate, Endian.little);
      await file.writeFrom(header.buffer.asUint8List());
      final chunk = Uint8List(_rowBytes * 256);
      final data = ByteData.sublistView(chunk);
      var offset = 0;
      var next = 0;
      for (final span in spans) {
        if (next < span.first) next = span.first;
        for (; next < span.end; next++) {
          final times = brief[next];
          final p = times == null
              ? sample(grid.time(next))
              : sampleTogether?.call(grid.time(next), times) ??
                    sample(times.values.first);
          if (p == null) continue;
          data.setUint32(offset, next, Endian.little);
          for (var j = 0; j < uniformCount; j++) {
            data.setFloat32(offset + 4 + j * 4, p[j], Endian.little);
          }
          offset += _rowBytes;
          count++;
          if (offset == chunk.length) {
            await file.writeFrom(chunk);
            checkCancelled();
            offset = 0;
          }
        }
      }
      if (offset != 0) await file.writeFrom(chunk, 0, offset);
      header.setUint32(4, count, Endian.little);
      await file.setPosition(0);
      await file.writeFrom(header.buffer.asUint8List());
      checkCancelled();
      return count > 0;
    } finally {
      await file.close();
    }
  }
}
