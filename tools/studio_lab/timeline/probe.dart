import 'dart:convert';
import 'dart:io';

import 'package:media_kit/media_kit.dart';

import 'scene.dart';

// Run from the repository root after a Windows release build.
const release = 'build/windows/x64/runner/Release';

String run(String tool, List<String> args) {
  final result = Process.runSync('$release/ffmpeg/bin/$tool.exe', [
    '-loglevel',
    'error',
    ...args,
  ]);
  if (result.exitCode != 0) throw StateError('$tool: ${result.stderr}');
  return result.stdout;
}

void encode(List<String> args, String output) {
  run('ffmpeg', [
    '-y',
    '-nostdin',
    ...args,
    '-c:v',
    'libx265',
    '-preset',
    'ultrafast',
    '-x265-params',
    'pools=1:frame-threads=1:log-level=error',
    output,
  ]);
}

void checkTrim(String source, String clip) {
  for (final (rate, durations) in [
    ('60000/1001', [1001000, 1009341, 1009342]),
    ('30000/1001', [1001000, 1017683, 1017684]),
    ('24', [1062499, 1062500]),
  ]) {
    final grid = FrameGrid(rate);
    for (final us in durations) {
      // Mirror VideoEngine._videoFilter timing and trim near half a frame.
      encode([
        '-noaccurate_seek',
        '-ss',
        '0.103993',
        '-i',
        source,
        '-t',
        (us / 1e6).toStringAsFixed(6),
        '-vf',
        'setpts=PTS-STARTPTS+round(STARTPTS*TB*($rate))/(($rate)*TB),'
            'fps=$rate,trim=start=0',
        '-fps_mode',
        'cfr',
      ], clip);
      final probe = jsonDecode(
        run('ffprobe', [
          '-show_entries',
          'frame=pts_time',
          '-of',
          'json',
          clip,
        ]),
      );
      final frames = probe['frames'] as List;
      if (frames.length != grid.frameCount(us)) {
        throw StateError('Frame count mismatch at $rate for $us us');
      }
      for (final (i, frame) in frames.indexed) {
        final pts = (double.parse(frame['pts_time']) * 1e6).round();
        if (pts != grid.ptsUs(i)) throw StateError('Unexpected PTS $pts');
      }
      stdout.writeln('PASS $rate $us us → ${frames.length} frame timestamps');
    }
  }
}

Future<void> cadence(Player player, String source, String rate) async {
  // No video surface or audio. Measure Dart notifications, not display vsync.
  final watch = Stopwatch()..start();
  final events = <({int media, int wall})>[];
  final positions = player.stream.position.listen((p) {
    events.add((media: p.inMicroseconds, wall: watch.elapsedMicroseconds));
  });
  try {
    final done = player.stream.completed.firstWhere((done) => done);
    await player.open(Media(File(source).absolute.path));
    await done.timeout(const Duration(seconds: 10));
  } finally {
    await positions.cancel();
    await player.stop();
  }
  final grid = FrameGrid(rate);
  // Discard startup and EOF notifications.
  events.removeWhere((e) => e.media < 250000 || e.media >= 2750000);
  if (events.length < 2) throw StateError('No media clock samples');
  final intervals = <int>[];
  var shifted = 0;
  var corrected = 0;
  for (final (i, event) in events.indexed) {
    if (i > 0) intervals.add(event.wall - events[i - 1].wall);
    final nearest = grid.frameCount(event.media);
    if (grid.previewFrame(event.media, 3000000) != nearest) shifted++;
    if (grid.previewFrame(event.media, 3000000, fromPlayer: true) != nearest) {
      corrected++;
    }
  }
  intervals.sort();
  int percentile(double p) => intervals[((intervals.length - 1) * p).round()];
  stdout.writeln(
    '$rate ${events.length} position events, '
    'wall gaps p50/p95/max (us) ${percentile(.5)}/${percentile(.95)}/'
    '${intervals.last}, differences from nearest tick '
    'floor=$shifted, floor with 1 us tolerance=$corrected',
  );
}

Future<void> main(List<String> args) async {
  final root = Directory('build/studio_lab/timeline')
    ..createSync(recursive: true);
  final dir = root.createTempSync('probe-');
  final source = File('${dir.path}/source.mp4');
  final clip = File('${dir.path}/clip.mp4');
  void generate(String rate) {
    encode(['-f', 'lavfi', '-i', 'testsrc2=s=160x90:r=$rate:d=3'], source.path);
  }

  try {
    generate('60000/1001');
    checkTrim(source.path, clip.path);
    if (!args.contains('--clock')) return;
    MediaKit.ensureInitialized(
      libmpv: File('$release/libmpv-2.dll').absolute.path,
    );
    final player = Player(
      configuration: const PlayerConfiguration(vo: 'null', muted: true),
    );
    try {
      // media_kit disables video until a VideoController is attached.
      await (player.platform as NativePlayer).setProperty('vid', 'auto');
      await cadence(player, source.path, '60000/1001');
      generate('30000/1001');
      await cadence(player, source.path, '30000/1001');
    } finally {
      await player.dispose();
    }
  } finally {
    if (source.existsSync()) source.deleteSync();
    if (clip.existsSync()) clip.deleteSync();
    dir.deleteSync();
  }
  // The headless DLL crashed on the delayed native destructor, five seconds
  // after dispose. This standalone process only checks the position stream.
  // Let Windows reclaim the DLL after all checks and cleanup have succeeded.
  stdout.writeln(
    'Headless clock probe complete. Delayed native teardown excluded.',
  );
  await stdout.flush();
  exit(0);
}
