// See docs/effects-export-benchmark.md. The default test needs no hardware.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_frame.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _duration = Duration(seconds: 2);
const _fps = 60;
const _frames = 120;
const _small = bool.fromEnvironment('PAM_EFFECTS_720');
const _width = _small ? 1280 : 1920;
const _height = _small ? 720 : 1080;
const _stack = [
  EffectKind.smoothZoom,
  EffectKind.shake,
  EffectKind.rgbSplit,
  EffectKind.neonGlow,
];

enum _Case {
  baseline([]),
  light([EffectKind.blackAndWhite]),
  motion([EffectKind.smoothZoom]),
  stack(_stack),
  pulse(_stack);

  const _Case(this.effects);
  final List<EffectKind> effects;

  List<Caption> get layers => [
    for (final (id, effect) in effects.indexed)
      Caption(
        id: id + 1,
        text: effect.label,
        start: this == pulse
            ? const Duration(milliseconds: 750)
            : Duration.zero,
        end: this == pulse ? const Duration(milliseconds: 1250) : _duration,
        effect: effect,
        intensity: effect.defaultIntensity,
      ),
  ];
}

void main() {
  test('the export matrix includes a clean baseline and timed effects', () {
    for (final mode in _Case.values) {
      final track = EffectFrame.track(mode.layers, _width / _height);
      if (mode == _Case.baseline) {
        expect(track, isNull);
        continue;
      }
      final active = [
        for (var i = 0; i < _frames; i++)
          if (track!.sample(Duration(microseconds: (i * 1e6 / _fps).round())) !=
              null)
            i,
      ];
      expect(
        active,
        mode == _Case.pulse
            ? List.generate(30, (i) => i + 45)
            : List.generate(_frames, (i) => i),
      );
      expect(track!.sample(_duration), isNull);
    }
  });

  if (const bool.fromEnvironment('PAM_BENCHMARK_EFFECTS')) {
    test(
      'measure the production HEVC export paths',
      _benchmark,
      timeout: const Timeout(Duration(minutes: 30)),
    );
  }
}

Future<String> _run(String tool, List<String> args) async {
  final result = await Process.run(tool, args);
  if (result.exitCode != 0) fail('$tool failed: ${result.stderr}');
  return result.stdout as String;
}

