import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

// The bundled encoder only needs its own runtime. An independent, full
// FFmpeg installation generates the source and decodes the exported MP4.
const _encoder = String.fromEnvironment(
  'SOUND_TEST_FFMPEG',
  defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
);
const _generator = String.fromEnvironment(
  'SOUND_TEST_GENERATOR',
  defaultValue: 'ffmpeg',
);

String _probe(String ffmpeg) => ffmpeg.replaceFirst(
  RegExp(r'ffmpeg(?=(\.exe)?$)', caseSensitive: false),
  'ffprobe',
);

Duration _ms(int n) => Duration(milliseconds: n);

Caption _edit(TimeEdit edit, {int from = 1000, int to = 1800}) => Caption(
  id: from,
  text: edit.kind.label,
  start: _ms(from),
  end: _ms(to),
  timing: edit,
);

List<int> _range(int from, int to) => [for (var i = from; i < to; i++) i];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group(
    'Time export',
    _cases,
    skip: !const bool.fromEnvironment('PAM_TEST_TIME_EXPORT'),
  );
}

void _cases() {
  late Directory work;
  late VideoEngine engine;
  late VideoInfo source, silent;
  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('time export ');
    await _generate(work);
    engine = VideoEngine.withTools(
      ffmpeg: File(_encoder).absolute.path,
      ffprobe: File(_probe(_encoder)).absolute.path,
      hardware: HardwareSupport.none,
    );
    source = await engine.probe('${work.path}/source.mp4');
    silent = await engine.probe('${work.path}/silent.mp4');
    expect(source.hasAudio, isTrue);
    expect(silent.hasAudio, isFalse);
  });
  tearDownAll(() => work.delete(recursive: true));

  // Frames 18..65 survive the trim. Most edits only touch frames 30..53.
  // Build the expected sequence without using the time map.
  void verify(
    String name,
    List<Caption> edits,
    List<int> middle, {
    bool bed = true,
    bool mix = false,
    bool fullTrim = false,
    List<(int, int)> tones = const [],
  }) {
    test(name, () async {
      final input = bed ? source : silent;
      final output = '${work.path}/$name.mp4';
      final expected = [
        if (!fullTrim) ..._range(18, 30),
        ...middle,
        if (!fullTrim) ..._range(54, 66),
      ];
      final start = _ms(600), end = _ms(2200);
      final map = TimeMap(layers: edits, start: start, end: end);
      expect(map.duration, _ms(expected.length * 1000 ~/ 30));
      final clock = PlaybackClock(map, 30);
      expect(
        List.generate(expected.length, (i) => clock.sample(i).index),
        expected,
        reason: 'The live player must request the same source sequence as the export.',
      );
      final plan = ExportPlan.forClip(
        duration: map.duration,
        frameSize: input.frameSize,
        frameRate: input.averageFrameRate,
        hasAudio: bed || mix,
      )!;
      final task = engine.encode(
        video: input,
        start: start,
        end: end,
        outputPath: output,
        plan: plan,
        timing: map.plan,
        audio: mix ? _mix() : null,
      );
      try {
        await task.result;
      } on VideoEncodingFailure catch (e) {
        fail(e.diagnostics);
      }
      await _verifyStreams(output, expected.length, audio: bed || mix);
      final ramp = edits.first.timing!.kind == TimeKind.speedRamp;
      await _verifyFrames(output, expected, ramp: ramp);
      if (!bed && !mix) return;
      final pcm = Int16List.sublistView(
        await _run(_generator, [
          '-i',
          output,
          '-map',
          '0:a:0',
          '-f',
          's16le',
          '-',
        ]),
      );
      final count = expected.length * 1600;
      expect(pcm.length ~/ 2, inInclusiveRange(count, count + 1023));
      if (bed) {
        if (!fullTrim) {
          _checkTone(pcm, 150, 300, .16);
          _checkTone(pcm, map.duration.inMilliseconds - 200, 500, .16);
        }
        if (ramp) {
          // The two 100 ms windows have mean speeds .625 and 1.3125.
          expect(_cycles(pcm, 450), closeTo(300 * .625 * .1, 2));
          expect(_cycles(pcm, 1000), closeTo(500 * 1.3125 * .1, 2));
        }
        for (final (ms, hz) in tones) {
          if (hz == 0) {
            final samples = pcm.sublist(ms * 96, (ms + 100) * 96);
            expect(
              samples,
              everyElement(inInclusiveRange(-300, 300)),
              reason: 'Expected silence at $ms ms',
            );
          } else {
            _checkTone(pcm, ms, hz, .16);
          }
        }
      }
      if (mix) {
        // The cue starts beyond the original trim length. It should sound
        // once, unchanged, on the output clock, including the ducking.
        _checkTone(pcm, 550, 1200, 0);
        _checkTone(pcm, 1350, 1200, 0);
        _checkTone(pcm, 2150, 1200, 6000 / 32768);
        _checkTone(pcm, 2150, 1600, 6000 / 32768, channel: 1);
        _checkTone(pcm, 2150, 300, bed ? .08 : 0);
        _checkTone(pcm, 2500, 1200, 0);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  final forward = _range(30, 54);
  final backward = forward.reversed.toList();
  verify(
    'Reverse',
    [_edit(const TimeEdit(kind: TimeKind.reverse))],
    backward,
    tones: [(550, 500), (950, 300)],
  );
  verify(
    'Reverse clipped to the entire trim',
    [_edit(const TimeEdit(kind: TimeKind.reverse), from: 200, to: 2400)],
    _range(18, 66).reversed.toList(),
    tones: [(150, 500), (1350, 300)],
    fullTrim: true,
  );
  verify(
    'Boomerang with a stereo cue',
    [_edit(const TimeEdit(kind: TimeKind.boomerang))],
    [...forward, ...backward, ...forward],
    tones: [(550, 300), (1350, 500), (1750, 300), (2500, 500)],
    mix: true,
  );
  verify(
    'Replay',
    [_edit(const TimeEdit(kind: TimeKind.replay))],
    [...forward, ...forward],
    tones: [(950, 500), (1350, 300), (1750, 500)],
  );
  verify(
    'Stutter with muted source audio',
    [
      _edit(
        const TimeEdit(kind: TimeKind.stutter, repeats: 4, muteAudio: true),
        to: 1200,
      ),
    ],
    [for (var i = 0; i < 4; i++) ..._range(30, 36), ..._range(36, 54)],
    tones: [(450, 0), (1050, 0), (1250, 300)],
  );
  verify(
    'Freeze replaces the selected range',
    [_edit(TimeEdit(kind: TimeKind.freezeFrame, hold: _ms(600)))],
    List.filled(18, 30),
    tones: [(550, 0), (850, 0)],
  );
  verify(
    'Slow motion',
    [_edit(const TimeEdit(kind: TimeKind.slowMotion, speed: .5))],
    [for (var i = 0; i < 48; i++) 30 + i ~/ 2],
    tones: [(550, 150), (1450, 250)],
  );
  verify(
    'Speed up',
    [_edit(const TimeEdit(kind: TimeKind.speedUp, speed: 2))],
    [for (var i = 0; i < 12; i++) 30 + 2 * i],
    tones: [(450, 600), (650, 1000)],
  );
  verify(
    'Linear speed ramp',
    [_edit(const TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 1.5))],
    // Integral of the instantaneous speed .5 + t / 24, in frame units.
    [for (var i = 0; i < 24; i++) 30 + (.5 * i + i * i / 48).floor()],
  );
  verify(
    'Adjacent slow and reverse edits on silent input',
    [
      _edit(const TimeEdit(kind: TimeKind.slowMotion, speed: .5), to: 1400),
      _edit(const TimeEdit(kind: TimeKind.reverse), from: 1400),
    ],
    [for (var i = 0; i < 24; i++) 30 + i ~/ 2, ..._range(42, 54).reversed],
    bed: false,
  );
  verify(
    'Cue on silent input',
    [_edit(const TimeEdit(kind: TimeKind.boomerang))],
    [...forward, ...backward, ...forward],
    bed: false,
    mix: true,
  );

  test(
    'disk backed reverse and repeats preserve every pass and clean up',
    () async {
      final edits = [
        _edit(const TimeEdit(kind: TimeKind.reverse), from: 0, to: 800),
        _edit(const TimeEdit(kind: TimeKind.boomerang), from: 800, to: 1600),
        _edit(const TimeEdit(kind: TimeKind.replay), from: 1600, to: 2400),
      ];
      final map = TimeMap(layers: edits, start: Duration.zero, end: _ms(3000));
      // Exercise the UHD routing decision with a small grayscale fixture.
      final graph = TimeFilters(map.plan!).video('30', 30, pixels: 3840 * 2160);
      expect('pamloop='.allMatches(graph), hasLength(3));
      final file = '${work.path}/scratch-test.mp4';
      final job = await Process.run(File(_encoder).absolute.path, [
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-i',
        'silent.mp4',
        '-filter_complex',
        '[0:v]fps=30,$graph[out]',
        '-map',
        '[out]',
        '-c:v',
        'libx265',
        '-preset',
        'ultrafast',
        '-crf',
        '16',
        file,
      ], workingDirectory: work.path);
      expect(job.exitCode, 0, reason: job.stderr.toString());
      expect(work.listSync().where((f) => f.path.endsWith('.yuv')), isEmpty);
      await _verifyFrames(file, [
        ..._range(0, 24).reversed,
        ..._range(24, 48),
        ..._range(24, 48).reversed,
        ..._range(24, 48),
        ..._range(48, 72),
        ..._range(48, 90),
      ], ramp: false);
    },
  );
}

Future<Uint8List> _run(String tool, List<String> arguments) async {
  final result = await Process.run(tool, [
    '-v',
    'error',
    ...arguments,
  ], stdoutEncoding: null);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout as Uint8List;
}

Future<void> _generate(Directory work) async {
  // Eight grayscale bars encode the source frame number in binary.
  // Switch tones exactly halfway through the edited section.
  final source = '${work.path}/source.mp4';
  await _run(_generator, [
    '-f',
    'lavfi',
    '-i',
    'nullsrc=size=320x180:rate=30:duration=3,'
        "geq=lum='24+190*mod(floor(N/pow(2,floor(X/40))),2)':cb=128:cr=128",
    '-f',
    'lavfi',
    '-i',
    "aevalsrc='0.16*sin(2*PI*if(lt(t,1.4),300,500)*t)|"
        "0.13*sin(2*PI*if(lt(t,1.4),400,600)*t)':s=48000:d=3",
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-g',
    '30',
    '-c:a',
    'aac',
    '-b:a',
    '192k',
    source,
  ]);
  await _run(_generator, [
    '-i',
    source,
    '-map',
    '0:v:0',
    '-c',
    'copy',
    '${work.path}/silent.mp4',
  ]);
}

Future<void> _verifyStreams(
  String output,
  int count, {
  required bool audio,
}) async {
  final data = await _run(_probe(_generator), [
    '-show_entries',
    'stream=codec_name,start_time,duration,channels,sample_rate:'
        'frame=media_type,best_effort_timestamp_time',
    '-of',
    'json',
    output,
  ]);
  final probe = jsonDecode(utf8.decode(data));
  final streams = probe['streams'] as List;
  expect(streams.map((s) => s['codec_name']), ['hevc', if (audio) 'aac']);
  if (audio) {
    expect(streams[1]['channels'], 2);
    expect(streams[1]['sample_rate'], '48000');
  }
  for (final stream in streams) {
    expect(double.parse(stream['start_time']), closeTo(0, .001));
    expect(double.parse(stream['duration']), closeTo(count / 30, .002));
  }
  final frames = (probe['frames'] as List).where(
    (f) => f['media_type'] == 'video',
  );
  expect(frames, hasLength(count));
  for (final (i, frame) in frames.indexed) {
    expect(
      double.parse(frame['best_effort_timestamp_time']),
      closeTo(i / 30, .00001),
    );
  }
}

Future<void> _verifyFrames(
  String output,
  List<int> expected, {
  required bool ramp,
}) async {
  final rows = await _run(_generator, [
    '-i',
    output,
    '-vf',
    'crop=320:2:0:88,extractplanes=y',
    '-fps_mode',
    'passthrough',
    '-f',
    'rawvideo',
    '-',
  ]);
  expect(rows, hasLength(expected.length * 640));
  for (final (i, number) in expected.indexed) {
    var actual = 0;
    for (var bit = 0; bit < 8; bit++) {
      if (rows[i * 640 + bit * 40 + 20] > 128) actual |= 1 << bit;
    }
    final tolerance = ramp && i >= 12 && i < expected.length - 12 ? 1 : 0;
    expect(actual, closeTo(number, tolerance), reason: 'Output frame $i');
  }
}

AudioMix _mix() {
  final pcm = Int16List(300 * 96);
  for (var i = 0; i < pcm.length ~/ 2; i++) {
    final angle = 2 * math.pi * i / 48000;
    pcm[2 * i] = (6000 * math.sin(1200 * angle)).round();
    pcm[2 * i + 1] = (6000 * math.sin(1600 * angle)).round();
  }
  return AudioMix([
    SoundCue(samples: pcm, start: _ms(2100), end: _ms(2400), duck: .5),
  ]);
}

// A ramp changes pitch continuously, so count positive crossings instead
// of testing a single frequency. Hysteresis avoids counting small AAC noise.
int _cycles(Int16List pcm, int ms) {
  var armed = false, count = 0;
  for (var i = ms * 96; i < (ms + 100) * 96; i += 2) {
    if (pcm[i] < -1000) armed = true;
    if (armed && pcm[i] > 1000) {
      armed = false;
      count++;
    }
  }
  return count;
}

// Measure a single frequency over 100 ms, independent of phase and AAC delay.
void _checkTone(
  Int16List pcm,
  int ms,
  int hz,
  double expected, {
  int channel = 0,
}) {
  double re = 0, im = 0;
  for (var i = 0; i < 4800; i++) {
    final sample = pcm[2 * (ms * 48 + i) + channel] / 32768;
    final phase = 2 * math.pi * i * hz / 48000;
    re += sample * math.cos(phase);
    im += sample * math.sin(phase);
  }
  expect(
    math.sqrt(re * re + im * im) / 2400,
    closeTo(expected, .018),
    reason: '$hz Hz at $ms ms on channel $channel',
  );
}
