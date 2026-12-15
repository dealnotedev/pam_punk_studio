import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../media/audio_mix.dart';
import '../../platform/windows/windows_pcm_output.dart';
import 'sound_source.dart';

/// Follow the video clock on seeks and rate changes. Between corrections the
/// audio device consumes consecutive samples. A repeated video timestamp must
/// never retrigger the beginning of a hit.
final class SoundCursor {
  double next = 0;
  double _rate = 0;
  bool align(int position, double rate, int queuedFrames) {
    final drift = next - queuedFrames * rate - position;
    if (_rate != rate || drift.abs() > 4800 * rate) {
      _rate = rate;
      next = position.toDouble();
      return true;
    }
    return false;
  }

  void reset() => _rate = 0;
  void advance(int frames) => next += frames * _rate;
}

final class SoundPreview {
  SoundPreview(this.player, this.onUnavailable) {
    _listeners.addAll([
      player.stream.playing.listen((playing) {
        if (playing) {
          _failed = false;
          audition(null);
        }
        _sync();
      }),
      player.stream.buffering.listen((_) => _sync()),
      player.stream.rate.listen((_) => _sync()),
      player.stream.volume.listen((_) {
        if (player.state.volume == 0) audition(null);
        _sync();
      }),
    ]);
  }

  final Player player;
  final void Function() onUnavailable;
  final _listeners = <StreamSubscription<Object>>[];
  final _track = WindowsPcmOutput();
  final _hover = WindowsPcmOutput();
  final _cursor = SoundCursor();
  Timer? _timer, _audition;
  AudioMix _mix = AudioMix(const []);
  bool _disposed = false, _failed = false;
  double _background = 1;
  double get _volume =>
      math.pow((player.state.volume / 100).clamp(0.0, 1.0), 3).toDouble();

  void update(AudioMix mix) {
    if (_disposed) return;
    _mix = mix;
    _reset();
    _sync();
  }

  void _reset() {
    _timer?.cancel();
    _timer = null;
    _track.reset();
    _cursor.reset();
    _duck(1);
  }

  void _sync() {
    if (_disposed) return;
    final active =
        player.state.playing &&
        !player.state.buffering &&
        _volume > 0 &&
        _mix.cues.isNotEmpty &&
        !_failed;
    if (!active) {
      if (_timer != null) _reset();
      return;
    }
    _timer ??= Timer.periodic(const Duration(milliseconds: 10), (_) => _pump());
    _pump();
  }

  void _duck(double amount) {
    if (_background == amount) return;
    _background = amount;
    if (player.platform case final NativePlayer native) {
      // mpv's relative gain is independent of the user's volume slider.
      final db = 20 * math.log(math.max(.0001, amount)) / math.ln10;
      unawaited(
        native
            .setProperty('volume-gain', db.toStringAsFixed(3))
            .catchError(
              (Object e) => debugPrint('Could not set preview ducking: $e'),
            ),
      );
    }
  }

  void _pump() {
    final frame = audioFrame(player.state.position);
    final rate = player.state.rate;
    if (rate <= 0) return;
    final queued = _track.queued;
    if (queued == 0 && !_mix.overlaps(frame, frame + (rate * 4800).ceil())) {
      _cursor.reset();
      _duck(1);
      return;
    }
    if (_cursor.align(frame, rate, queued * WindowsPcmOutput.frames)) {
      if (queued > 0) _track.reset();
    }
    _duck(_mix.background(frame.toDouble()));
    if (!_track.pump((samples) {
      final first = _cursor.next;
      final last = first + WindowsPcmOutput.frames * rate;
      if (!_mix.overlaps(first.floor(), (last + rate * 4800).ceil())) {
        return false;
      }
      _mix.render(samples, first, rate: rate, volume: _volume);
      _cursor.advance(WindowsPcmOutput.frames);
      return true;
    })) {
      _unavailable();
    }
  }

  void _unavailable() {
    if (_disposed) return;
    _failed = true;
    _reset();
    audition(null);
    onUnavailable();
  }

  void audition(SoundSource? sound) {
    _audition?.cancel();
    _audition = null;
    _hover.reset();
    if (_disposed || sound == null || _volume == 0) return;
    // Reopening allows recovery after reconnecting a headset.
    final mix = AudioMix([
      SoundCue(
        samples: sound.samples,
        start: Duration.zero,
        end: sound.duration,
      ),
    ]);
    var cursor = 0;
    final end = sound.samples.length ~/ 2;
    bool fill(Int16List samples) {
      if (cursor >= end) return false;
      mix.render(samples, cursor.toDouble(), volume: _volume);
      cursor += samples.length ~/ 2;
      return true;
    }

    if (!_hover.pump(fill)) {
      _unavailable();
      return;
    }
    _failed = false;
    _sync();
    _audition = Timer.periodic(const Duration(milliseconds: 10), (timer) {
      if (cursor >= end && _hover.queued == 0) {
        timer.cancel();
        _audition = null;
      } else if (!_hover.pump(fill)) {
        _unavailable();
      }
    });
  }

  void stop() {
    audition(null);
    _reset();
  }

  void dispose() {
    _disposed = true;
    stop();
    for (final sub in _listeners) {
      unawaited(sub.cancel());
    }
    _track.close();
    _hover.close();
  }
}
