import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// All media positions in the mixer are stereo sample frames on the recording
/// clock. Rounding absolute timestamps once keeps edits aligned across trims.
int audioFrame(Duration t) => (t.inMicroseconds * 48000 / 1000000).round();

/// Sample-accurate controls can cross an isolate boundary without the PCM.
typedef CueParameters = ({
  int first,
  int last,
  int offset,
  int fadeIn,
  int fadeOut,
  double gain,
  double duck,
  bool censor,
});

final class SoundCue {
  SoundCue({
    required this.samples,
    required Duration start,
    required Duration end,
    Duration offset = Duration.zero,
    Duration fadeIn = Duration.zero,
    Duration fadeOut = Duration.zero,
    this.gain = 1,
    this.duck = 0,
    this.censor = false,
  }) : first = audioFrame(start),
       offset = audioFrame(offset),
       last = censor && samples.length >= 2
           ? audioFrame(end)
           : math.min(
               audioFrame(end),
               audioFrame(start) + samples.length ~/ 2 - audioFrame(offset),
             ),
       // Trimming through the sustained tone removes its synthesized fades.
       fadeIn = math.max(
         audioFrame(fadeIn),
         censor && offset > Duration.zero ? _cutFade : 0,
       ),
       fadeOut = math.max(
         audioFrame(fadeOut),
         censor && audioFrame(end - start + offset) != samples.length ~/ 2
             ? _cutFade
             : 0,
       );

  static const _cutFade = 144; // 3 ms at 48 kHz.
  final Int16List samples;
  final int first, last, offset, fadeIn, fadeOut;
  final double gain, duck;
  final bool censor;

  CueParameters get parameters => (
    first: first,
    last: last,
    offset: offset,
    fadeIn: fadeIn,
    fadeOut: fadeOut,
    gain: gain,
    duck: duck,
    censor: censor,
  );

  SoundCue.fromParameters(this.samples, CueParameters p)
    : first = p.first,
      last = p.censor && samples.length >= 2
          ? p.last
          : math.min(p.last, p.first + samples.length ~/ 2 - p.offset),
      offset = p.offset,
      fadeIn = p.fadeIn,
      fadeOut = p.fadeOut,
      gain = p.gain,
      duck = p.duck,
      censor = p.censor;

  int _sampleIndex(int frame) {
    final position = frame - first + offset;
    if (!censor) return position * 2;
    final frames = samples.length ~/ 2;
    final middle = frames ~/ 2;
    if (last - first + offset <= frames || position < middle) {
      return position * 2;
    }
    // Sustain one steady 1 kHz cycle (48 frames) without replaying the
    // attack or the release. Absolute phase also works after a seek.
    final cycle = math.min(48, frames - middle);
    return (middle + (position - middle) % cycle) * 2;
  }

  double level(double at) {
    final attack = fadeIn > 0 ? math.min(1.0, (at - first) / fadeIn) : 1.0;
    final release = fadeOut > 0 ? math.min(1.0, (last - at) / fadeOut) : 1.0;
    return gain * attack * release;
  }
}

final class AudioInputs {
  const AudioInputs(this.inputs, this.mapping);
  final List<String> inputs;
  final List<String> mapping;
}

final class AudioMix {
  AudioMix(Iterable<SoundCue> cues, {this.sourceMuted = false})
    : cues = List.unmodifiable(
        cues
            .where(
              (cue) => cue.last > cue.first && cue.gain > 0 && cue.offset >= 0,
            )
            .toList()
          ..sort((a, b) => a.first.compareTo(b.first)),
      );

  final bool sourceMuted;
  final List<SoundCue> cues;
  static const _censorRamp = 240; // 5 ms at 48 kHz.
  bool overlaps(int from, int until, {bool includeDucking = false}) =>
      cues.any((c) {
        final edge = includeDucking && c.censor ? _censorRamp : 0;
        return c.first - edge < until && c.last + edge > from;
      });

  /// Simultaneous sounds share the deepest duck. Ordinary cues use a 12 ms
  /// attack and 80 ms release inside the cue. The beep covers its full span.
  double background(double frame) {
    if (sourceMuted) return 0;
    var amount = 0.0;
    for (final c in cues) {
      if (c.first > frame + _censorRamp) break;
      if (c.duck == 0 || c.last + _censorRamp <= frame) continue;
      if (c.censor) {
        // Fade outside the beep to cover the entire word, even on short trims.
        final distance = math.max(c.first - frame, frame - c.last);
        final gain = 1 - (distance / _censorRamp).clamp(0.0, 1.0);
        amount = math.max(amount, c.duck * gain);
        continue;
      }
      if (c.first > frame || c.last <= frame) continue;
      final attack = (frame - c.first) / 576;
      final release = (c.last - frame) / 3840;
      amount = math.max(
        amount,
        c.duck * math.min(1.0, math.min(attack, release)),
      );
    }
    return 1 - amount;
  }

