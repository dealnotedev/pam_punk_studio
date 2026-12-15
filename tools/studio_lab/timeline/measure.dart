import 'dart:io';

import 'package:pam_punk_studio/src/export/encoding_plan.dart';

import 'scene.dart';

void main() {
  const duration = Duration(minutes: 1);
  final plan = ExportPlan.forTikTok(
    duration: duration,
    frameSize: (width: 3840, height: 2160),
    frameRate: 60000 / 1001,
    hasAudio: true,
    crop: TikTokCrop.vertical,
  )!;
  final grid = FrameGrid(plan.frameRateArgument);
  final box = CanvasBox.fit(plan, 600, 536);
  final frames = grid.frameCount(duration.inMicroseconds);
  const origin = 103993;
  // A coprime stride visits every output timestamp once, with backward seeks.
  const stride = 107;
  if (stride.gcd(frames) != 1) throw StateError('Invalid stride');
  final seeks = List.generate(
    frames,
    (i) => origin + grid.ptsUs((i * stride) % frames),
  );
  stdout.writeln('Dart ${Platform.version}, $frames seeks per batch');
  stdout.writeln(
    'layers,active_us,strategy,median_us_per_seek,'
    'worst_batch_us_per_seek,draws',
  );

  ({double sum, int count}) render(Sampler sampler) {
    var sum = 0.0;
    var count = 0;
    for (final t in seeks) {
      for (final d in sampler.preview(t)) {
        sum += d.width + d.angle + d.x + d.y;
        count++;
      }
    }
    return (sum: sum, count: count);
  }

  for (final (n, span) in [
    (8, 2000000),
    (64, 2000000),
    (512, 2000000),
    (64, 60000000),
  ]) {
    final length = duration.inMicroseconds;
    final scene = Scene(
      origin,
      origin + length,
      plan.crop,
      List.generate(n, (i) {
        final start = origin + (length - span) * i ~/ (n - 1);
        return Layer(
          'id-$i',
          Kind.sticker,
          'sticker.png',
          start,
          start + span,
          i / n,
          .5,
          .25,
          1,
          .1,
        );
      }),
    );
    final samplers = [
      Sampler(scene, box, grid),
      Sampler(scene, box, grid, indexed: true),
    ];
    final timings = [<double>[], <double>[]];
    final expected = render(samplers.first);
    for (var round = -5; round < 11; round++) {
      for (var i = 0; i < 2; i++) {
        final mode = (round + i) % 2;
        final watch = Stopwatch()..start();
        final actual = render(samplers[mode]);
        watch.stop();
        if (actual != expected) throw StateError('Mismatched samples');
        if (round >= 0) {
          timings[mode].add(
            watch.elapsedTicks * 1e6 / watch.frequency / frames,
          );
        }
      }
    }
    for (final (i, times) in timings.indexed) {
      times.sort();
      final median = times[times.length ~/ 2];
      stdout.writeln(
        '$n,$span,${i == 0 ? 'scan' : 'bins'},'
        '${median.toStringAsFixed(3)},${times.last.toStringAsFixed(3)},'
        '${expected.count}',
      );
    }
  }
}
