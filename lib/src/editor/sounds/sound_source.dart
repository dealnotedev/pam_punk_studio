import 'dart:math' as math;
import 'dart:typed_data';

/// A shared, read-only stereo buffer for auditioning, editing and export.
final class SoundSource {
  SoundSource({
    required this.id,
    required this.label,
    required this.category,
    required Int16List samples,
    this.imported = false,
  }) : samples = samples.asUnmodifiableView(),
       duration = Duration(
         microseconds: (samples.length * 1000000 / (sampleRate * channels))
             .round(),
       ),
       peaks = _waveform(samples);

  static const sampleRate = 48000;
  static const channels = 2;
  static const censorId = 'censor';
  static double defaultDuck(String id) => id == censorId ? 1 : .45;

  final String id;
  final String label;
  final String category;
  final bool imported;
  final Int16List samples;
  final Duration duration;
  final List<double> peaks;

  static List<double> _waveform(Int16List pcm) {
    if (pcm.isEmpty || pcm.length.isOdd) {
      throw ArgumentError('A sound must contain complete stereo frames.');
    }
    final frames = pcm.length ~/ channels;
    final count = math.min(frames, 128);
    var maximum = 1;
    final bins = List.generate(count, (i) {
      final end = (i + 1) * frames ~/ count;
      var peak = 0;
      for (var frame = i * frames ~/ count; frame < end; frame++) {
        peak = math.max(peak, pcm[frame * 2].abs());
        peak = math.max(peak, pcm[frame * 2 + 1].abs());
      }
      maximum = math.max(maximum, peak);
      return peak;
    });
    return List.unmodifiable(bins.map((peak) => peak / maximum));
  }
}
