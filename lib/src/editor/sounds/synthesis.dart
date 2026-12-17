part of 'sound_pack.dart';

const _rate = SoundSource.sampleRate;
const _tau = math.pi * 2;

enum _Wave { sine, bell, chip, brass }

// First two formants for deliberately cartoon-like vowel sounds.
enum _Vowel {
  ah(790, 1210),
  eh(540, 1860),
  oh(460, 830),
  oo(330, 720),
  ee(320, 2320),
  nasal(265, 1720);

  const _Vowel(this.low, this.high);
  final double low;
  final double high;
}

/// A state-variable bandpass for air, material resonance and vocal formants.
final class _Band {
  double _low = 0, _band = 0;

  double filter(double input, double frequency, double damping) {
    final step = _tau * frequency / _rate;
    _low += step * _band;
    _band += step * (input - _low - damping * _band);
    return _band;
  }
}

/// One cue. Times are seconds, frequencies are Hz and pan ranges from -1 to 1.
final class _Mix {
  _Mix(int ms, String id)
    : _bus = Float64List(ms * (_rate ~/ 1000) * 2),
      _seed = id.codeUnits.fold(1, (n, c) => (n * 31 + c) & 0xffffffff);

  final Float64List _bus;
  int _seed;

  double random() {
    _seed = (1664525 * _seed + 1013904223) & 0xffffffff;
    return _seed / 4294967296;
  }

  double _noise() => 2 * random() - 1;

  void _layer(
    double at,
    double duration,
    double gain,
    double Function(double t, double u) wave, {
    double pan = 0,
    double travel = 0,
    double decay = 0,
    double attack = .002,
    double release = .015,
  }) {
    final start = (at * _rate).round();
    final length = (duration * _rate).round();
    final n = math.min(length, _bus.length ~/ 2 - start);
    for (var i = 0; i < n; i++) {
      final t = i / _rate;
      final u = i / length;
      final env =
          math.min(1.0, t / attack) *
          math.min(1.0, (n - i) / (_rate * release)) *
          (decay == 0 ? 1.0 : math.exp(-decay * u));
      final amplitude = wave(t, u) * gain * env;
      final p = (pan + travel * u).clamp(-1.0, 1.0);
      final index = (i + start) * 2;
      _bus[index] += amplitude * (1 - .8 * p);
      _bus[index + 1] += amplitude * (1 + .8 * p);
    }
  }

  void tone(
    double at,
    double duration,
    double hz,
    double gain, {
    double? end,
    double bend = 0,
    double decay = 4,
    double pan = 0,
    double attack = .002,
    double release = .018,
    double vibrato = 0,
    double rate = 6,
    _Wave wave = _Wave.sine,
  }) {
    var phase = 0.0;
    _layer(
      at,
      duration,
      gain,
      (t, u) {
        final mix = bend == 0 ? u : 1 - math.exp(-bend * u);
        final pitch = hz + ((end ?? hz) - hz) * mix;
        phase += _tau * (pitch + vibrato * math.sin(_tau * rate * t)) / _rate;
        final body = math.sin(phase);
        return switch (wave) {
          _Wave.sine => body,
          _Wave.bell =>
            body + .34 * math.sin(phase * 2.71) + .17 * math.sin(phase * 4.18),
          _Wave.chip =>
            body + .32 * math.sin(phase * 3) + .19 * math.sin(phase * 5),
          _Wave.brass =>
            body +
                .7 * math.sin(phase * 2) +
                .53 * math.sin(phase * 3) +
                .29 * math.sin(phase * 4) +
                .19 * math.sin(phase * 6),
        };
      },
      decay: decay,
      pan: pan,
      attack: attack,
      release: release,
    );
  }

  void air(
    double at,
    double duration,
    double hz,
    double gain, {
    double? end,
    double damping = .6,
    double decay = 4,
    double pan = 0,
    double travel = 0,
    double attack = .001,
    double release = .018,
  }) {
    final band = _Band();
    _layer(
      at,
      duration,
      gain,
      (_, u) {
        final center = hz + ((end ?? hz) - hz) * u;
        return band.filter(_noise(), center, damping);
      },
      decay: decay,
      pan: pan,
      travel: travel,
      attack: attack,
      release: release,
    );
  }

