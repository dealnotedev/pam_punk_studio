// Windows PowerShell, from the repository root with a full FFmpeg on PATH.
// The final build restores the usual editor in the release directory.
//
// flutter build windows --release -t tool/preview_benchmark.dart
// $env:PAM_PREVIEW_QUALITY = 'high' # performance, balanced, high, ultra, original
// foreach ($size in '1920x1080', '3840x2160') {
//   $env:PAM_PREVIEW_FILE = "$PWD/build/$size.mp4"
//   ffmpeg -f lavfi -i "testsrc2=s=${size}:r=60:d=9" `
//     -f lavfi -i sine=frequency=440:sample_rate=48000:duration=9 `
//     -c:v libx264 -preset veryfast -threads 8 -crf 20 -bf 3 -g 60 `
//     -keyint_min 60 -sc_threshold 0 -pix_fmt yuv420p -colorspace bt709 `
//     -color_primaries bt709 -color_trc bt709 -c:a aac -ac 2 -b:a 160k `
//     $env:PAM_PREVIEW_FILE
//   foreach ($env:PAM_PREVIEW_CPU in '1', '0') {
//     $env:PAM_PREVIEW_REPORT = "$PWD/build/$size-$env:PAM_PREVIEW_CPU.json"
//     Start-Process -Wait -WindowStyle Hidden `
//       -FilePath build/windows/x64/runner/Release/pam_punk_studio.exe
//   }
// }
// flutter build windows --release
//
// Optional PAM_PREVIEW_CAPTURE points to a directory for two freeze-frame
// PNGs taken after timing, from the Flutter surface and the copy-frame path.
// Use separate capture directories to retain individual runs.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:pam_punk_studio/src/app/preview_quality.dart';
import 'package:pam_punk_studio/src/editor/preview_resolution.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/preview_texture.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/time/time_preview.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:win32/win32.dart' as win;
import 'package:window_manager/window_manager.dart';

Duration _ms(int ms) => Duration(milliseconds: ms);

Future<double> _capture(
  TimePreview preview,
  GlobalKey key,
  Directory folder,
) async {
  await folder.create(recursive: true);
  if (preview.playing) preview.toggle();
  await WidgetsBinding.instance.endOfFrame;
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final copy = await preview.screenshot();
  if (copy == null) throw StateError('Cannot copy the frozen frame');
  await File.fromUri(folder.uri.resolve('copy.png')).writeAsBytes(copy);
  final image = await boundary.toImage();
  ui.Codec? codec;
  ui.Image? reference;
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File.fromUri(folder.uri.resolve('flutter.png'))
        .writeAsBytes(bytes!.buffer.asUint8List());
    // The window's client size depends on display scaling and decorations.
    // Compare RGB in the Flutter capture at the same size as the reference.
    codec = await ui.instantiateImageCodec(
      copy,
      targetWidth: image.width,
      targetHeight: image.height,
    );
    reference = (await codec.getNextFrame()).image;
    final a = (await image.toByteData())!.buffer.asUint8List();
    final b = (await reference.toByteData())!.buffer.asUint8List();
    var total = 0;
    for (var i = 0; i < a.length; i += 4) {
      for (var c = 0; c < 3; c++) {
        total += (a[i + c] - b[i + c]).abs();
      }
    }
    return total / (image.width * image.height * 3);
  } finally {
    reference?.dispose();
    codec?.dispose();
    image.dispose();
  }
}

// Runner process time includes every Flutter thread and the in-process decoder.
// One fully occupied logical core contributes one CPU second per wall second.
int _cpuUs() => using((arena) {
  final kernel = arena<win.FILETIME>();
  final user = arena<win.FILETIME>();
  if (!win.GetProcessTimes(
    win.GetCurrentProcess(),
    arena<win.FILETIME>(),
    arena<win.FILETIME>(),
    kernel,
    user,
  ).value) {
    throw StateError('Cannot read process time');
  }
  int ticks(win.FILETIME value) =>
      (value.dwHighDateTime << 32) | value.dwLowDateTime;
  return (ticks(kernel.ref) + ticks(user.ref)) ~/ 10;
});

