import 'dart:io';
import 'dart:typed_data';

import 'frame_grid.dart';

/// Frame parameters for the bundled pamfx filter. Only active frames are
/// stored. This file is generated once per export and reused by every pass.
final class VideoEffects {
  const VideoEffects({required this.intervals, required this.sample});

  static const uniformCount = 24;
  static const _rowBytes = 4 + uniformCount * 4;

  final List<({Duration start, Duration end})> intervals;
  final Float32List? Function(Duration position) sample;

  Future<bool> prepare({
    required Directory work,
    required Duration start,
    required Duration end,
    required double frameRate,
    required void Function() checkCancelled,
  }) async {
    final grid = FrameGrid(start, end, frameRate);
    final spans =
        intervals.where((s) => s.end > start && s.start < end).toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    if (spans.isEmpty) return false;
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
        final from = grid.boundary(span.start);
        final until = grid.boundary(span.end);
        if (next < from) next = from;
        for (; next < until; next++) {
          final p = sample(grid.time(next));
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
