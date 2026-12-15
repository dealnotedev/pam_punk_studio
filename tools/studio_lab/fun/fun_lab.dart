// Run from the project root. See docs/studio-fun-lab.md.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'preset.dart';
import 'scene.dart';

const root = 'build/studio_lab/fun';
const compact = 'build/windows/x64/runner/Release/ffmpeg/bin/ffmpeg.exe';
const system = 'ffmpeg';
const source = [
  '-f',
  'rawvideo',
  '-pixel_format',
  'yuv420p',
  '-video_size',
  '${width}x$height',
  '-framerate',
  '$fps',
  '-i',
  'scene.yuv',
];
final bed = tone(frames * stride, hit: false);
final hit = tone(rate ~/ 3, hit: true);
final baseline = Cue('baseline', beat);
final edges = [Cue('first', 0, hold: 2), Cue('last', frames - 1, hold: 1)];

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

void checkModel() {
  for (final cue in [punch, hang, ...edges]) {
    final pcm = cue.mix(null, hit);
    check(pcm.length == cue.outputFrames * stride, 'Audio length');
    check(pcm.take(cue.hitSample).every((s) => s == 0), 'Early hit');
    if (cue.sound == null) check(pcm.every((s) => s == 0), 'Hit disabled');
    final visits = List.filled(frames, 0);
    for (var n = cue.outputFrames - 1; n >= 0; n--) {
      visits[cue.sourceFrame(n)]++;
      check(cue.zoom(n) >= 1 && cue.zoom(n) <= 2, 'Zoom bounds');
    }
    for (var n = 0; n < frames; n++) {
      check(visits[n] == (n == cue.at ? 1 + cue.hold : 1), 'Frame $n');
    }
  }
  final edited = Cue('muted', beat, hold: hang.hold, camera: hang.camera);
  check(edited.video == hang.video, 'Muting must retain camera and timing');
  final pcm = edited.mix(bed, hit);
  check(
    pcm[hang.hitSample + hang.silence + 1] == bed[hang.hitSample + 1],
    'Bed moved by the wrong number of samples',
  );
  for (final at in [-1, frames]) {
    try {
      Cue('invalid', at);
      throw StateError('Out-of-range anchor accepted');
    } on RangeError {
      // Expected.
    }
  }
}

Uint8List run(String binary, List<String> args) {
  final process = Process.runSync(
    binary,
    ['-hide_banner', '-v', 'error', ...args],
    stdoutEncoding: null,
    workingDirectory: root,
  );
  if (process.exitCode != 0) {
    throw StateError('$binary ${args.join(' ')}\n${process.stderr}');
  }
  return process.stdout as Uint8List;
}

List<String> hashes(List<String> input) {
  final output = run(system, [
    ...input,
    '-map',
    '0:v:0',
    '-threads',
    '1',
    '-fps_mode',
    'passthrough',
    '-f',
    'framemd5',
    '-',
  ]);
  return const LineSplitter()
      .convert(utf8.decode(output))
      .where((line) => !line.startsWith('#'))
      .map((line) => line.split(',').last.trim())
      .toList();
}

Map<String, Object> validate(Cue cue, String path, List<String> original) {
  final probe = run('ffprobe', [
    '-show_entries',
    'stream=start_time,duration',
    '-of',
    'json',
    path,
  ]);
  final streams = jsonDecode(utf8.decode(probe))['streams'] as List;
  check(streams.length == 2, '$path stream count');
  for (final stream in streams) {
    final start = double.parse(stream['start_time']);
    final delta = double.parse(stream['duration']) - cue.outputFrames / fps;
    check(start == 0 && delta.abs() <= 0.001, '$path duration $stream');
  }
  final framesOut = hashes(['-i', path]);
  check(
    framesOut.length == cue.outputFrames,
    '$path frame count ${framesOut.length}',
  );
  var direct = 0;
  for (var i = 0; i < cue.outputFrames; i++) {
    if (cue.zoom(i) == 1) {
      check(framesOut[i] == original[cue.sourceFrame(i)], '$path frame $i');
      direct++;
    }
  }
  if (cue.camera != null) {
    check(framesOut[cue.at] != original[cue.at], '$path missing zoom');
    if (cue.at == beat) {
      // At the beat the comet's white core must cover the center. This
      // detects a changing scale accidentally cropped at a fixed offset.
      final center = run(system, [
        '-i',
        path,
        '-vf',
        "select='eq(n,$beat)',crop=8:8",
        '-frames:v',
        '1',
        '-f',
        'rawvideo',
        '-pix_fmt',
        'yuv420p',
        '-',
      ]);
      check(
        center.length == 96 && center.take(64).every((y) => y > 220),
        '$path shifted the zoom target',
      );
    }
  }
  for (var i = 1; i <= cue.hold; i++) {
    check(framesOut[cue.at + i] == framesOut[cue.at], '$path hold $i');
  }
  final audio = run(system, ['-i', path, '-map', '0:a:0', '-f', 's16le', '-']);
  final decoded = audio.buffer.asInt16List(
    audio.offsetInBytes,
    audio.length ~/ 2,
  );
  final wanted = cue.mix(bed, hit);
  final tail = decoded.length - wanted.length;
  check(
    tail >= 0 && tail < 1024,
    '$path decoded sample count ${decoded.length}',
  );
  var signal = 0.0;
  var noise = 0.0;
  var peak = 0;
  for (var i = 0; i < wanted.length; i++) {
    signal += wanted[i] * wanted[i];
    final error = decoded[i] - wanted[i];
    noise += error * error;
    if (decoded[i].abs() > decoded[peak].abs()) peak = i;
  }
  final snr = 10 * math.log(signal / noise) / math.ln10;
  check(snr > 20, '$path audio SNR $snr');
  final delay = peak - cue.hitSample;
  if (cue.sound != null) {
    check(delay >= 0 && delay < rate ~/ 100, '$path hit offset $delay');
  }
  return {
    'frames': framesOut.length,
    'sourceFrameMatches': direct,
    'holdFramesChecked': cue.hold,
    'decodedPaddingSamples': tail,
    'audioSnrDb': (snr * 10).round() / 10,
    if (cue.sound != null) 'peakSamplesAfterMarker': delay,
  };
}