  void voice(
    double at,
    double duration,
    double hz,
    double end,
    _Vowel from,
    _Vowel to,
    double gain, {
    double arch = 0,
    double pan = 0,
    double vibrato = 3,
    bool roundTrip = false,
  }) {
    final low = _Band(), high = _Band(), edge = _Band();
    var cycle = 0.0;
    _layer(
      at,
      duration,
      gain,
      (t, u) {
        final curve = math.sin(math.pi * u);
        final vowel = roundTrip ? curve : u;
        final pitch =
            hz +
            (end - hz) * u +
            arch * curve +
            vibrato * math.sin(_tau * 5.5 * t);
        cycle += pitch / _rate;
        if (cycle >= 1) cycle--;
        final pulse = math.exp(-cycle * 12) + .018 * _noise();
        final first = from.low + (to.low - from.low) * vowel;
        final second = from.high + (to.high - from.high) * vowel;
        return low.filter(pulse, first, .19) +
            .55 * high.filter(pulse, second, .11) +
            .16 * edge.filter(pulse, 2710, .15);
      },
      pan: pan,
      attack: duration * .1,
      release: duration * .25,
    );
  }

  void clap(double at, double gain, double pan) {
    final hz = 1100 + random() * 900;
    air(at, .075, hz, gain, damping: .35, decay: 6, pan: pan);
    air(at + .009, .11, hz * 1.8, gain * .4, decay: 5, pan: pan);
  }

  // Uneven puffs of air excite a resonance that tightens as the burst ends.
  void flutter(double at, double duration, double gain) {
    final body = _Band(), edge = _Band(), rasp = _Band();
    var cycle = 0.0, pitch = 51.0, jitter = 0.0, flow = 0.0;
    _layer(
      at,
      duration,
      gain,
      (_, u) {
        cycle += pitch / _rate;
        if (cycle >= 1) {
          cycle--;
          pitch = u < .74
              ? 48 + 4 * math.cos(_tau * u / .9) + 3 * _noise()
              : 106 + 10 * _noise();
          jitter = 20 * _noise();
        }
        final puff = math.exp(-cycle * 28);
        flow += .018 * (puff - flow);
        final pressure = puff - flow + (.035 + .58 * puff) * _noise();
        final hz = 156 + 237 * u * u + 73 * math.exp(-u * 16) + jitter;
        return body.filter(pressure, hz, .21) +
            .51 * edge.filter(pressure, 380 + 120 * u, .6) +
            .49 * rasp.filter(pressure, 1670, .62);
      },
      attack: .001,
      release: .155,
    );
  }

  // Diffuse stereo reverb. Reflect the delayed signals about their mean
  // so the paths exchange energy, then absorb treble on each round trip.
  void hall() {
    final lines = [
      for (final length in [1777, 1951, 2179, 2473, 2777, 3049, 3343, 3701])
        Float64List(length),
    ];
    final echoes = Float64List(lines.length);
    for (var frame = 0; frame < _bus.length ~/ 2; frame++) {
      var left = 0.0, right = 0.0;
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        echoes[i] += .78 * (line[frame % line.length] - echoes[i]);
        if (i.isEven) {
          left += echoes[i];
        } else {
          right += echoes[i];
        }
      }
      final reflection = 2 * (left + right) / lines.length;
      final index = frame * 2;
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        line[frame % line.length] =
            _bus[index + i % 2] + .84 * (reflection - echoes[i]);
      }
      _bus[index] += .13 * left;
      _bus[index + 1] += .13 * right;
    }
  }

  Int16List finish(double ambience, double volume) {
    // Short stereo reflections, DC blocking and a gentle saturation curve
    // leave room for the original recording in the final mix.
    final filtered = Float64List(_bus.length);
    var peak = 0.0;
    var power = 0.0;
    for (var channel = 0; channel < 2; channel++) {
      final near = (channel == 0 ? 821 : 1129) * 2;
      final far = (channel == 0 ? 2927 : 2437) * 2;
      var last = 0.0, value = 0.0;
      for (var i = channel; i < _bus.length; i += 2) {
        var x = _bus[i];
        if (i >= near) x += ambience * _bus[(i - near) ^ 1];
        if (i >= far) x += ambience * .65 * _bus[i - far];
        value = x - last + .997 * value;
        last = x;
        final tail = math.min(1.0, (_bus.length - 2 - i + channel) / 960);
        final y = value / (1 + .42 * value.abs()) * tail;
        filtered[i] = y;
        peak = math.max(peak, y.abs());
        power += y * y;
      }
    }
    final scale = math.min(
      26800 / peak,
      5200 / math.sqrt(power / filtered.length),
    );
    final result = Int16List(filtered.length);
    for (var i = 0; i < filtered.length; i++) {
      result[i] = (filtered[i] * scale * volume).round();
    }
    return result;
  }
}
