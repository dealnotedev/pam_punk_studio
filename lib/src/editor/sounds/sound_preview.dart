import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../media/audio_mix.dart';
import '../../platform/windows/windows_pcm_output.dart';
import '../source_player.dart';
import 'sound_source.dart';

/// Audition a sound from the library independently of the timeline mixer.
final class SoundPreview {
  SoundPreview(this.player, this.onUnavailable) {
    _playback = player.playback.listen((playing) {
      if (playing) stop();
    });
    _volumeChanges = player.volumes.listen((level) {
      if (level == 0) stop();
    });
  }

  final SourcePlayer player;
  final void Function() onUnavailable;
  late final StreamSubscription<bool> _playback;
  late final StreamSubscription<double> _volumeChanges;
  final _hover = WindowsPcmOutput();
  Timer? _audition;
  bool _disposed = false;
  double get _volume =>
      math.pow((player.volume / 100).clamp(0.0, 1.0), 3).toDouble();

  void _unavailable() {
    if (_disposed) return;
    stop();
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
    _audition = Timer.periodic(const Duration(milliseconds: 10), (timer) {
      if (cursor >= end && _hover.queued == 0) {
        timer.cancel();
        _audition = null;
      } else if (!_hover.pump(fill)) {
        _unavailable();
      }
    });
  }

  void stop() => audition(null);

  void dispose() {
    _disposed = true;
    stop();
    unawaited(_playback.cancel());
    unawaited(_volumeChanges.cancel());
    _hover.close();
  }
}
