import 'dart:math' as math;

import '../app/preview_quality.dart';

typedef PreviewSize = ({int width, int height});

/// Fit the displayed source, including rotation, without upscaling. Retain
/// exact dimensions for native playback, even for odd-sized screen captures.
PreviewSize previewSize(PreviewSize source, int? longEdge) {
  final longest = math.max(source.width, source.height);
  final limit = (longEdge ?? 16384).clamp(2, 16384);
  final area = source.width * source.height;
  if (longest <= limit && area <= 64 << 20) return source;
  // Match the safety limits of the D3D11 and software output surfaces.
  final scale = math.min(limit / longest, math.sqrt((64 << 20) / area));
  int edge(int value) {
    final half = value * scale / 2;
    return math.max(2, (area > 64 << 20 ? half.floor() : half.round()) * 2);
  }

  return (width: edge(source.width), height: edge(source.height));
}

/// Frame data only. Codec surfaces, the shared display image and Flutter's
/// other resources have to fit alongside this cache on the same adapter.
int previewCacheBytes(int? available) {
  if (available == null) return 192 << 20;
  final mib = available >> 20;
  final budget = switch (mib) {
    >= 8192 => 1024,
    >= 4096 => 512,
    >= 2048 => 256,
    >= 1024 => 128,
    _ => 64,
  };
  return budget << 20;
}

class PreviewResolution {
  static const _steps = [960, 1280, 1920, 2560, 3840, 7680, 16384];
  int _ceiling = 0, _level = 0;
  int _slow = 0, _stable = 0;
  PreviewQuality _quality = PreviewQuality.auto;
  int? get longEdge =>
      _quality == PreviewQuality.auto ? _steps[_level] : _quality.longEdge;

  /// The physical player area includes the pixels outside a zoomed crop.
  void configure({
    required PreviewQuality quality,
    required double physicalEdge,
    required int sourceEdge,
    required int? available,
    required bool software,
    bool reset = false,
  }) {
    final previous = _ceiling;
    final cap = software
        ? 1280
        : switch (available) {
            null => 1920,
            < 512 << 20 => 960,
            < 1024 << 20 => 1280,
            < 2048 << 20 => 1920,
            < 4096 << 20 => 2560,
            _ => _steps.last,
          };
    final need = math.min(physicalEdge, math.min(cap, sourceEdge));
    _ceiling = _steps.indexWhere((s) => s >= need);
    if (reset || _quality != quality || _ceiling != previous) {
      _level = _ceiling;
      _stable = _slow = 0;
    }
    _quality = quality;
  }

  /// Samples cover about a second. Avoid toggling around a single stall.
  bool sample(bool overloaded) {
    if (_quality != PreviewQuality.auto) return false;
    if (overloaded) {
      _stable = 0;
      if (++_slow < 2 || _level == 0) return false;
      _level--;
    } else {
      _slow = 0;
      if (++_stable < 6 || _level >= _ceiling) return false;
      _level++;
    }
    _stable = _slow = 0;
    return true;
  }
}
