import 'dart:math' as math;
import 'dart:typed_data';

import '../../media/audio_mix.dart';
import '../../media/time_plan.dart';
import '../../media/video_engine.dart';
import '../../platform/windows/windows_pcm_output.dart';
import '../sounds/sound_preview.dart';
import 'live_pcm.dart';
import 'time_map.dart';

/// A pass projected onto exact stereo sample boundaries. The first sample
/// of a reverse pass is the final sample before the exclusive source end.
final class _AudioPass {
  _AudioPass(this.clock, Duration start)
    : begin = audioFrame(clock.start),
      end = audioFrame(clock.end),
      first = audioFrame(start + clock.from),
      last = audioFrame(start + clock.to) - 1;

  final TimePass clock;
  final int begin, end, first, last;
  bool get silent => clock.mute || clock.freeze || first > last;

  double at(double frame) {
    final t = (frame - begin) / (end - begin);
    final offset = clock.sourceFraction(t) * (last - first + 1);
    return (clock.reverse ? last - offset : first + offset).clamp(
      first.toDouble(),
      last.toDouble(),
    );
  }
}

/// Render the recording on the same clock as video. Only the recording
/// changes pitch or plays backwards. Sound cues are already in output time.
final class LiveAudioMixer {
  LiveAudioMixer(TimeMap map, this.mix)
    : length = audioFrame(map.duration),
      _passes = [
        for (final p
            in map.plan?.passes ??
                [
                  TimePass(
                    from: Duration.zero,
                    to: map.duration,
                    start: Duration.zero,
                    end: map.duration,
                  ),
                ])
          _AudioPass(p, map.start),
      ];

  final int length;
  final AudioMix mix;
  final List<_AudioPass> _passes;

  int _passAt(double frame) {
    var lo = 0;
    var hi = _passes.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_passes[mid].end <= frame) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Includes both sides of jumps and other boundaries in the queue horizon.
  Iterable<int> lookAhead(double frame, double until) sync* {
    for (var i = _passAt(frame); i < _passes.length; i++) {
      final pass = _passes[i];
      if (pass.begin >= until) break;
      if (pass.silent || pass.end == pass.begin) continue;
      final from = pass.at(math.max(frame, pass.begin.toDouble())).floor();
      final to = pass.at(math.min(until, pass.end.toDouble())).floor();
      yield from;
      yield to;
    }
  }

  /// Return false if the recording is still loading and no cue needs to
  /// sound. In that case the caller can try again at the latest playhead.
  bool render(
    Int16List out, {
    required double frame,
    required double rate,
    required double volume,
    required int? Function(int frame, int channel) read,
  }) {
    if (frame >= length) return false;
    final count = out.length ~/ 2;
    final cues = mix.overlaps(frame.floor(), (frame + count * rate).ceil());
    if (cues) {
      mix.render(out, frame, rate: rate);
    } else {
      out.fillRange(0, out.length, 0);
    }
    var index = _passAt(frame);
    var available = cues;
    for (var i = 0; i < count; i++) {
      final now = frame + i * rate;
      if (now >= length) {
        out.fillRange(2 * i, out.length, 0);
        break;
      }
      while (now >= _passes[index].end) {
        index++;
      }
      final pass = _passes[index];
      final source = pass.silent ? 0.0 : pass.at(now);
      final left = source.floor();
      final fraction = source - left;
      final bed = cues ? mix.background(now) : 1.0;
      for (var ch = 0; ch < 2; ch++) {
        final pos = i * 2 + ch;
        final a = pass.silent ? 0 : read(left, ch);
        var sample = out[pos].toDouble();
        if (a != null) {
          available = true;
          final b = fraction > 0 ? read(left + 1, ch) ?? a : a;
          sample += (a + (b - a) * fraction) * bed;
        }
        out[pos] = (sample * volume).round().clamp(-32768, 32767);
      }
    }
    return available;
  }
}

final class LiveAudio {
  LiveAudio({required this.onUnavailable});

  final void Function() onUnavailable;
  final _track = WindowsPcmOutput();
  final _cursor = SoundCursor();
  final _pcm = LivePcm();
  LiveAudioMixer? _mixer;
  bool _failed = false;
  bool _warnedDecoder = false;
  bool _active = false;
  int _previous = 0;

  void prepare({
    required VideoInfo video,
    required String ffmpeg,
    required Duration sourcePosition,
  }) => _pcm.prepare(
    video: video,
    ffmpeg: ffmpeg,
    sourcePosition: sourcePosition,
  );

  void configure({required TimeMap map, required AudioMix mix}) {
    reset();
    _mixer = LiveAudioMixer(map, mix);
  }

  /// Driven by the preview ticker. The audio device consumes consecutive
  /// blocks between calls so repeated video timestamps never retrigger a hit.
  void sync({
    required Duration position,
    required bool playing,
    required double rate,
    required double volume,
  }) {
    final mixer = _mixer;
    final frame = audioFrame(position);
    if (mixer == null ||
        !playing ||
        volume <= 0 ||
        rate <= 0 ||
        frame >= mixer.length) {
      reset();
      return;
    }
    if (_failed) return;
    if (_pcm.failed && !_warnedDecoder) {
      _warnedDecoder = true;
      onUnavailable();
    }
    final horizon = frame + rate * 12000;
    final source = _pcm.hasAudio
        ? mixer.lookAhead(frame.toDouble(), horizon)
        : const <int>[];
    if (source.isNotEmpty) {
      _pcm.request(source);
    } else if (!mixer.mix.overlaps(frame, horizon.ceil())) {
      // An isolated freeze or a silent gap never needs an audio device.
      reset();
      return;
    }

    if (frame < _previous) reset();
    _previous = frame;
    final queue = _track.queued;
    if (queue == 0) _cursor.reset();
    if (_cursor.align(frame, rate, queue * WindowsPcmOutput.frames) &&
        queue > 0) {
      _track.reset();
    }
    _active = true;
    final gain = math.pow((volume / 100).clamp(0, 1), 3).toDouble();
    if (!_track.pump((samples) {
      final available = mixer.render(
        samples,
        frame: _cursor.next,
        rate: rate,
        volume: gain,
        read: _pcm.read,
      );
      if (available) _cursor.advance(samples.length ~/ 2);
      return available;
    })) {
      reset();
      _failed = true;
      onUnavailable();
    }
  }

  void reset() {
    if (_active) _track.reset();
    _cursor.reset();
    _active = false;
    _failed = false;
    _previous = 0;
  }

  Future<void> clear() {
    reset();
    _warnedDecoder = false;
    _mixer = null;
    return _pcm.clear();
  }

  Future<void> dispose() async {
    await clear();
    _track.close();
  }
}
