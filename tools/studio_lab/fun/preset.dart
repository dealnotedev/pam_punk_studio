import 'dart:math' as math;
import 'dart:typed_data';

import 'scene.dart';

// The action creates data. Editing or disabling a part leaves the rest intact.
typedef Camera = ({double peak, int rise, int fall});
typedef Sound = ({double gain, double duck});

class Cue {
  Cue(this.name, this.at, {this.hold = 0, this.camera, this.sound}) {
    RangeError.checkValueInInterval(at, 0, frames - 1);
    RangeError.checkValueInInterval(hold, 0, fps * 2);
    if (camera case final c?) {
      if (!(c.peak >= 1 && c.peak <= 2) || c.rise < 1 || c.fall < 1) {
        throw ArgumentError('Camera requires a 1–2× peak and positive ramps.');
      }
    }
    if (sound case final s?) {
      if (!(s.gain >= 0 && s.gain <= 1 && s.duck >= 0 && s.duck <= 1)) {
        throw ArgumentError('Audio levels must be between 0 and 1.');
      }
    }
  }

  final String name;
  final int at;
  final int hold;
  final Camera? camera;
  final Sound? sound;

  int get outputFrames => frames + hold;
  int get hitSample => at * stride;
  int get silence => hold * stride;

  // The preview clock can seek in either direction with no accumulated state.
  int sourceFrame(int out) {
    RangeError.checkValueInInterval(out, 0, outputFrames - 1);
    return out < at ? out : math.max(at, out - hold);
  }

  double zoom(int out) {
    final c = camera;
    if (c == null) return 1;
    final envelope = math
        .min((out - at + c.rise) / c.rise, (at + hold + c.fall - out) / c.fall)
        .clamp(0, 1);
    return 1 + (c.peak - 1) * envelope;
  }

  // Raw input has a 1/fps time base. Leave the anchor in place, then move
  // every later frame forward. fps fills that gap by repeating the anchor.
  String get video => filterFor(width, height);

  String filterFor(int w, int h) {
    final filters = <String>[
      if (hold > 0) "setpts='PTS+if(gt(N,$at),$hold,0)',fps=$fps",
    ];
    if (camera case final c?) {
      // In the two tested binaries scale's n differs by one. Derive the
      // frame from the local output PTS, including after an inserted hold.
      const index = 'round(t*$fps)';
      final envelope =
          'clip(min(($index-$at+${c.rise})/${c.rise},'
          '(${at + hold + c.fall}-$index)/${c.fall}),0,1)';
      // A multiple of four gives centered even crop offsets for YUV420.
      String step(int d) => 'round($d*${c.peak - 1}*$envelope/4)';
      // The tested full build kept an initial zero crop offset as the
      // scaled frames grew. Evaluate the same offsets explicitly each frame.
      filters.add(
        "scale=w='$w+4*${step(w)}':h='$h+4*${step(h)}':"
        "eval=frame:flags=bilinear,crop=$w:$h:"
        "x='2*${step(w)}':y='2*${step(h)}',setsar=1",
      );
    }
    return filters.isEmpty ? 'null' : filters.join(',');
  }

  // Reference mixer and compact runtime input. Audio resumes at the start
  // of the held source frame. Every output sample has an explicit mapping.
  Int16List mix(Int16List? bed, Int16List hit) {
    final pcm = Int16List(outputFrames * stride);
    final s = sound;
    for (var i = 0; i < pcm.length; i++) {
      final t = i - hitSample;
      final index = t < 0 ? i : i - silence;
      final base = bed == null || t >= 0 && t < silence ? 0 : bed[index];
      if (s == null) {
        pcm[i] = base;
        continue;
      }
      final envelope = math
          .max(-t / attack, (t - silence - sustain) / release)
          .clamp(0, 1);
      final gain = s.duck + (1 - s.duck) * envelope;
      final fx = t >= 0 && t < hit.length ? hit[t] * s.gain : 0;
      pcm[i] = (base * gain + fx).round().clamp(-32768, 32767);
    }
    return pcm;
  }

  static const attack = rate ~/ 25;
  static const sustain = rate ~/ 4;
  static const release = rate ~/ 8;

  // Alternative implementation. Input 1 is the bed and input 2 is the hit.
  String get nativeMix {
    const audio = '[1:a]';
    final graph = <String>[];
    var base = audio;
    if (silence > 0 && hitSample > 0) {
      graph.addAll([
        '${audio}asplit=2[pre][post]',
        '[pre]atrim=end_sample=$hitSample,asetpts=PTS-STARTPTS[first]',
        '[post]atrim=start_sample=$hitSample,asetpts=PTS-STARTPTS,'
            'adelay=${silence}S:all=1[last]',
        '[first][last]concat=n=2:v=0:a=1[insert]',
      ]);
      base = '[insert]';
    } else if (silence > 0) {
      graph.add('${audio}adelay=${silence}S:all=1[insert]');
      base = '[insert]';
    }
    if (sound case final s?) {
      final envelope =
          'clip(max(($hitSample-n)/$attack,'
          '(n-${hitSample + silence + sustain})/$release),0,1)';
      graph.addAll([
        "${base}aeval='val(0)*(${s.duck}+${1 - s.duck}*$envelope)'[duck]",
        '[2:a]volume=${s.gain},adelay=${hitSample}S:all=1[impact]',
        '[duck][impact]amix=inputs=2:duration=first:normalize=0[out]',
      ]);
    } else {
      graph.add('${base}anull[out]');
    }
    return graph.join(';');
  }
}

// "Hang time" is an edit of "Punch" with a longer hold and a softer hit.
final punch = Cue(
  'punch',
  beat,
  camera: (peak: 1.50, rise: 3, fall: 12),
  sound: (gain: 1.0, duck: 0.25),
);
final hang = Cue(
  'hang',
  beat,
  camera: (peak: 1.35, rise: 4, fall: 9),
  sound: (gain: 0.8, duck: 0.25),
  hold: fps ~/ 2,
);
