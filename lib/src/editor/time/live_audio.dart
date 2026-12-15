import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../media/audio_mix.dart';
import '../../media/time_plan.dart';
import '../../media/video_engine.dart';
import '../../platform/windows/windows_pcm_output.dart';
import '../sounds/sound_cursor.dart';
import 'linear_pcm.dart';
import 'live_pcm.dart';
import 'time_map.dart';

part 'live_audio_worker.dart';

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
      linearStart = map.plan == null ? audioFrame(map.start) : null,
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
  final int? linearStart;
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
    Int16List? linear,
  }) {
    if (frame >= length) return false;
    final count = out.length ~/ 2;
    final cues = mix.overlaps(frame.floor(), (frame + count * rate).ceil());
    // Most preview frames contain just the recording. Bypass pass sampling
    // when FFmpeg has already produced a complete monitor-rate block.
    if (linear != null && !cues && frame + count * rate <= length) {
      if (volume == 1) {
        out.setAll(0, linear);
      } else {
        for (var i = 0; i < out.length; i++) {
          out[i] = (linear[i] * volume).round().clamp(-32768, 32767);
        }
      }
      return true;
    }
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
        final a = linear?[pos] ?? (pass.silent ? 0 : read(left, ch));
        var sample = out[pos].toDouble();
        if (a != null) {
          available = true;
          final b = linear == null && fraction > 0
              ? read(left + 1, ch) ?? a
              : a;
          sample += (a + (b - a) * fraction) * bed;
        }
        out[pos] = (sample * volume).round().clamp(-32768, 32767);
      }
    }
    return available;
  }
}

/// Create the audio worker lazily on first audible playback. No decoder
/// starts for a paused editor or a muted gallery preview.
final class LiveAudio {
  LiveAudio({required this.onUnavailable}) : _output = null;

  @visibleForTesting
  LiveAudio.withOutput(PcmOutput output, {required this.onUnavailable})
    : _output = output;

  final VoidCallback onUnavailable;
  final PcmOutput? _output;
  VideoInfo? _video;
  String _ffmpeg = '';
  LiveAudioMixer? _mixer;
  _Worker? _worker;
  Future<void> _closing = Future.value();
  bool _disposed = false;

  void prepare({required VideoInfo video, required String ffmpeg}) {
    if (_disposed || (_video == video && _ffmpeg == ffmpeg)) return;
    unawaited(clear());
    _video = video;
    _ffmpeg = ffmpeg;
  }

  void configure({required TimeMap map, required AudioMix mix}) {
    if (_disposed) return;
    final previous = _mixer;
    if (previous != null &&
        map.plan == null &&
        previous.linearStart == audioFrame(map.start) &&
        previous.length == audioFrame(map.duration) &&
        previous.mix.cues.isEmpty &&
        mix.cues.isEmpty) {
      return;
    }
    reset();
    _mixer = LiveAudioMixer(map, mix);
  }

  /// Start decoding in parallel with the first image without opening WinMM
  /// or advancing the recording clock until that image is ready.
  void prime({
    required Duration position,
    required double rate,
    required double volume,
  }) => _update(position, rate, volume, prime: true);

  void sync({
    required Duration position,
    required bool playing,
    required double rate,
    required double volume,
  }) {
    if (!playing) {
      reset();
      return;
    }
    _update(position, rate, volume, prime: false);
  }

  void _update(
    Duration position,
    double rate,
    double volume, {
    required bool prime,
  }) {
    final video = _video;
    final mixer = _mixer;
    final frame = audioFrame(position);
    if (_disposed ||
        video == null ||
        mixer == null ||
        volume <= 0 ||
        rate <= 0 ||
        frame >= mixer.length ||
        (!video.hasAudio && mixer.mix.cues.isEmpty)) {
      reset();
      return;
    }
    final worker = _worker ??= _Worker(video, _ffmpeg, _output, onUnavailable);
    worker.update(mixer, frame, rate, volume, prime);
  }

  void reset() => _worker?.reset();

  Future<void> clear() {
    _video = null;
    _mixer = null;
    final worker = _worker;
    _worker = null;
    if (worker != null) {
      _closing = Future.wait([_closing, worker.close()]).then((_) {});
    }
    return _closing;
  }

  Future<void> dispose() {
    _disposed = true;
    return clear();
  }
}
