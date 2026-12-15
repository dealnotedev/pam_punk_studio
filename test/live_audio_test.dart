import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/live_audio.dart';
import 'package:pam_punk_studio/src/editor/time/live_pcm.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

Duration _frames(int count) =>
    Duration(microseconds: (count * 1000000 / 48000).round());
const _start = Duration(seconds: 1);

LiveAudioMixer _mixer(TimeEdit edit, {int length = 16, AudioMix? mix}) {
  final end = _start + _frames(length);
  final map = TimeMap(
    start: _start,
    end: end,
    layers: [
      Caption(id: 1, text: 'Live', start: _start, end: end, timing: edit),
    ],
  );
  return LiveAudioMixer(map, mix ?? AudioMix(const []));
}

Int16List _render(
  LiveAudioMixer mixer,
  int count, {
  double frame = 0,
  double rate = 1,
  double volume = 1,
  int? Function(int, int)? read,
}) {
  final out = Int16List(count * 2);
  final ready = mixer.render(
    out,
    frame: frame,
    rate: rate,
    volume: volume,
    read: read ?? (i, ch) => (i - 48000 + 1) * (ch == 0 ? 100 : -100),
  );
  expect(ready, isTrue);
  return out;
}

void main() {
  group('Live recording clock', () {
    final forward = List<double>.generate(16, (i) => i.toDouble());
    final backward = forward.reversed.toList();
    for (final (edit, positions) in <(TimeEdit, List<double>)>[
      (
        TimeEdit.defaults(TimeKind.slowMotion),
        [for (var i = 0; i < 32; i++) (i / 2).clamp(0, 15)],
      ),
      (
        TimeEdit.defaults(TimeKind.speedUp),
        [for (var i = 0; i < 16; i += 2) i.toDouble()],
      ),
      (
        const TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 1.5),
        [for (var i = 0; i < 16; i++) .5 * i + i * i / 32],
      ),
      (TimeEdit.defaults(TimeKind.reverse), backward),
      (TimeEdit.defaults(TimeKind.replay), [...forward, ...forward]),
      (
        TimeEdit.defaults(TimeKind.boomerang),
        [...forward, ...backward, ...forward],
      ),
      (
        TimeEdit.defaults(TimeKind.stutter),
        [for (var i = 0; i < 4; i++) ...forward],
      ),
    ]) {
      test('${edit.kind.label} maps both channels on a nonzero trim', () {
        final mixer = _mixer(edit);
        final out = _render(mixer, positions.length + 4);
        expect(mixer.length, positions.length);
        for (final (i, pos) in positions.indexed) {
          final value = ((pos + 1) * 100).round();
          expect(out[2 * i], closeTo(value, 1), reason: 'frame $i');
          expect(out[2 * i + 1], closeTo(-value, 1));
        }
        expect(out.skip(positions.length * 2), everyElement(0));
      });
    }

    test('a freeze and a muted pass silence only the recording', () {
      final mix = AudioMix([
        SoundCue(
          samples: Int16List.fromList([200, -300, 400, -500]),
          start: _frames(1),
          end: _frames(3),
        ),
      ]);
      for (final edit in [
        TimeEdit.defaults(TimeKind.freezeFrame),
        const TimeEdit(kind: TimeKind.reverse, muteAudio: true),
      ]) {
        final mixer = _mixer(edit, mix: mix);
        final out = _render(
          mixer,
          4,
          read: (_, _) => fail('Read a muted frame'),
        );
        expect(out, [0, 0, 200, -300, 400, -500, 0, 0]);
        expect(mixer.lookAhead(0, 12000), isEmpty);
      }
    });

    test('monitor rate, gain and ducking apply on the edited clock', () {
      final cue = Int16List(48000 * 2);
      for (var i = 0; i < 48000; i++) {
        cue[2 * i] = i ~/ 2;
        cue[2 * i + 1] = -i ~/ 2;
      }
      final mix = AudioMix([
        SoundCue(
          samples: cue,
          start: Duration.zero,
          end: _frames(48000),
          duck: .5,
        ),
      ]);
      final mixer = _mixer(
        TimeEdit.defaults(TimeKind.slowMotion),
        length: 48000,
        mix: mix,
      );
      final out = _render(
        mixer,
        3,
        rate: 2,
        frame: 12000,
        volume: .5,
        read: (i, _) => 2000 + 4 * (i - 54000),
      );
      expect(out, [3500, -2500, 3502, -2500, 3503, -2499]);
    });

    test('a block can straddle a reverse boundary and a normal gap', () {
      final map = TimeMap(
        start: _start,
        end: _start + _frames(12),
        layers: [
          Caption(
            id: 1,
            text: 'Back',
            timing: TimeEdit.defaults(TimeKind.reverse),
            start: _start + _frames(3),
            end: _start + _frames(8),
          ),
        ],
      );
      final mixer = LiveAudioMixer(map, AudioMix(const []));
      final out = _render(mixer, 9, frame: 1);
      expect(
        [for (var i = 0; i < out.length; i += 2) out[i]],
        [200, 300, 800, 700, 600, 500, 400, 900, 1000],
      );
      expect(mixer.lookAhead(1, 10), [
        48001,
        48002,
        48007,
        48003,
        48008,
        48010,
      ]);
    });

    test('cold data never queues a stale silent block', () {
      final out = Int16List(32);
      final mixer = _mixer(TimeEdit.defaults(TimeKind.reverse));
      expect(
        mixer.render(out, frame: 0, rate: 1, volume: 1, read: (_, _) => null),
        isFalse,
      );
      expect(out, everyElement(0));
      expect(_render(mixer, 1, frame: 8), [800, -800]);
    });

    test(
      'a silent gap before a distant cue opens no audio device or decoder',
      () async {
        final audio = LiveAudio(
          onUnavailable: () => fail('Unexpected audio error'),
        );
        const video = VideoInfo(
          path: 'silent.mp4',
          duration: Duration(seconds: 3),
          hasAudio: false,
        );
        audio.prepare(video: video, ffmpeg: 'unused', sourcePosition: _start);
        audio.configure(
          map: TimeMap(layers: const [], start: _start, end: video.duration),
          mix: AudioMix([
            SoundCue(
              samples: Int16List.fromList([100, -100]),
              start: _start,
              end: _start + _frames(1),
            ),
          ]),
        );
        audio.sync(
          position: Duration.zero,
          playing: true,
          rate: 1,
          volume: 100,
        );
        await audio.dispose();
      },
    );
  });

  if (!const bool.fromEnvironment('PAM_TEST_TIME_EXPORT')) return;

  test(
    'bundled PCM reader seeks, evicts old pages and discards cancelled jobs',
    () async {
      final work = await Directory.systemTemp.createTemp('pam live audio ');
      addTearDown(() => work.delete(recursive: true));
      final source = File('${work.path}/bed.wav');
      await _writeWav(source);
      final video = VideoInfo(
        path: source.path,
        duration: const Duration(seconds: 57),
        hasAudio: true,
      );
      final ffmpeg = File(
        const String.fromEnvironment(
          'SOUND_TEST_FFMPEG',
          defaultValue:
              'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
        ),
      ).absolute.path;
      final pcm = LivePcm();
      addTearDown(pcm.clear);
      void warm(int second) => pcm.prepare(
        video: video,
        ffmpeg: ffmpeg,
        sourcePosition: Duration(seconds: second),
      );
      warm(0);
      warm(23);
      warm(41);
      await pcm.settled;
      expect(pcm.failed, isFalse);
      expect(pcm.read(0, 0), isNull);
      expect(pcm.read(41 * 48000, 0), _sample(41 * 48000));
      pcm.request([8 * 48000 - 1, 8 * 48000]);
      await pcm.settled;
      for (final i in [8 * 48000 - 1, 8 * 48000, 8 * 48000 + 1]) {
        expect(pcm.read(i, 0), _sample(i));
        expect(pcm.read(i, 1), -_sample(i));
      }
      final reverse = _mixer(TimeEdit.defaults(TimeKind.reverse));
      final decoded = _render(reverse, 16, read: pcm.read);
      expect(decoded[0], _sample(48015));
      expect(decoded.last, -_sample(48000));
      for (var second = 16; second <= 56; second += 8) {
        warm(second);
        await pcm.settled;
        expect(
          pcm.read(second * 48000 + 123, 0),
          _sample(second * 48000 + 123),
        );
      }
      expect(pcm.read(0, 0), isNull);
      warm(0);
      await pcm.clear();
      expect(pcm.hasAudio, isFalse);
      expect(await work.list().length, 1);
    },
  );
}

int _sample(int frame) => frame % 30001 - 15000;

Future<void> _writeWav(File file) async {
  const count = 57 * 48000;
  final wav = ByteData(44 + count * 4);
  void label(int offset, String text) =>
      wav.buffer.asUint8List().setAll(offset, text.codeUnits);
  void u32(int offset, int value) =>
      wav.setUint32(offset, value, Endian.little);
  void u16(int offset, int value) =>
      wav.setUint16(offset, value, Endian.little);
  label(0, 'RIFF');
  u32(4, wav.lengthInBytes - 8);
  label(8, 'WAVE');
  label(12, 'fmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 2);
  u32(24, 48000);
  u32(28, 192000);
  u16(32, 4);
  u16(34, 16);
  label(36, 'data');
  u32(40, count * 4);
  final pcm = wav.buffer.asInt16List(44);
  for (var i = 0; i < count; i++) {
    pcm[2 * i] = _sample(i);
    pcm[2 * i + 1] = -_sample(i);
  }
  await file.writeAsBytes(wav.buffer.asUint8List());
}