Future<void> _benchmark() async {
  final bin = Directory('build/windows/x64/ffmpeg-runtime/runtime/bin')
      .absolute;
  final ffmpeg = File.fromUri(bin.uri.resolve('ffmpeg.exe')).path;
  final ffprobe = File.fromUri(bin.uri.resolve('ffprobe.exe')).path;
  final filters = await _run(ffmpeg, ['-hide_banner', '-filters']);
  expect(
    filters,
    contains(RegExp(r'\bpamfx\b')),
    reason: 'Rebuild the runtime',
  );
  final root = await Directory('build/effects-export-lab')
      .create(recursive: true);
  final dir = await root.createTemp('${_height}p-');
  final source = File.fromUri(dir.uri.resolve('source.mp4'));
  final results = File.fromUri(dir.uri.resolve('runs.csv'));
  final summary = File.fromUri(dir.uri.resolve('summary.csv'));
  stdout.writeln('Results: ${results.absolute.path}');
  stdout.writeln((await _run(ffmpeg, ['-version'])).split('\n').first);
  stdout.writeln((await _run('ffmpeg', ['-version'])).split('\n').first);
  await _run('ffmpeg', [
    '-v',
    'error',
    '-nostdin',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=size=${_width}x$_height:rate=$_fps',
    '-frames:v',
    '$_frames',
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-crf',
    '17',
    source.path,
  ]);

  // Observe real process arguments, including any fallback or retry.
  final commands = <List<String>>[];
  final engine = VideoEngine.withTools(
    ffmpeg: ffmpeg,
    ffprobe: ffprobe,
    startEncodeProcess: (exe, args, {workingDirectory}) {
      if (workingDirectory != null) {
        final graph = args.indexOf('-/filter_complex');
        commands.add([
          ...args,
          if (graph >= 0)
            File('$workingDirectory/${args[graph + 1]}').readAsStringSync(),
        ]);
      }
      return Process.start(exe, args, workingDirectory: workingDirectory);
    },
  );
  final video = await engine.probe(source.absolute.path);
  final hardware = await engine.hardware;
  const x265Only = bool.fromEnvironment('PAM_EFFECTS_X265_ONLY');
  if (!x265Only) {
    expect(
      hardware.encoder,
      HevcEncoder.nvenc,
      reason: 'Set PAM_EFFECTS_X265_ONLY=true on machines without NVENC',
    );
  }
  stdout.writeln(
    'Detected ${hardware.decoder}, ${hardware.encoder}, ${hardware.features}',
  );
  await results.writeAsString(
    'codec,decode,scale_cuda,mode,run,frames,wall_us,fps,bytes\n',
  );
  await summary.writeAsString(
    'codec,mode,median_ms,median_fps,wall_change_percent\n',
  );
  for (final codec in [if (!x265Only) HevcEncoder.nvenc, HevcEncoder.x265]) {
    final plan = VideoEngine.planTikTokExport(
      video: video,
      duration: _duration,
      encoder: codec,
    )!;
    expect((plan.width, plan.height, plan.frameRate), (_width, _height, _fps));
    final modes = _Case.values;
    final times = {for (final mode in modes) mode: <int>[]};
    final rounds = [
      [_Case.baseline, _Case.stack], // Untimed warm-up of both frame paths.
      modes,
      modes.reversed,
      [...modes.skip(2), ...modes.take(2)],
    ];
    List<int>? baseline;
    for (final (round, order) in rounds.indexed) {
      for (final mode in order) {
        final file = File.fromUri(
          dir.uri.resolve('${codec.name}-$round-${mode.name}.mp4'),
        );
        final layers = mode.layers;
        commands.clear();
        final timer = Stopwatch()..start();
        final task = engine.encode(
          video: video,
          start: Duration.zero,
          end: _duration,
          outputPath: file.path,
          plan: plan,
          effects: EffectFrame.track(layers, plan.width / plan.height),
        );
        try {
          await task.result;
        } on VideoEncodingFailure catch (error) {
          fail(error.diagnostics);
        }
        timer.stop();
        final us = timer.elapsedMicroseconds;
        expect(commands, hasLength(1), reason: 'Unexpected retry or fallback');
        final args = commands.single;
        expect(args[args.indexOf('-c:v') + 1], codec.codec);
        expect(args.any((s) => s.contains('pamfx')), mode != _Case.baseline);
        await _verify(file);
        if (round == 0) continue;
        if (round == 1) {
          final frame = await _midpoint(file);
          if (mode == _Case.baseline) {
            baseline = frame;
          } else {
            var delta = 0;
            for (var i = 0; i < frame.length; i++) {
              delta += (frame[i] - baseline![i]).abs();
            }
            expect(delta / frame.length, greaterThan(1), reason: mode.name);
          }
        }
        final hw = args.indexOf('-hwaccel');
        times[mode]!.add(us);
        final row = [
          codec.codec,
          hw < 0 ? 'cpu' : args[hw + 1],
          args.any((s) => s.contains('scale_cuda')),
          mode.name,
          round,
          _frames,
          us,
          (_frames * 1e6 / us).toStringAsFixed(2),
          await file.length(),
        ].join(',');
        stdout.writeln(row);
        await results.writeAsString('$row\n', mode: FileMode.append);
      }
    }
    for (final samples in times.values) {
      expect(samples, hasLength(3));
      samples.sort();
    }
    for (final mode in modes) {
      final median = times[mode]![1];
      final change = 100 * (median / times[_Case.baseline]![1] - 1);
      final row = [
        codec.codec,
        mode.name,
        (median / 1000).toStringAsFixed(1),
        (_frames * 1e6 / median).toStringAsFixed(2),
        change.toStringAsFixed(1),
      ].join(',');
      stdout.writeln(row);
      await summary.writeAsString('$row\n', mode: FileMode.append);
    }
  }
}

// An independent full FFmpeg counts decoded frames and checks for a visible
// change at one second, inside both the continuous and short intervals.
Future<void> _verify(File file) async {
  final probe = await _run('ffprobe', [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-count_frames',
    '-show_entries',
    'stream=codec_name,width,height,avg_frame_rate,nb_read_frames',
    '-of',
    'json',
    file.path,
  ]);
  final stream = (jsonDecode(probe)['streams'] as List).single;
  expect(stream['codec_name'], 'hevc');
  expect(stream['nb_read_frames'], '$_frames');
  expect(stream['width'], _width);
  expect(stream['height'], _height);
  expect(stream['avg_frame_rate'], '$_fps/1');
}

Future<List<int>> _midpoint(File file) async {
  final result = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-nostdin',
    '-ss',
    '1',
    '-i',
    file.path,
    '-frames:v',
    '1',
    '-vf',
    'scale=64:36',
    '-pix_fmt',
    'rgb24',
    '-f',
    'rawvideo',
    '-',
  ], stdoutEncoding: null);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  final frame = result.stdout as List<int>;
  expect(frame, hasLength(64 * 36 * 3));
  return frame;
}
