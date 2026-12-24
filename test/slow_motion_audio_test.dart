import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/live_audio.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/speed_curve.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';

import 'source_frame.dart';

Duration _ms(int value) => Duration(milliseconds: value);

TimeMap _map(SlowMotionCurve curve, {bool preserve = true, int ms = 2500}) =>
    TimeMap(
      start: Duration.zero,
      end: _ms(ms),
      layers: [
        Caption(
          id: 1,
          text: 'Slow Motion',
          start: Duration.zero,
          end: _ms(ms),
          timing: TimeEdit(
            kind: TimeKind.slowMotion,
            speed: .5,
            slowCurve: curve,
            preservePitch: preserve,
          ),
        ),
      ],
      sourceFrame: testSourceFrame,
    );

void main() {
  test('the monitor mixes curved Slow Motion on the output clock', () {
    for (final curve in SlowMotionCurve.values) {
      final map = _map(curve);
      final mixer = LiveAudioMixer(map, AudioMix(const []));
      expect(mixer.lookAhead(0, mixer.length.toDouble()), isEmpty);
      final samples = Int16List.fromList([42, -42, 100, -100]);
      final out = Int16List(samples.length);
      mixer.render(
        out,
        frame: 0,
        rate: 1,
        volume: 1,
        speedSamples: samples,
        read: (_, _) => fail('Unexpected second retiming of the samples'),
      );
      expect(out, samples);
    }
  });

  test('long edges keep the steady section intact and bound the graph', () {
    final map = _map(SlowMotionCurve.easeInOut, ms: 250000);
    final pass = map.plan!.passes.single;
    final preview = TimeFilters.previewAudio(pass, 0).filters.join(',');
    expect(preview.length, lessThan(20000));
    expect(preview, contains('atrim=start_sample=3600000:end_sample=8400000'));
    // A seek to 201 s starts with 1 s of history at the recording midpoint.
    expect(TimeFilters.previewAudio(pass, 201 * 48000).skippedInput, 6000000);
  });

  final ffmpeg = File(
    const String.fromEnvironment(
      'SOUND_TEST_FFMPEG',
      defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
    ),
  ).absolute;
  if (!ffmpeg.existsSync()) return;

  late File data;
  setUp(() async {
    final work = await Directory.systemTemp.createTemp('pam curve timing ');
    addTearDown(() => work.delete(recursive: true));
    // A 600 Hz test signal on the left and silence on the right.
    final pcm = Int16List(120000 * 2);
    for (var i = 0; i < 120000; i++) {
      pcm[i * 2] = i % 80 < 40 ? 8000 : -8000;
    }
    data = File('${work.path}/input.pcm');
    await data.writeAsBytes(Uint8List.sublistView(pcm));
  });

  Future<Int16List> render(String graph, {int? seek}) async {
    final result = await Process.run(ffmpeg.path, [
      '-v',
      'error',
      '-f',
      's16le',
      '-ar',
      '48000',
      '-ac',
      '2',
      if (seek != null) ...['-ss', (seek / 48000).toStringAsFixed(6)],
      '-i',
      data.path,
      seek == null ? '-filter_complex' : '-af',
      graph,
      '-f',
      's16le',
      '-',
    ], stdoutEncoding: null);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    return Int16List.sublistView(result.stdout as Uint8List);
  }

  for (final preserve in [true, false]) {
    test('entry and exit match export with Preserve pitch $preserve', () async {
      final map = _map(SlowMotionCurve.easeInOut, preserve: preserve);
      final pass = map.plan!.passes.single;
      final exported = await render(TimeFilters(map.plan!).audio);
      expect(exported.length, 4 * 48000 * 2);
      // Count upward crossings over 100 ms of the half-speed plateau.
      var cycles = 0;
      for (var i = 96000 * 2; i < 100800 * 2; i += 2) {
        expect(exported[i + 1], 0);
        if (exported[i] > 0 && exported[i - 2] <= 0) cycles++;
      }
      expect(cycles, closeTo(preserve ? 60 : 30, 1));
      for (final offset in [0, 180000]) {
        final preview = TimeFilters.previewAudio(pass, offset);
        final monitored = await render(
          [
            'aresample=48000:first_pts=0',
            'aformat=sample_fmts=fltp:channel_layouts=stereo',
            ...preview.filters,
          ].join(','),
          seek: preview.skippedInput,
        );
        expect(monitored.length, exported.length - offset * 2);
        for (var i = 0; i < monitored.length; i++) {
          if ((monitored[i] - exported[i + offset * 2]).abs() > 1) {
            fail('Preview diverged at sample $i after seeking to $offset');
          }
        }
      }
    });
  }

  test('a tiny slow section retains its exact number of samples', () async {
    final map = _map(SlowMotionCurve.easeInOut, ms: 4);
    final exported = await render(TimeFilters(map.plan!).audio);
    expect(exported.length, audioFrame(map.duration) * 2);
    expect(exported.last, 0);
    expect(exported[exported.length - 2], isNot(0));
  });
}
