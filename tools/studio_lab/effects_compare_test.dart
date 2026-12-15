// Generate shader references with effects_preview.dart before running this test.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_frame.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/media/video_effects.dart';

void main() {
  test('compare all 19 shader references with lossless pamfx frames', () async {
    final work = Directory('build/studio_lab/effects').absolute;
    final encoder = File(
      'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
    ).absolute;
    const sample = Duration(microseconds: 233333);
    const values = EffectKind.values;
    const second = Duration(seconds: 1);
    const fps = 30.0;
    final end = Duration(microseconds: (values.length * 1e6 / fps).round());
    final track = VideoEffects(
      intervals: [(start: Duration.zero, end: end)],
      sample: (position) {
        final index = (position.inMicroseconds * fps / 1e6).round();
        final kind = values[index];
        return EffectFrame.sample(
          [
            Caption(
              id: 1,
              text: kind.label,
              effect: kind,
              start: Duration.zero,
              end: second,
              x: .3,
              y: .4,
              intensity: kind.defaultIntensity,
            ),
          ],
          sample,
          16 / 9,
        );
      },
    );
    await track.prepare(
      work: work,
      start: Duration.zero,
      end: end,
      frameRate: fps,
      checkCancelled: () {},
    );
    for (final (index, kind) in values.indexed) {
      await File.fromUri(work.uri.resolve('shader-${kind.name}.png'))
          .copy('${work.path}/ref-$index.png');
    }
    final encode = await Process.run(encoder.path, [
      '-v',
      'error',
      '-y',
      '-loop',
      '1',
      '-framerate',
      '30',
      '-i',
      'sample.png',
      '-vf',
      'format=rgb0,pamfx,format=yuv420p',
      '-frames:v',
      '${values.length}',
      '-c:v',
      'libx265',
      '-preset',
      'ultrafast',
      '-x265-params',
      'lossless=1:log-level=error',
      'compare.mp4',
    ], workingDirectory: work.path);
    expect(encode.exitCode, 0, reason: encode.stderr.toString());
    Future<Uint8List> decode(String source) async {
      final pixels = await Process.run(
        'ffmpeg',
        [
          '-v',
          'error',
          '-i',
          source,
          '-frames:v',
          '${values.length}',
          '-pix_fmt',
          'yuv420p',
          '-f',
          'rawvideo',
          '-',
        ],
        workingDirectory: work.path,
        stdoutEncoding: null,
      );
      expect(pixels.exitCode, 0, reason: pixels.stderr.toString());
      return pixels.stdout as Uint8List;
    }

    final shader = await decode('ref-%d.png');
    final exported = await decode('compare.mp4');
    const stride = 640 * 360 * 3 ~/ 2;
    expect(shader.length, stride * values.length);
    expect(exported.length, shader.length);
    final report = StringBuffer('effect,mean_absolute_error\n');
    var worst = 0.0;
    for (final (index, kind) in values.indexed) {
      var error = 0;
      for (var i = index * stride; i < (index + 1) * stride; i++) {
        error += (exported[i] - shader[i]).abs();
      }
      final mean = error / stride;
      report.writeln('${kind.name},${mean.toStringAsFixed(5)}');
      if (mean > worst) worst = mean;
    }
    await File.fromUri(work.uri.resolve('comparison.csv'))
        .writeAsString(report.toString());
    expect(worst, lessThan(3), reason: report.toString());
    // The filter must reject a truncated parameter track before decoding.
    await File.fromUri(work.uri.resolve('effects.bin'))
        .writeAsBytes('PFX1'.codeUnits);
    final invalid = await Process.run(encoder.path, [
      '-v',
      'error',
      '-i',
      'sample.png',
      '-vf',
      'format=rgb0,pamfx',
      '-f',
      'null',
      '-',
    ], workingDirectory: work.path);
    expect(invalid.exitCode, isNot(0));
    expect(invalid.stderr, contains('Malformed effects.bin'));
  }, skip: !const bool.fromEnvironment('PAM_COMPARE_EFFECTS'));
}
