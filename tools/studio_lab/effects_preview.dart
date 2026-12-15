// Windows release harness for the same native video texture and GPU filter
// used by the editor. Run via build_lab.ps1 -Effects.
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_frame.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_preview.dart';
import 'package:pam_punk_studio/src/editor/source_player.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_export.dart';
import 'package:window_manager/window_manager.dart';

const scenarios = {
  'baseline': <EffectKind>[],
  'light': [EffectKind.blackAndWhite],
  'motion': [EffectKind.smoothZoom],
  'stack': [
    EffectKind.smoothZoom,
    EffectKind.shake,
    EffectKind.rgbSplit,
    EffectKind.neonGlow,
  ],
};

Future<void> main() async {
  final output = File('preview.json');
  final results = <Map<String, Object>>[];
  try {
    final binding = WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (error) => throw error.exception;
    await windowManager.ensureInitialized();
    await windowManager.setPosition(const Offset(-5000, -3000));
    await windowManager.setSize(const Size(1960, 1150));
    if (!ui.ImageFilter.isShaderFilterSupported) {
      throw UnsupportedError('This renderer cannot run shader image filters.');
    }
    await EffectShader.program;
    // Hold the source texture at its original size for both viewport sizes.
    final player = SourcePlayer()
      ..configure(longEdge: null, cacheBytes: 192 << 20);
    final scene = ValueNotifier((width: 1280, name: 'baseline'));
    final scale = binding.platformDispatcher.views.first.devicePixelRatio;
    final video = player.buildVideo();
    final key = GlobalKey();
    runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ValueListenableBuilder(
            valueListenable: scene,
            builder: (context, mode, _) {
              final track = EffectFrame.track([
                for (final (id, kind) in scenarios[mode.name]!.indexed)
                  Caption(
                    id: id,
                    text: kind.label,
                    effect: kind,
                    start: Duration.zero,
                    end: const Duration(seconds: 6),
                    intensity: kind.defaultIntensity,
                  ),
              ], 16 / 9);
              return SizedBox(
                key: key,
                width: mode.width / scale,
                height: mode.width * 9 / 16 / scale,
                child: StreamBuilder<Duration>(
                  stream: player.positions,
                  builder: (context, snapshot) => EffectPreview(
                    frame: track?.sample(snapshot.data ?? player.position),
                    child: ClipRect(child: video),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    final timings = <ui.FrameTiming>[];
    binding.addTimingsCallback(timings.addAll);
    final input = File('source.mp4');
    if (!input.existsSync()) throw StateError('Missing source.mp4');
    await player.setVolume(0);
    await player.open(input.absolute.path, play: false);
    await player.firstFrame.timeout(const Duration(seconds: 10));
    for (final width in [1280, 1920]) {
      for (final name in scenarios.keys) {
        scene.value = (width: width, name: name);
        await player.seek(Duration.zero);
        await player.play();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        final size = key.currentContext!.size! * scale;
        if ((size.width - width).abs() > 1 ||
            (size.height - width * 9 / 16).abs() > 1) {
          throw StateError('Unexpected viewport $size');
        }
        var updates = 0;
        final sub = player.positions.listen((_) => updates++);
        final start = player.position;
        final begin = Timeline.now;
        await Future<void>.delayed(const Duration(milliseconds: 3000));
        final end = Timeline.now;
        final elapsed = player.position - start;
        await sub.cancel();
        await player.pause();
        // Release builds deliver FrameTiming in batches.
        await Future<void>.delayed(const Duration(milliseconds: 1150));
        final samples = timings.where((t) {
          final ts = t.timestampInMicroseconds(ui.FramePhase.buildStart);
          return ts >= begin && ts < end;
        }).toList();
        if (samples.isEmpty || updates == 0 || elapsed.inMilliseconds < 2500) {
          throw StateError(
            'No live frames at $width $name (${timings.length}, $elapsed, $updates)',
          );
        }
        final raster =
            samples.map((t) => t.rasterDuration.inMicroseconds).toList()
              ..sort();
        final build =
            samples.map((t) => t.buildDuration.inMicroseconds).toList()..sort();
        int p(List<int> values, double q) =>
            values[((values.length - 1) * q).round()];
        results.add({
          'case': name,
          'backend': player.backend,
          'width': width,
          'frames': samples.length,
          'positionUpdates': updates,
          'elapsedUs': end - begin,
          'mediaUs': elapsed.inMicroseconds,
          'rasterMedianUs': p(raster, .5),
          'rasterP95Us': p(raster, .95),
          'buildP95Us': p(build, .95),
          'rasterOver16667Us': raster.where((t) => t > 16667).length,
        });
        await output.writeAsString(
          const JsonEncoder.withIndent('  ').convert(results),
        );
        timings.clear();
      }
    }
    final check = File('sample.png');
    if (check.existsSync()) {
      final png = await check.readAsBytes();
      for (final kind in EffectKind.values) {
        final layer = Caption(
          id: 1,
          text: kind.label,
          effect: kind,
          intensity: kind.defaultIntensity,
          start: Duration.zero,
          end: const Duration(seconds: 1),
          x: .3,
          y: .4,
        );
        final frame = await captionedFrame(
          frame: png,
          layers: [layer],
          position: const Duration(microseconds: 233333),
          canvasSize: const Size(640, 360),
          crop: null,
        );
        await File('shader-${kind.name}.png').writeAsBytes(frame);
      }
    }
    await player.dispose();
    exit(0);
  } catch (e, stack) {
    await File('preview-error.log').writeAsString('$e\n$stack');
    exit(1);
  }
}