  /// Shared by live playback and export. Sum in floating point before soft
  /// limiting the top 15% of the range so overlapping hits never wrap.
  void render(
    Int16List out,
    double start, {
    double rate = 1,
    double volume = 1,
  }) {
    final mixed = Float32List(out.length);
    final frames = out.length ~/ 2;
    for (final c in cues) {
      if (c.first >= start + frames * rate) break;
      if (c.last <= start) continue;
      final from = math.max(0, ((c.first - start) / rate).ceil());
      final until = math.min(frames, ((c.last - start) / rate).ceil());
      for (var i = from; i < until; i++) {
        final at = start + i * rate;
        final index = at.floor();
        final frac = at - index;
        final j = c._sampleIndex(index);
        final next = frac > 0 && index + 1 < c.last
            ? c._sampleIndex(index + 1)
            : j;
        final scale = c.level(at);
        for (var k = 0; k < 2; k++) {
          final a = c.samples[j + k];
          mixed[i * 2 + k] += (a + (c.samples[next + k] - a) * frac) * scale;
        }
      }
    }
    for (var i = 0; i < mixed.length; i++) {
      var value = mixed[i].toDouble();
      const knee = 27852.0;
      if (value.abs() > knee) {
        final over = value.abs() - knee;
        value = value.sign * (knee + over / (1 + over / (32767 - knee)));
      }
      out[i] = (value * volume).round().clamp(-32768, 32767);
    }
  }

  /// A single raw input covers every sound layer. Seek over silent gaps and
  /// let FFmpeg pad the tail. Temporary files live only for the encode job.
  Future<AudioInputs?> prepare({
    String? timedSource,
    bool padOriginal = false,
    required Directory work,
    required Duration start,
    required Duration end,
    required bool original,
    required int input,
    required void Function() checkCancelled,
  }) async {
    final from = audioFrame(start);
    final count = audioFrame(end - start);
    final until = from + count;
    final includeOriginal = original && !sourceMuted;
    if (!overlaps(from, until)) {
      if (!includeOriginal) return null;
      if (timedSource == null) {
        // An audio file has no picture timestamps to preserve leading silence
        // or the end of a cut that extends beyond the last audio packet.
        if (padOriginal) {
          return AudioInputs(const [], [
            '-map',
            '0:a:0',
            '-af',
            'atrim=start=0,aresample=48000:first_pts=0,apad=whole_len=$count',
          ]);
        }
        return const AudioInputs([], ['-map', '0:a:0', '-af', 'atrim=start=0']);
      }
      return _timedMapping(work, const [], '$timedSource[studio_audio]');
    }
    final pcm = await File.fromUri(work.uri.resolve('sounds.pcm'))
        .open(mode: FileMode.write);
    try {
      var next = from;
      const block = 8192;
      final buffer = Int16List(block * 2);
      for (final cue in cues) {
        if (cue.first >= until) break;
        if (cue.last <= next) continue;
        if (next < cue.first) {
          next = cue.first;
          await pcm.setPosition((next - from) * 4);
        }
        final stop = math.min(cue.last, until);
        while (next < stop) {
          checkCancelled();
          final n = math.min(block, stop - next);
          final samples = Int16List.sublistView(buffer, 0, n * 2);
          render(samples, next.toDouble());
          await pcm.writeFrom(Uint8List.sublistView(samples));
          next += n;
        }
      }
    } finally {
      await pcm.close();
    }
    final inputs = [
      '-f',
      's16le',
      '-ar',
      '48000',
      '-ac',
      '2',
      '-i',
      'sounds.pcm',
    ];
    const stereo =
        'aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo';
    final graph = StringBuffer(
      '[$input:a]$stereo,apad=whole_len=$count,atrim=end_sample=$count',
    );
    if (includeOriginal) {
      final source =
          timedSource ?? '[0:a:0]atrim=start=0,aresample=48000:first_pts=0';
      graph.write(
        '[fx];$source,$stereo,apad=whole_len=$count,atrim=end_sample=$count',
      );
      if (cues.any((c) => c.duck > 0 && c.first < until && c.last > from)) {
        // A 1 kHz control signal keeps the envelope independent of AAC block
        // boundaries and uses only four kilobytes per second of source audio.
        final control = await File.fromUri(work.uri.resolve('duck.f32'))
            .open(mode: FileMode.write);
        try {
          final length = (count / 48).ceil() + 48;
          final block = Float32List(4096);
          for (var at = 0; at < length; at += block.length) {
            checkCancelled();
            final size = math.min(block.length, length - at);
            for (var i = 0; i < size; i++) {
              block[i] = background(from + (at + i) * 48.0);
            }
            await control.writeFrom(Uint8List.sublistView(block, 0, size));
          }
        } finally {
          await control.close();
        }
        inputs.addAll([
          '-f',
          'f32le',
          '-ar',
          '1000',
          '-ac',
          '1',
          '-i',
          'duck.f32',
        ]);
        graph.write(
          '[bed];[${input + 1}:a]aresample=48000,pan=stereo|c0=c0|c1=c0,$stereo[env];[bed][env]amultiply',
        );
      }
      graph.write(
        '[background];[background][fx]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.97:level=false:latency=true',
      );
    }
    graph.write('[studio_audio]');
    if (includeOriginal && timedSource != null) {
      return _timedMapping(work, inputs, graph.toString());
    }
    return AudioInputs(inputs, [
      '-filter_complex',
      graph.toString(),
      '-map',
      '[studio_audio]',
    ]);
  }

  static Future<AudioInputs> _timedMapping(
    Directory work,
    List<String> inputs,
    String graph,
  ) async {
    await File.fromUri(work.uri.resolve('timing-audio.graph'))
        .writeAsString(graph);
    return AudioInputs(inputs, const [
      '-/filter_complex',
      'timing-audio.graph',
      '-map',
      '[studio_audio]',
    ]);
  }
}
