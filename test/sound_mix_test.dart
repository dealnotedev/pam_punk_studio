import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_cursor.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_track.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_drawer.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

Duration _ms(int value) => Duration(milliseconds: value);
SoundSource _source(int value) => SoundSource(
  id: 'hit',
  label: 'Test',
  category: 'Test',
  samples: Int16List.fromList([
    for (var i = 0; i < 48000; i++) ...[value, -value],
  ]),
);
final _cue = Caption(
  id: 1,
  text: 'Hit',
  soundId: 'hit',
  soundDuration: _ms(1000),
  start: _ms(100),
  end: _ms(900),
  gain: .5,
  duck: .7,
  fadeIn: _ms(100),
  fadeOut: _ms(200),
);

void main() {
  test('preview and export share sample boundaries, partial fades and reverse seeks', () {
    final mix = soundTrack([_cue], {'hit': _source(12000)});
    final pcm = Int16List(48000 * 2);
    mix.render(pcm, 0);
    for (final (at, expected) in [
      (0, 0),
      (100, 0),
      (150, 3000),
      (200, 6000),
      (700, 6000),
      (800, 3000),
      (900, 0),
    ]) {
      expect(pcm[at * 96], expected);
      expect(pcm[at * 96 + 1], -expected);
    }
    final sub = Int16List(1920);
    for (final start in [39000, 0, 4730, 25017, 41827]) {
      mix.render(sub, start.toDouble());
      expect(sub, pcm.sublist(start * 2, start * 2 + sub.length));
    }
    mix.render(sub, 48000);
    expect(sub, everyElement(0));
  });

  test('the loudest requested duck wins, with a short attack and release', () {
    final mix = soundTrack(
      [_cue, _cue.copyWith(id: 2, duck: .5, end: _ms(950))],
      {'hit': _source(1000)},
    );
    double bed(int ms) => mix.background(ms * 48.0);
    expect(bed(90), 1);
    expect(bed(106), closeTo(.65, .001));
    expect(bed(400), closeTo(.3, .001));
    expect(bed(860), closeTo(.5, .001));
    expect(bed(950), 1);
  });

  test('a trimmed censor beep covers the entire word and fades outside it', () {
    final beep = SoundSource(
      id: SoundSource.censorId,
      label: 'Censor beep',
      category: 'Comedy',
      samples: _source(1000).samples,
    );
    final layer = _cue.copyWith(
      soundId: beep.id,
      soundOffset: _ms(50),
      end: _ms(130),
      fadeIn: Duration.zero,
      fadeOut: Duration.zero,
      duck: 1,
    );
    final sources = {beep.id: beep};
    final mix = soundTrack([layer], sources);
    final pcm = Int16List(30 * 96);
    mix.render(pcm, 100 * 48);
    expect(pcm.first, 0);
    expect(pcm[15 * 96], 500);
    expect(pcm.last.abs(), lessThan(5));
    for (final ms in [100, 101, 115, 129, 130]) {
      expect(mix.background(ms * 48.0), 0);
    }
    expect(mix.background(95 * 48), 1);
    expect(mix.background(98 * 48), closeTo(.4, .001));
    expect(mix.background(135 * 48), 1);
    expect(
      soundTrack([layer.copyWith(duck: .75)], sources).background(115 * 48),
      .25,
    );
    expect(
      soundTrack([layer.copyWith(muted: true)], sources).background(115 * 48),
      1,
    );
  });

  test('the sustained beep keeps phase and ducking through seeks and worker updates', () {
    final sound = buildSoundPack().singleWhere(
      (s) => s.id == SoundSource.censorId,
    );
    final cue = SoundCue(
      samples: sound.samples,
      start: _ms(250),
      end: _ms(60347),
      censor: true,
      duck: 1,
    );
    final workerCue = SoundCue.fromParameters(sound.samples, cue.parameters);
    for (final mix in [
      AudioMix([cue]),
      AudioMix([workerCue]),
    ]) {
      final pcm = Int16List(96 * 20);
      final steady = Int16List.sublistView(sound.samples, 400 * 96, 420 * 96);
      for (final ms in [740, 1240, 2240, 60250]) {
        mix.render(pcm, ms * 48.0);
        expect(pcm, steady, reason: 'Discontinuity at $ms ms');
        expect(mix.background(ms * 48.0), 0);
      }
      mix.render(pcm, 60250 * 48, rate: .5);
      for (var i = 0; i < pcm.length ~/ 2; i++) {
        final index = (i ~/ 2) * 2;
        final expected = i.isEven
            ? steady[index]
            : ((steady[index] + steady[index + 2]) / 2).round();
        expect(pcm[i * 2], expected);
      }
      mix.render(pcm, 60346 * 48);
      expect(pcm[94].abs(), lessThan(50));
      expect(pcm.skip(96), everyElement(0));
      expect(mix.background(60360 * 48), 1);
    }
  });

  test('overlapping high gain stereo cues saturate without wrapping', () {
    final cue = _cue.copyWith(gain: 2);
    final mix = soundTrack([cue, cue.copyWith(id: 2)], {'hit': _source(32000)});
    final pcm = Int16List(128);
    mix.render(pcm, 22000);
    expect(pcm[0], inInclusiveRange(32000, 32767));
    expect(pcm[1], -pcm[0]);
    mix.render(pcm, 22000, volume: 0);
    expect(pcm, everyElement(0));
  });

  test(
    'muted, zero gain, missing and non-audio layers cannot duck the source',
    () {
      final mix = soundTrack(
        [
          _cue.copyWith(muted: true),
          _cue.copyWith(gain: 0),
          _cue.copyWith(soundId: 'gone'),
          Caption(id: 5, text: 'Hi', start: Duration.zero, end: _ms(100)),
        ],
        {'hit': _source(1400)},
      );
      expect(mix.cues, isEmpty);
      expect(mix.background(5000), 1);
    },
  );

  test(
    'slow motion interpolates stereo samples and respects source in and end',
    () {
      final mix = AudioMix([
        SoundCue(
          samples: Int16List.fromList([100, 200, 300, 400, 500, 600]),
          start: Duration.zero,
          end: _ms(1),
          offset: const Duration(microseconds: 21),
        ),
      ]);
      final pcm = Int16List(10);
      mix.render(pcm, 0, rate: .5);
      expect(pcm, [300, 400, 400, 500, 500, 600, 500, 600, 0, 0]);
    },
  );

  test('hardware queue progress survives repeated positions and resets on seeks and speed changes', () {
    final cursor = SoundCursor();
    expect(cursor.align(4800, 1, 0), isTrue);
    cursor.advance(2880);
    expect(cursor.align(4800, 1, 2880), isFalse);
    expect(cursor.next, 7680);
    expect(cursor.align(48000, 1, 960), isTrue);
    expect(cursor.next, 48000);
    expect(cursor.align(49000, .25, 0), isTrue);
    cursor.advance(960);
    expect(cursor.next, 49240);
    expect(cursor.align(200, .25, 1920), isTrue);
    expect(cursor.next, 200);
    cursor.reset();
    expect(cursor.align(201, .25, 0), isTrue);
  });

  test('all export profiles budget for added audio on a silent recording', () {
    const video = VideoInfo(
      path: 'silent.mp4',
      duration: Duration(seconds: 4),
      hasAudio: false,
      frameSize: (width: 1280, height: 720),
      averageFrameRate: 30,
    );
    for (final profile in ExportProfile.values) {
      ExportPlan? plan(bool sound) => profile.planFor(
        video,
        video.duration,
        HevcEncoder.x265,
        addedSound: sound,
      );
      if (profile == ExportProfile.audio) {
        expect(plan(false), isNull);
      } else {
        expect(plan(false)!.audioBitRate, 0);
      }
      expect(plan(true)!.audioBitRate, greaterThan(0));
    }
  });

  test(
    'all profiles only budget for added sounds when the source is muted',
    () {
      const video = VideoInfo(
        path: 'recording.mp4',
        duration: Duration(seconds: 4),
        hasAudio: true,
        frameSize: (width: 1280, height: 720),
      );
      for (final profile in ExportProfile.values) {
        ExportPlan? plan(bool muted, bool effects) => profile.planFor(
          video,
          video.duration,
          HevcEncoder.x265,
          sourceMuted: muted,
          addedSound: effects,
        );
        if (profile == ExportProfile.audio) {
          expect(plan(true, false), isNull);
        } else {
          expect(plan(true, false)!.audioBitRate, 0);
        }
        expect(plan(true, true)!.audioBitRate, greaterThan(0));
        expect(plan(false, false)!.audioBitRate, greaterThan(0));
      }
    },
  );
}
