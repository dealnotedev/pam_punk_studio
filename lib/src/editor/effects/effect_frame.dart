import 'dart:math' as math;
import 'dart:typed_data';

import '../../media/video_effects.dart';
import '../text/caption.dart';
import 'effect_kind.dart';

/// A single inverse sampling transform and a color pass shared by the live
/// shader and the FFmpeg filter. No playback clock or random state is stored.
abstract final class EffectFrame {
  static double _ease(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  static Float32List? sample(
    Iterable<Caption> layers,
    Duration position,
    double aspect, {
    Map<EffectInterval, Duration>? representatives,
  }) {
    Float32List? values;
    double zoom = 1, focusX = .5, focusY = .5, angle = 0, dx = 0, dy = 0;
    double weight = 0;
    void focus(Caption layer, double amount) {
      if (amount <= 0) return;
      weight += amount;
      focusX += (layer.x - focusX) * amount / weight;
      focusY += (layer.y - focusY) * amount / weight;
      zoom += amount;
    }

    for (final layer in layers) {
      final kind = layer.effect;
      // Spin is invisible at t=0. Leave other effects (such as a flash
      // sharing the same interval) at their normal phase on a grid sample.
      final alternate = representatives?[(start: layer.start, end: layer.end)];
      final time = kind == EffectKind.spin || !layer.visibleAt(position)
          ? alternate ?? position
          : position;
      if (kind == null ||
          layer.bypassed ||
          layer.intensity <= 0 ||
          !layer.visibleAt(time)) {
        continue;
      }
      final p = values ??= Float32List(VideoEffects.uniformCount);
      final k = layer.intensity;
      final elapsed = (time - layer.start).inMicroseconds;
      final t = elapsed / (layer.end - layer.start).inMicroseconds;
      final seconds = elapsed / Duration.microsecondsPerSecond;
      final phase = seconds * 2 * math.pi;
      void add(int index, double v) => p[index] = math.min(1, p[index] + v);
      switch (kind) {
        case EffectKind.punchZoom:
          final attack = .25 + .75 * _ease(t / .13);
          focus(layer, k * 1.1 * attack * _ease((1 - t) / .46));
        case EffectKind.smoothZoom:
          focus(layer, k * (.025 + .9 * _ease(t)));
        case EffectKind.shake:
          final s = k * _ease((1 - t) * 4);
          dx +=
              .032 *
              s *
              (math.sin(phase * 11 + .4) + .44 * math.sin(phase * 17)) /
              aspect;
          dy += .024 * s * math.cos(phase * 9);
          angle += .022 * s * math.sin(phase * 7);
          zoom += .08 * s;
        case EffectKind.impact:
          final s = k * (1 - t) * (1 - t);
          focus(layer, .87 * s);
          dy += .065 * s * math.cos(phase * 9);
          angle += .042 * s * math.sin(phase * 7);
          add(19, .45 * k * _ease(1 - t * 6));
        case EffectKind.rgbSplit:
          p[12] += .025 * k / aspect;
        case EffectKind.digitalGlitch:
          add(10, k);
          p[12] += k * (.008 + .007 * math.sin(phase * 5)) / aspect;
          p[13] += (seconds * 15).floorToDouble();
        case EffectKind.vhs:
          add(11, k);
          p[12] += .006 * k / aspect;
          p[13] += phase * 1.25;
          add(15, .18 * k);
        case EffectKind.pixelate:
          p[9] = math.max(p[9], .003 + .095 * k * k);
        case EffectKind.whiteFlash:
          add(19, k * (1 - t) * (1 - t));
        case EffectKind.blackFlash:
          add(20, k * (1 - t) * (1 - t));
        case EffectKind.neonGlow:
          add(14, k);
        case EffectKind.blackAndWhite:
          add(15, k);
        case EffectKind.negative:
          add(16, k);
        case EffectKind.dramaticRed:
          add(17, k);
        case EffectKind.fisheye:
          p[6] = layer.x;
          p[7] = layer.y;
          p[8] = math.max(p[8], k * 1.85 / (aspect * aspect + 1));
        case EffectKind.spin:
          angle += 2 * math.pi * k * _ease(t);
        case EffectKind.screenFlip:
          add(21, k);
        case EffectKind.comicBook:
          add(18, k);
        case EffectKind.earthquake:
          final s = k * _ease((1 - t) * 3);
          dx += .052 * s * math.sin(phase * 3) / aspect;
          dy += .105 * s * (math.cos(phase * 5) + .2 * math.sin(phase * 13));
          angle += .09 * s * math.sin(phase * 2 + .3);
          zoom += .23 * s;
      }
    }
    if (values == null) return null;
    final p = values;
    // Map normalized output pixels back to source UVs. Correct rotation for
    // aspect ratio and leave the selected zoom target stationary.
    final c = math.cos(angle) / zoom;
    final s = math.sin(angle) / zoom;
    p[0] = c;
    p[1] = s / aspect;
    p[2] = -s * aspect;
    p[3] = c;
    p[4] = focusX - c * focusX - s / aspect * focusY + dx;
    p[5] = focusY + s * aspect * focusX - c * focusY + dy;
    return p;
  }

  static VideoEffects? track(List<Caption> layers, double aspect) {
    final effects = layers
        .where((l) => l.isEffect && !l.bypassed && l.intensity > 0)
        .toList();
    if (effects.isEmpty) return null;
    return VideoEffects(
      intervals: [for (final l in effects) (start: l.start, end: l.end)],
      sample: (position) => sample(effects, position, aspect),
      sampleTogether: (position, representatives) =>
          sample(effects, position, aspect, representatives: representatives),
    );
  }
}
