import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Splits each tile into four progressively smaller samples until it reveals
/// the original frame. Nearby tiles resolve in a loose wave.
final class EncodingMosaic {
  EncodingMosaic({required int seed, required double aspectRatio})
    : _columns = (16 * aspectRatio).round().clamp(1, 16),
      _rows = (16 / aspectRatio).round().clamp(1, 16) {
    final random = math.Random(seed);
    final phase = random.nextDouble() * 2 * math.pi;
    _delays = List.generate(_columns * _rows, (index) {
      final x = (index % _columns) / _columns;
      final y = (index ~/ _columns) / _rows;
      final wave = math.sin(x * 9 + y * 2.3 + phase);
      return .39 * random.nextDouble() + .18 * (1 - wave);
    });
  }

  final int _columns;
  final int _rows;
  late final List<double> _delays;

  // Each tile needs at most 8 x 8 samples. Reuse the buffers across paints.
  late final _transforms = Float32List(_delays.length * 8 * 8 * 4);
  late final _samples = Float32List(_transforms.length);
  final _pixel = Paint()
    ..filterQuality = FilterQuality.none
    ..isAntiAlias = false;

  void paint(
    Canvas canvas,
    Size size,
    Image frame,
    double progress, {
    required bool motion,
  }) {
    final source = Rect.fromLTWH(
      0,
      0,
      frame.width.toDouble(),
      frame.height.toDouble(),
    );
    canvas.drawImageRect(frame, source, Offset.zero & size, Paint());
    if (progress >= 1) return;

    // Treat the frame itself as an atlas of single pixels. A single batch
    // avoids reading pixels back from the GPU or creating intermediate images.
    final tileWidth = frame.width / _columns;
    final tileHeight = frame.height / _rows;
    var offset = 0;
    for (var i = 0; i < _delays.length; i++) {
      final level = ((progress - _delays[i]) * 16).floor();
      if (level >= 4) continue;
      final count = 1 << math.max(0, level);
      final side = 1 / count;
      for (var y = 0; y < count; y++) {
        final top = i ~/ _columns + y * side;
        final v = ((top + side / 2) * tileHeight).floorToDouble();
        for (var x = 0; x < count; x++) {
          final left = i % _columns + x * side;
          final u = ((left + side / 2) * tileWidth).floorToDouble();
          _samples[offset] = u;
          _samples[offset + 1] = v;
          _samples[offset + 2] = u + 1;
          _samples[offset + 3] = v + 1;
          _transforms[offset] = side;
          // The sine component at offset + 1 stays zero (no rotation).
          _transforms[offset + 2] = left;
          _transforms[offset + 3] = top;
          offset += 4;
        }
      }
    }
    if (offset == 0) return;
    canvas.save();
    canvas.scale(size.width / _columns, size.height / _rows);
    canvas.drawRawAtlas(
      frame,
      Float32List.sublistView(_transforms, 0, offset),
      Float32List.sublistView(_samples, 0, offset),
      null,
      null,
      null,
      _pixel,
    );
    canvas.restore();
  }
}