Future<void> main() async {
  final report = File(Platform.environment['PAM_PREVIEW_REPORT']!);
  report.parent.createSync(recursive: true);
  void save(Object data) => report.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(data),
  );
  try {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) {
      save({'error': details.toString()});
      exit(1);
    };
    await windowManager.ensureInitialized();
    await windowManager.setPosition(const Offset(-5000, -3000));
    await windowManager.setSize(const Size(960, 540));
    final engine = await VideoEngine.discover();
    final video = await engine.probe(Platform.environment['PAM_PREVIEW_FILE']!);
    if (video.duration < _ms(8800)) throw ArgumentError('Clip is too short');
    final useHardware = Platform.environment['PAM_PREVIEW_CPU'] != '1';
    final quality = PreviewQuality.values.byName(
      Platform.environment['PAM_PREVIEW_QUALITY'] ?? 'performance',
    );
    if (quality == PreviewQuality.auto) {
      throw ArgumentError('Select a fixed quality to compare resolutions');
    }
    final available = useHardware
        ? await PreviewTexture.availableMemory()
        : null;
    final cacheBytes = previewCacheBytes(available);
    final preview = TimePreview(
      useHardware: useHardware,
      onChanged: () {},
      onError: () {
        save({'error': 'Playback failed'});
        exit(1);
      },
      onAudioError: () {},
    );
    preview.configure(longEdge: quality.longEdge, cacheBytes: cacheBytes);
    final key = GlobalKey();
    final capture = Platform.environment['PAM_PREVIEW_CAPTURE'];
    final surface = ValueListenableBuilder<int?>(
      valueListenable: preview.texture,
      builder: (_, texture, _) => texture != null
          ? Texture(textureId: texture, filterQuality: FilterQuality.low)
          : ValueListenableBuilder(
              valueListenable: preview.image,
              builder: (_, image, _) =>
                  RawImage(image: image, fit: BoxFit.fill),
            ),
    );
    runApp(
      capture == null ? surface : RepaintBoundary(key: key, child: surface),
    );
    await WidgetsBinding.instance.endOfFrame;
    final results = <Map<String, Object?>>[];
    final data = {
      'hardwareRequested': useHardware,
      'quality': quality.name,
      'availableBytes': available,
      'cacheBytes': cacheBytes,
      'width': video.frameSize?.width,
      'height': video.frameSize?.height,
      'fps': video.averageFrameRate,
      'codec': video.videoCodec,
      'logicalProcessors': Platform.numberOfProcessors,
      'cases': results,
    };
    Future<void> measure(
      TimeKind kind,
      int start,
      int length,
      int sampleMs, {
      bool warmup = false,
    }) async {
      final layer = Caption(
        id: 1,
        text: kind.label,
        start: _ms(start),
        end: _ms(start + length),
        timing: TimeEdit.defaults(kind),
      );
      final layers = [layer];
      final map = TimeMap(
        layers: layers,
        start: layer.start,
        end: layer.end,
        sourceFrame: video.sourceFrame,
      );
      final ready = Completer<void>();
      final ticks = <int>[];
      final watch = Stopwatch();
      var textureFrames = 0;
      void frame() {
        if (preview.texture.value != null) {
          textureFrames++;
        } else if (preview.image.value == null) {
          return;
        }
        ticks.add(watch.elapsedMicroseconds);
        if (!ready.isCompleted) ready.complete();
      }

      preview.revision.addListener(frame);
      final cpuStart = _cpuUs();
      watch.start();
      preview.show(
        video: video,
        ffmpeg: engine.ffmpegPath,
        map: map,
        layers: layers,
        sources: const {},
        position: Duration.zero,
        rate: 1,
        volume: 0,
      );
      await ready.future.timeout(const Duration(seconds: 8));
      final cpuPlaying = _cpuUs();
      final window = Future<void>.delayed(_ms(sampleMs));
      await WidgetsBinding.instance.endOfFrame;
      final firstFrame = watch.elapsedMicroseconds;
      await window;
      watch.stop();
      final cpuEnd = _cpuUs();
      preview.revision.removeListener(frame);
      final elapsed = watch.elapsedMicroseconds - ticks.first;
      final gaps = [
        for (var i = 1; i < ticks.length; i++) ticks[i] - ticks[i - 1],
      ]..sort();
      results.add({
        'mode': warmup ? 'warmup' : kind.name,
        'backend': preview.backend,
        'previewWidth': preview.format!.width,
        'previewHeight': preview.format!.height,
        'cacheFrames': preview.backend == 'd3d11va'
            ? preview.format!.capacity
            : preview.format!.softwareCapacity,
        'textureFrames': textureFrames,
        'sourceStartMs': start,
        'inputMs': length,
        'firstImageMs': ticks.first / 1000,
        'firstFlutterFrameMs': firstFrame / 1000,
        'samplingMs': elapsed / 1000,
        'updatesAfterFirst': gaps.length,
        'updatesPerSecond': gaps.length * 1000000 / elapsed,
        'p95GapMs': gaps.isEmpty
            ? null
            : gaps[(gaps.length * .95).ceil() - 1] / 1000,
        'maxGapMs': gaps.isEmpty ? null : gaps.last / 1000,
        'cpuToFirstImageMs': (cpuPlaying - cpuStart) / 1000,
        'cpuSecondsPerSecond': (cpuEnd - cpuPlaying) / elapsed,
        'workingSetMiB': ProcessInfo.currentRss / 1048576,
      });
      if (kind == TimeKind.freezeFrame && capture != null) {
        data['freezeRgbMeanAbsoluteError'] = await _capture(
          preview,
          key,
          Directory(capture),
        );
      }
      preview.hide();
      save(data);
      await Future<void>.delayed(_ms(100));
    }

    // Open once and measure a cold request. Then jump between sections,
    // keeping the decoder and its normal bounded cache alive for every case.
    await measure(TimeKind.slowMotion, 0, 1000, 600, warmup: true);
    await measure(TimeKind.speedUp, 850, 7800, 3500);
    await measure(TimeKind.slowMotion, 950, 1000, 1500);
    await measure(TimeKind.reverse, 1400, 5950, 3500);
    await measure(TimeKind.speedRamp, 550, 4200, 3100);
    await measure(TimeKind.replay, 6350, 1300, 2400);
    await measure(TimeKind.boomerang, 1400, 900, 2500);
    await measure(TimeKind.stutter, 5740, 120, 420);
    await measure(TimeKind.freezeFrame, 2250, 500, 850);

    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame;
    await preview.dispose();
    save({...data, 'complete': true});
    exit(0);
  } catch (error, stack) {
    save({'error': error.toString(), 'stack': stack.toString()});
    exit(1);
  }
}