enum Path { fullGraph, fullPcm, compactPcm }

List<String> command(Cue cue, Path route) => [
  '-y',
  '-filter_threads',
  '1',
  '-filter_complex_threads',
  '1',
  '-threads',
  '1',
  ...source,
  if (route == Path.fullGraph) ...[
    '-i',
    'bed.wav',
    '-i',
    'hit.wav',
    '-filter_complex',
    cue.nativeMix,
    '-map',
    '0:v:0',
    '-map',
    '[out]',
  ] else ...[
    '-i',
    cue == baseline ? 'bed.wav' : '${cue.name}.wav',
    '-map',
    '0:v:0',
    '-map',
    '1:a:0',
  ],
  '-vf',
  cue.video,
  '-c:v',
  'libx265',
  '-preset',
  'ultrafast',
  '-x265-params',
  'lossless=1:frame-threads=2:pools=none:log-level=error',
  '-tag:v',
  'hvc1',
  '-c:a',
  'aac',
  '-b:a',
  '128k',
  '-ac',
  '1',
  '${cue.name}-${route.name}.mp4',
];

void main(List<String> args) {
  checkModel();
  if (args.contains('--check')) {
    stdout.writeln('Model checks passed.');
    return;
  }
  final rounds = args.isEmpty ? 3 : int.parse(args.single);
  RangeError.checkValueInInterval(rounds, 1, 20);
  Directory(root).createSync(recursive: true);
  final bundled = File(compact);
  final paths = Path.values
      .where((v) => v != Path.compactPcm || bundled.existsSync())
      .toList();
  String binary(Path route) =>
      route == Path.compactPcm ? bundled.absolute.path : system;
  void render(Cue cue, Path route, List<String> argv) {
    if (route != Path.fullGraph && cue != baseline) {
      writeWav(File('$root/${cue.name}.wav'), cue.mix(bed, hit));
    }
    run(binary(route), argv);
  }

  final versions = {
    for (final route in paths)
      route.name: utf8
          .decode(run(binary(route), ['-version']))
          .split('\n')
          .first
          .trim(),
  };
  stdout.writeln(versions);
  writeScene(File('$root/scene.yuv'));
  writeWav(File('$root/bed.wav'), bed);
  writeWav(File('$root/hit.wav'), hit);
  final original = hashes(source);
  check(
    original.toSet().length == frames,
    'Fixture should have $frames unique frames',
  );
  final results = <String, Object>{};
  for (final cue in [baseline, punch, hang]) {
    final routes = paths
        .where((p) => cue != baseline || p != Path.fullGraph)
        .toList();
    final times = {for (final p in routes) p: <double>[]};
    for (var round = 0; round <= rounds; round++) {
      for (var i = 0; i < routes.length; i++) {
        final route = routes[(i + round) % routes.length];
        final argv = command(cue, route);
        final watch = Stopwatch()..start();
        render(cue, route, argv);
        watch.stop();
        if (round != 0) times[route]!.add(watch.elapsedMicroseconds / 1000);
      }
    }
    for (final route in routes) {
      final argv = command(cue, route);
      final ms = times[route]!;
      final sorted = ms.toList()..sort();
      final median = (sorted[(rounds - 1) ~/ 2] + sorted[rounds ~/ 2]) / 2;
      results[argv.last] = {
        'milliseconds': ms,
        'medianMs': median,
        ...validate(cue, argv.last, original),
      };
      stdout.writeln('${argv.last} ${results[argv.last]}');
    }
  }
  // Verify first/last frame holds without camera or sound. Comparing every
  // frame covers the EOF behavior of setpts + fps on each binary.
  final edgeChecks = <String, Object>{};
  for (final cue in edges) {
    for (final route in [
      Path.fullGraph,
      if (paths.contains(Path.compactPcm)) Path.compactPcm,
    ]) {
      final argv = command(cue, route);
      render(cue, route, argv);
      edgeChecks[argv.last] = validate(cue, argv.last, original);
      stdout.writeln('${argv.last} ${edgeChecks[argv.last]}');
    }
  }
  final output = {
    'versions': versions,
    'results': results,
    'edges': edgeChecks,
  };
  File('$root/results.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(output)}\n',
  );
}
