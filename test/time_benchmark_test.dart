import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/time/time_preview.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:win32/win32.dart' as win;

// flutter test --no-pub --dart-define=PAM_BENCH_TIME=true -r expanded test/time_benchmark_test.dart
// Add --dart-define=PAM_BENCH_TIKTOK=true to avoid Discord size retries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Measure uncached proxy generation and final exports on 1080p60 video',
    _benchmark,
    skip: !const bool.fromEnvironment('PAM_BENCH_TIME'),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> _benchmark() async {
  const tikTok = bool.fromEnvironment('PAM_BENCH_TIKTOK');
  const generator = String.fromEnvironment(
    'SOUND_TEST_GENERATOR',
    defaultValue: 'ffmpeg',
  );
  const ffmpeg = String.fromEnvironment(
    'SOUND_TEST_FFMPEG',
    defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
  );
  final work = await Directory.systemTemp.createTemp('time benchmark ');
  addTearDown(() => work.delete(recursive: true));
  final source = '${work.path}/source.mp4';
  final fixture = await Process.run(generator, [
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=s=1920x1080:r=60:d=5',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440:sample_rate=48000:duration=5',
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-threads',
    '6',
    '-crf',
    '20',
    '-bf',
    '2',
    '-g',
    '60',
    '-c:a',
    'aac',
    '-ac',
    '2',
    '-b:a',
    '160k',
    source,
  ]);
  expect(fixture.exitCode, 0, reason: fixture.stderr.toString());

  final runtime = File(ffmpeg).absolute;
  final metrics = _ProcessMetrics();
  final engine = VideoEngine.withTools(
    ffmpeg: runtime.path,
    ffprobe:
        '${runtime.parent.path}/ffprobe${Platform.isWindows ? '.exe' : ''}',
    startEncodeProcess: metrics.start,
  );
  final video = await engine.probe(source);
  expect(video.hasAudio, isTrue);
  expect(video.frameSize, (width: 1920, height: 1080));
  expect(video.averageFrameRate, 60);
  final detection = Stopwatch()..start();
  final hardware = await engine.hardware;
  detection.stop();
  stdout.writeln(
    'Hardware detection ${detection.elapsedMilliseconds} ms, '
    'decoder ${hardware.decoder?.name}, encoder ${hardware.encoder?.codec}, '
    'features ${hardware.features.name}.',
  );
  stdout.writeln(
    'mode,requested,actual,path,input_ms,edit,output_ms,width,height,fps,'
    'first_progress_ms,elapsed_ms,realtime,peak_ffmpeg_mib,bytes,processes,attempts',
  );
  var job = 0;
  Future<void> measure(
    HevcEncoder encoder, {
    required bool preview,
    required TimeEdit? edit,
    bool short = false,
  }) async {
    final map = TimeMap(
      start: Duration(seconds: short ? 1 : 0),
      end: Duration(seconds: short ? 2 : 5),
      layers: [
        if (edit != null)
          Caption(
            id: 1,
            text: edit.kind.label,
            start: const Duration(milliseconds: 1100),
            end: const Duration(milliseconds: 1900),
            timing: edit,
          ),
      ],
    );
    final plan = preview
        ? TimePreview.previewPlan(video, encoder)
        : tikTok
        ? VideoEngine.planTikTokExport(
            video: video,
            duration: map.duration,
            encoder: encoder,
          )!
        : VideoEngine.planExport(video, map.duration, encoder: encoder)!;
    metrics.reset();
    int? first;
    var attempts = 0;
    late ExportPlan actual;
    // The normal preview opens the player after the proxy is complete.
    // Stop at that file boundary, excluding player initialization and seek.
    final wall = Stopwatch()..start();
    final task = engine.encode(
      video: video,
      start: map.start,
      end: map.end,
      plan: plan,
      outputPath: '${work.path}/${job++}.mp4',
      timing: map.plan,
      preview: preview,
      onProgress: (p) {
        actual = p.plan!;
        attempts = p.attempt;
        if (p.fraction > 0) first ??= wall.elapsedMilliseconds;
      },
    );
    late File file;
    try {
      file = await task.result;
    } on VideoEncodingFailure catch (e) {
      fail(e.diagnostics);
    }
    wall.stop();
    final output = await engine.probe(file.path);
    expect(output.hasAudio, isTrue);
    expect(
      output.duration.inMilliseconds,
      closeTo(map.duration.inMilliseconds, 17),
    );
    expect(output.frameSize, (width: actual.width, height: actual.height));
    expect(output.averageFrameRate, closeTo(actual.frameRate, .01));
    stdout.writeln(
      [
        preview
            ? 'preview'
            : actual.isTikTok
            ? 'tiktok'
            : 'discord',
        encoder.name,
        actual.encoder.name,
        metrics.path,
        (map.end - map.start).inMilliseconds,
        edit?.kind.name ?? 'none',
        map.duration.inMilliseconds,
        actual.width,
        actual.height,
        actual.frameRate,
        first,
        wall.elapsedMilliseconds,
        (map.duration.inMicroseconds / wall.elapsedMicroseconds)
            .toStringAsFixed(2),
        metrics.peak == 0 ? 'n/a' : (metrics.peak / 1048576).toStringAsFixed(1),
        file.lengthSync(),
        metrics.processes,
        attempts,
      ].join(','),
    );
    await file.delete();
  }

  final encoders = [?hardware.encoder, HevcEncoder.x265];
  const reverse = TimeEdit(kind: TimeKind.reverse);
  for (final encoder in encoders) {
    await measure(encoder, preview: true, edit: reverse, short: true);
  }
  for (final edit in const [
    null,
    reverse,
    TimeEdit(kind: TimeKind.boomerang),
    TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 1.5),
  ]) {
    for (final encoder in encoders) {
      await measure(encoder, preview: true, edit: edit);
    }
    if (hardware.encoder case final e?) {
      await measure(e, preview: false, edit: edit);
    }
  }
}

/// Sample the OS high-water mark of the FFmpeg child alone. It excludes
/// GPU memory, the Flutter runner, fixture generation and detection probes.
final class _ProcessMetrics {
  int peak = 0, processes = 0;
  String path = '';

  void reset() {
    peak = processes = 0;
    path = '';
  }

  Future<Process> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    final child = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );
    if (workingDirectory == null) return child;
    processes++;
    path = arguments.contains('-hwaccel_output_format')
        ? 'gpu'
        : arguments.contains('-hwaccel')
        ? 'hw-decode'
        : 'cpu';
    if (!Platform.isWindows) return child;
    final handle = win.OpenProcess(
      win.PROCESS_QUERY_INFORMATION,
      false,
      child.pid,
    ).value;
    if (!handle.isValid) return child;
    final data = calloc<win.PROCESS_MEMORY_COUNTERS>();
    final bytes = sizeOf<win.PROCESS_MEMORY_COUNTERS>();
    data.ref.cb = bytes;
    void sample() {
      if (win.GetProcessMemoryInfo(handle, data, bytes).value) {
        peak = math.max(peak, data.ref.PeakWorkingSetSize);
      }
    }

    final timer = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => sample(),
    );
    unawaited(
      child.exitCode.then((_) {
        timer.cancel();
        sample();
        calloc.free(data);
        handle.close();
      }),
    );
    return child;
  }
}
