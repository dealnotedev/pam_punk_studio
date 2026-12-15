import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart' as media;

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

List<Duration> timestamps(String path) {
  final probe = jsonDecode(
    run('ffprobe', [
      '-select_streams',
      'v:0',
      '-show_entries',
      'frame=pts_time',
      '-of',
      'json',
      path,
    ]),
  );
  return [
    for (final frame in probe['frames'] as List)
      Duration(microseconds: (double.parse(frame['pts_time']) * 1e6).round()),
  ];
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
      final frames = timestamps(clip);
      if (frames.length != grid.frameCount(us)) {
        throw StateError('Frame count mismatch at $rate for $us us');
      }
      for (final (i, pts) in frames.indexed) {
        if (pts.inMicroseconds != grid.ptsUs(i)) {
          throw StateError('Unexpected PTS $pts');
        }
      }
      stdout.writeln('PASS $rate $us us → ${frames.length} frame timestamps');
    }
  }
}

// Exercise timestamp conversion in the production timeline and export grid
// without requiring a Flutter surface or measuring wall-clock playback.
void checkClock(String source, String rate) {
  const duration = Duration(seconds: 3);
  final grid = FrameGrid(rate);
  final output = media.FrameGrid(Duration.zero, duration, grid.fps);
  final frames = timestamps(source);
  if (frames.length != output.count) {
    throw StateError('Source frame count mismatch at $rate');
  }
  for (final (i, pts) in frames.indexed) {
    if (output.time(i) != pts ||
        output.boundary(pts) != i ||
        grid.previewFrame(pts.inMicroseconds, duration.inMicroseconds) != i) {
      throw StateError('Frame boundary mismatch at $rate frame $i ($pts)');
    }
    if (i > 0 &&
        (stepTimelineFrame(frames[i - 1], grid.fps, 1) != pts ||
            stepTimelineFrame(pts, grid.fps, -1) != frames[i - 1])) {
      throw StateError('Frame step mismatch at $rate frame $i ($pts)');
    }
  }
  stdout.writeln(
    'PASS $rate ${frames.length} source timestamps, boundaries and frame steps',
  );
}

void main(List<String> args) {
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
    checkClock(source.path, '60000/1001');
    generate('30000/1001');
    checkClock(source.path, '30000/1001');
  } finally {
    if (source.existsSync()) source.deleteSync();
    if (clip.existsSync()) clip.deleteSync();
    dir.deleteSync();
  }
}
