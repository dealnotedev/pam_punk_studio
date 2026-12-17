import '../../media/audio_mix.dart';
import '../text/caption.dart';
import 'sound_source.dart';

bool audible(Caption layer) => layer.isSound && layer.gain > 0 && !layer.muted;

/// Resolve immutable project snapshots once. Playback and all passes of an
/// export use the same 48 kHz sample buffers and time mapping.
AudioMix soundTrack(
  List<Caption> layers,
  Map<String, SoundSource> sources, {
  bool sourceMuted = false,
}) => AudioMix([
  for (final layer in layers.where(audible))
    if (sources[layer.soundId] case final source?)
      SoundCue(
        samples: source.samples,
        start: layer.start,
        end: layer.end,
        offset: layer.soundOffset,
        gain: layer.gain,
        duck: layer.duck,
        censor: source.id == SoundSource.censorId,
        fadeIn: layer.fadeIn,
        fadeOut: layer.fadeOut,
      ),
], sourceMuted: sourceMuted);
