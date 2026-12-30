import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_track.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_export.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/time_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the falling pipe changes pitch with each impact in the mix', () {
    final pipe = buildSoundPack().singleWhere((s) => s.id == 'metalpipe');
    final mix = AudioMix([
      SoundCue(samples: pipe.samples, start: Duration.zero, end: pipe.duration),
    ]);
    final pcm = Int16List(pipe.samples.length);
    mix.render(pcm, 0);
    for (final (ms, dominant) in [
      (210, 1108),
      (580, 2100),
      (830, 1610),
      (946, 2100),
    ]) {
      final offset = audioFrame(_ms(ms));
      for (var ch = 0; ch < 2; ch++) {
        final level = _amplitude(pcm, offset, ch, dominant);
        for (final hz in [1108, 1610, 2100]) {
          if (hz == dominant) continue;
          expect(
            level,
            greaterThan(1.5 * _amplitude(pcm, offset, ch, hz)),
            reason: '$dominant Hz should lead at $ms ms on channel $ch',
          );
        }
      }
    }
  });

  test(
    'a muted recording never falls back to source audio outside a cue',
    () async {
      final work = await Directory.systemTemp.createTemp('muted trim ');
      addTearDown(() => work.delete(recursive: true));
      final mix = AudioMix([
        SoundCue(samples: _tone(720, 960), start: _ms(900), end: _ms(1200)),
      ], sourceMuted: true);
      for (final timed in [null, '[0:a:0]areverse']) {
        final sound = await mix.prepare(
          work: work,
          start: Duration.zero,
          end: _ms(900),
          original: true,
          timedSource: timed,
          input: 1,
          checkCancelled: () {},
        );
        expect(sound, isNull);
        expect(await work.list().isEmpty, isTrue);
      }
    },
  );

  test(
    'sound files skip excluded cues and contain only the trimmed sparse PCM',
    () async {
      final work = await Directory.systemTemp.createTemp('sound files ');
      addTearDown(() => work.delete(recursive: true));
      final mix = AudioMix([
        SoundCue(
          samples: Int16List.fromList([100, -100, 200, -200, 300, -300]),
          start: _ms(850),
          end: _ms(1000),
          offset: const Duration(microseconds: 21),
          duck: .7,
        ),
      ]);
      Future<AudioInputs?> prepare(int end) => mix.prepare(
        work: work,
        start: _ms(800),
        end: _ms(end),
        original: false,
        input: 3,
        checkCancelled: () {},
      );
      expect(await prepare(850), isNull);
      expect(await work.list().isEmpty, isTrue);
      final prepared = (await prepare(1200))!;
      expect(prepared.mapping.join(' '), contains('[3:a]'));
      expect(prepared.inputs, isNot(contains('duck.f32')));
      final file = (await work.list().single) as File;
      final pcm = Int16List.sublistView(await file.readAsBytes());
      final gap = 2 * audioFrame(_ms(50));
      expect(pcm.take(gap), everyElement(0));
      expect(pcm.skip(gap), [200, -200, 300, -300]);
    },
  );

  test(
    'cancelling the first pass removes the sound and ducking files',
    () async {
      final dir = await Directory.systemTemp.createTemp('cancel sound ');
      addTearDown(() => dir.delete(recursive: true));
      final engine = VideoEngine.withTools(
        ffmpeg: 'unused',
        ffprobe: 'unused',
        hardware: HardwareSupport.none,
      );
      late EncodeTask task;
      task = engine.encode(
        video: const VideoInfo(
          path: 'source',
          duration: Duration(seconds: 2),
          hasAudio: true,
        ),
        start: _ms(500),
        end: _ms(1700),
        plan: const ExportPlan(
          width: 640,
          height: 360,
          frameRate: 30,
          videoBitRate: 800000,
          audioBitRate: 160000,
        ),
        outputPath: '${dir.path}/out.mp4',
        audio: AudioMix([
          SoundCue(
            samples: _tone(720, 960),
            start: _ms(800),
            end: _ms(1300),
            duck: .7,
          ),
        ]),
        onProgress: (_) {
          final pcm = dir
              .listSync(recursive: true)
              .whereType<File>()
              .singleWhere(
                (file) => file.uri.pathSegments.last == 'sounds.pcm',
              );
          final control = File.fromUri(pcm.parent.uri.resolve('duck.f32'));
          expect(pcm.lengthSync(), audioFrame(_ms(800)) * 4);
          final envelope = Float32List.sublistView(control.readAsBytesSync());
          expect(envelope[200], 1);
          expect(envelope[500], closeTo(.3, .0001));
          expect(envelope[900], 1);
          task.cancel();
        },
      );
      await expectLater(task.result, throwsA(isA<EncodeCancelled>()));
      expect(dir.listSync(), isEmpty);
    },
  );

  test('audio-only export rejects a cut with no active audio input', () async {
    final folder = await Directory.systemTemp.createTemp('silent cut ');
    addTearDown(() => folder.delete(recursive: true));
    final engine = VideoEngine.withTools(ffmpeg: 'unused', ffprobe: 'unused');
    for (final (original, muted, timed) in [
      (false, false, false),
      (true, true, false),
      (true, false, true),
    ]) {
      final task = engine.encode(
        video: VideoInfo(
          path: 'sample.mp4',
          duration: _ms(2000),
          hasAudio: original,
        ),
        start: Duration.zero,
        end: _ms(1000),
        outputPath: '${folder.path}/silent.mp3',
        audio: AudioMix([
          SoundCue(samples: _tone(720, 960), start: _ms(1000), end: _ms(2000)),
        ], sourceMuted: muted),
        timing: timed
            ? TimePlan([
                TimePass(
                  from: Duration.zero,
                  to: _ms(1000),
                  start: Duration.zero,
                  end: _ms(1000),
                  mute: true,
                ),
              ])
            : null,
        plan: ExportPlan.forAudio(
          format: AudioFormat.mp3,
          duration: _ms(1000),
          hasAudio: true,
        )!,
      );
      await expectLater(task.result, throwsA(VideoFailure.audioTrackMissing));
      expect(folder.listSync(), isEmpty);
    }
  });

  // The staged Windows runtime does all encoding. A full FFmpeg on PATH
  // generates the fixtures and decodes the result for independent checks.
  if (!const bool.fromEnvironment('PAM_TEST_SOUND_EXPORT')) return;

  test(
    'audio-only files preserve the cut, time edits and stereo mix',
    () async {
      final folder = await Directory.systemTemp.createTemp('audio export ');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/source.mp4';
      // A short track starts half a second into the recording.
      await _run('ffmpeg', [
        '-f',
        'lavfi',
        '-i',
        'color=black:s=160x90:r=30:d=2',
        '-itsoffset',
        '0.5',
        '-f',
        'lavfi',
        '-i',
        'aevalsrc=0.16*sin(2*PI*240*t)|0.13*sin(2*PI*360*t):s=44100:d=0.75',
        '-c:a',
        'aac',
        '-c:v',
        'libx264',
        '-preset',
        'ultrafast',
        path,
      ]);
      final engine = _engine(fast: false);
      final video = await engine.probe(path);
      final slow = TimePlan([
        TimePass(
          from: Duration.zero,
          to: _ms(1500),
          start: Duration.zero,
          end: _ms(3000),
          initial: .5,
          finalRate: .5,
        ),
      ]);
      final cue = SoundCue(
        samples: _tone(720, 960),
        start: _ms(900),
        end: _ms(1500),
        duck: .75,
      );
      for (final (format, timing, mix) in [
        (AudioFormat.mp3, null, null),
        (AudioFormat.wav, slow, AudioMix([cue])),
        (AudioFormat.mp3, slow, AudioMix([cue], sourceMuted: true)),
      ]) {
        final result = '${folder.path}/${mix?.sourceMuted}.${format.name}';
        final duration = timing?.duration ?? _ms(1500);
        try {
          await engine
              .encode(
                video: video,
                start: _ms(250),
                end: _ms(1750),
                plan: ExportPlan.forAudio(
                  format: format,
                  duration: duration,
                  hasAudio: true,
                )!,
                outputPath: result,
                audio: mix,
                timing: timing,
              )
              .result;
        } on VideoEncodingFailure catch (error) {
          fail(error.diagnostics);
        }
        final probe = await _run('ffprobe', [
          '-show_entries',
          'stream=codec_name,channels,sample_rate,bit_rate',
          '-of',
          'json',
          result,
        ]);
        final stream =
            (jsonDecode(utf8.decode(probe))['streams'] as List).single;
        expect(
          stream['codec_name'],
          format == AudioFormat.mp3 ? 'mp3' : 'pcm_s16le',
        );
        expect(stream['channels'], 2);
        expect(stream['sample_rate'], '48000');
        expect(stream['bit_rate'], '${format.bitRate}');
        final pcm = Int16List.sublistView(
          await _run('ffmpeg', ['-i', result, '-f', 's16le', '-']),
        );
        expect(pcm.length ~/ 2, audioFrame(duration));
        for (var ch = 0; ch < 2; ch++) {
          final hz = ch == 0 ? 240 : 360;
          final level = ch == 0 ? .16 : .13;
          void check(int ms, int frequency, double expected) {
            expect(
              _amplitude(pcm, audioFrame(_ms(ms)), ch, frequency),
              closeTo(expected, .012),
              reason: '$result at $ms ms on channel $ch, $frequency Hz',
            );
          }

          if (mix == null) {
            check(50, hz, 0);
            check(400, hz, level);
            check(1200, hz, 0);
          } else {
            check(700, hz ~/ 2, mix.sourceMuted ? 0 : level);
            check(1100, hz ~/ 2, mix.sourceMuted ? 0 : level * .25);
            check(1100, ch == 0 ? 720 : 960, 6000 / 32768);
            check(1600, ch == 0 ? 720 : 960, 0);
            check(2200, hz ~/ 2, 0);
          }
        }
      }
      expect(folder.listSync().whereType<Directory>(), isEmpty);
    },
  );

  test(
    'a stretched beep stays continuous with or without original audio',
    () async {
      final folder = await Directory.systemTemp.createTemp('source mute ');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/source.mp4';
      await _run('ffmpeg', [
        '-f',
        'lavfi',
        '-i',
        'color=black:s=640x360:r=30:d=2',
        '-f',
        'lavfi',
        '-i',
        'aevalsrc=0.16*sin(2*PI*300*t):s=48000:d=2',
        '-c:a',
        'aac',
        '-c:v',
        'libx264',
        '-preset',
        'ultrafast',
        path,
      ]);
      final engine = _engine(fast: false);
      final video = await engine.probe(path);
      expect(video.hasAudio, isTrue);
      final beep = buildSoundPack().singleWhere(
        (s) => s.id == SoundSource.censorId,
      );
      final layer = Caption(
        id: 1,
        text: beep.label,
        soundId: beep.id,
        soundDuration: beep.duration,
        start: _ms(500),
        end: _ms(1500),
        duck: SoundSource.defaultDuck(beep.id),
      ).trimTo(_ms(500), _ms(1750));
      for (final (name, muted, withBeep) in [
        ('silent', true, false),
        ('beep only', true, true),
        ('censored word', false, true),
      ]) {
        final result = '${folder.path}/$name.mp4';
        final mix = soundTrack(
          [if (withBeep) layer],
          {beep.id: beep},
          sourceMuted: muted,
        );
        final end = video.duration;
        final plan = VideoEngine.planExport(
          video,
          end,
          sourceMuted: muted,
          addedSound: withBeep,
        )!;
        await engine
            .encode(
              video: video,
              start: Duration.zero,
              end: end,
              plan: plan,
              outputPath: result,
              audio: mix,
              timing: muted && withBeep
                  ? TimePlan([
                      TimePass(
                        from: Duration.zero,
                        to: end,
                        start: Duration.zero,
                        end: end,
                        mode: PassMode.reverse,
                      ),
                    ])
                  : null,
            )
            .result;
        expect((await engine.probe(result)).hasAudio, withBeep, reason: name);
        if (!withBeep) continue;
        final pcm = Int16List.sublistView(
          await _run('ffmpeg', [
            '-i',
            result,
            '-map',
            '0:a:0',
            '-ac',
            '2',
            '-ar',
            '48000',
            '-f',
            's16le',
            '-',
          ]),
        );
        for (final ms in [200, 520, 950, 1450, 1620, 1850]) {
          final inside = ms >= 500 && ms < 1750;
          for (var ch = 0; ch < 2; ch++) {
            final offset = audioFrame(_ms(ms));
            expect(
              _amplitude(pcm, offset, ch, 1000),
              closeTo(inside ? .19 : 0, .012),
              reason: '$name at $ms ms',
            );
            expect(
              _amplitude(pcm, offset, ch, 300),
              closeTo(muted || inside ? 0 : .16 / math.sqrt2, .012),
              reason: '$name at $ms ms',
            );
          }
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final scenario in [
    (
      name: 'two-pass with text and ducking',
      start: 1200,
      bed: true,
      text: true,
    ),
    (
      name: 'silent clip trimmed inside a sound',
      start: 1900,
      bed: false,
      text: false,
    ),
    (name: 'fast export with ducking', start: 900, bed: true, text: false),
  ]) {
    test(
      'sound export preserves stereo and cue placement, ${scenario.name}',
      () => _exercise(
        start: _ms(scenario.start),
        bed: scenario.bed,
        text: scenario.text,
      ),
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}

Duration _ms(int n) => Duration(milliseconds: n);

VideoEngine _engine({required bool fast}) {
  const encoder = String.fromEnvironment(
    'SOUND_TEST_FFMPEG',
    defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
  );
  final bin = File(encoder).parent.absolute.path;
  return VideoEngine.withTools(
    ffmpeg: '$bin/ffmpeg.exe',
    ffprobe: '$bin/ffprobe.exe',
    hardware: fast ? null : HardwareSupport.none,
  );
}

// Measure the amplitude at a single frequency over a 100 ms window.
double _amplitude(Int16List pcm, int offset, int channel, int hz) {
  const count = 4800;
  double re = 0, im = 0;
  for (var i = 0; i < count; i++) {
    final sample = pcm[2 * (offset + i) + channel] / 32768;
    final phase = 2 * math.pi * hz * i / 48000;
    re += sample * math.cos(phase);
    im += sample * math.sin(phase);
  }
  return 2 * math.sqrt(re * re + im * im) / count;
}

Future<Uint8List> _run(String tool, List<String> args) async {
  final result = await Process.run(tool, [
    '-v',
    'error',
    ...args,
  ], stdoutEncoding: null);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout as Uint8List;
}

// Different frequencies identify the source offset, the two overlapping
// cues and the stereo channels even after lossy AAC encoding.
Int16List _tone(int left, int right, {bool change = false}) {
  final frames = audioFrame(_ms(1400));
  final pcm = Int16List(frames * 2);
  for (var i = 0; i < frames; i++) {
    final phase = i * 2 * math.pi / 48000;
    final shift = !change
        ? 0
        : i < 19200
        ? 480
        : i < 38400
        ? 0
        : 120;
    pcm[i * 2] = (6000 * math.sin((left + shift) * phase)).round();
    pcm[i * 2 + 1] = (6000 * math.sin((right + shift) * phase)).round();
  }
  return pcm;
}

Future<void> _exercise({
  required Duration start,
  required bool bed,
  required bool text,
}) async {
  final folder = await Directory.systemTemp.createTemp('sound export ');
  addTearDown(() => folder.delete(recursive: true));
  final source = '${folder.path}/source.mp4';
  final result = '${folder.path}/out.mp4';
  await _run('ffmpeg', [
    '-f',
    'lavfi',
    '-i',
    'color=black:s=640x360:r=30:d=4',
    if (bed) ...[
      '-f',
      'lavfi',
      '-i',
      'aevalsrc=0.16*sin(2*PI*240*t)|0.13*sin(2*PI*360*t):s=44100:d=4',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
    ],
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    source,
  ]);
  final fast = bed && !text;
  final engine = _engine(fast: fast);
  final video = await engine.probe(source);
  expect(video.hasAudio, bed);
  final encoder = (await engine.hardware).encoder ?? HevcEncoder.x265;
  final plan = ExportPlan(
    width: 640,
    height: 360,
    frameRate: 30,
    videoBitRate: 800000,
    audioBitRate: 160000,
    encoder: encoder,
  );
  final end = _ms(3300);
  final passes = <int>{};
  final encoders = <HevcEncoder?>{};
  final task = engine.encode(
    video: video,
    start: start,
    end: end,
    plan: plan,
    outputPath: result,
    audio: AudioMix([
      SoundCue(
        samples: _tone(720, 960, change: true),
        start: _ms(1600),
        end: _ms(2600),
        offset: _ms(400),
        duck: .7,
      ),
      SoundCue(
        samples: _tone(1680, 1920),
        start: _ms(2100),
        end: _ms(2900),
        gain: .5,
        duck: .35,
      ),
    ]),
    overlays: captionOverlays(
      layers: [
        if (text)
          Caption(
            id: 1,
            text: 'GG!',
            color: const Color(0xffffffff),
            background: const Color(0xffffffff),
            shadow: false,
            start: _ms(1800),
            end: _ms(2400),
          ),
      ],
      start: start,
      end: end,
      plan: plan,
    ),
    onProgress: (p) {
      passes.add(p.pass);
      encoders.add(p.plan?.encoder);
    },
  );
  try {
    await task.result;
  } on VideoEncodingFailure catch (e) {
    fail(e.diagnostics);
  }
  expect(encoders, {encoder});
  expect(passes, encoder.isHardware ? {1} : {1, 2});
  if (fast) stdout.writeln('Sound export used ${encoder.codec}.');
  final probe = await _run('ffprobe', [
    '-show_entries',
    'stream=codec_name,start_time,duration,channels,sample_rate',
    '-of',
    'json',
    result,
  ]);
  final streams = jsonDecode(utf8.decode(probe))['streams'] as List;
  expect(streams.map((s) => s['codec_name']), ['hevc', 'aac']);
  expect(streams[1]['channels'], 2);
  expect(streams[1]['sample_rate'], '48000');
  for (final s in streams) {
    expect(double.parse(s['start_time']), closeTo(0, .001));
    expect(
      double.parse(s['duration']),
      closeTo((end - start).inMilliseconds / 1000, .002),
    );
  }
  if (text) {
    final pixel = await _run('ffmpeg', [
      '-i',
      result,
      '-ss',
      '0.9',
      '-vf',
      'crop=2:2,extractplanes=y',
      '-frames:v',
      '1',
      '-f',
      'rawvideo',
      '-',
    ]);
    expect(pixel, hasLength(4));
    expect(pixel, everyElement(greaterThan(210)));
  }
  final bytes = await _run('ffmpeg', [
    '-i',
    result,
    '-map',
    '0:a:0',
    '-f',
    's16le',
    '-',
  ]);
  final pcm = Int16List.sublistView(bytes);
  final expected = audioFrame(end - start);
  expect(pcm.length ~/ 2, inInclusiveRange(expected, expected + 1023));

  // Measure 100 ms windows away from the attack and release. Each tone
  // completes a whole number of cycles, so the other tones cancel out.
  void check(int ms, {double level = 1, int first = 0, bool second = false}) {
    final offset = audioFrame(_ms(ms) - start);
    for (var ch = 0; ch < 2; ch++) {
      void tone(int hz, double amplitude) {
        expect(
          _amplitude(pcm, offset, ch, hz),
          closeTo(amplitude, .012),
          reason: '$encoder at $ms ms, channel $ch, $hz Hz',
        );
      }

      tone(ch == 0 ? 240 : 360, bed ? (ch == 0 ? .16 : .13) * level : 0);
      tone(720 + 240 * ch, first == 720 ? 6000 / 32768 : 0);
      tone(840 + 240 * ch, first == 840 ? 6000 / 32768 : 0);
      tone(1680 + 240 * ch, second ? 3000 / 32768 : 0);
    }
  }

  if (bed) {
    check(1300);
    check(1800, level: .3, first: 720);
  } else {
    check(1900, first: 720);
  }
  check(2200, level: .3, first: 840, second: true);
  check(2700, level: .65, second: true);
  check(3100);
  expect(folder.listSync().whereType<Directory>(), isEmpty);
}
