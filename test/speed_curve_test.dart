import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/live_audio.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/export/frame_interpolation.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/speed_curve.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';

import 'source_frame.dart';

const _ffmpeg = String.fromEnvironment(
  'SOUND_TEST_FFMPEG',
  defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
);

Duration _ms(int value) => Duration(milliseconds: value);

Caption _ramp(TimeEdit edit, {int from = 0, int to = 1500}) => Caption(
  id: from + 1,
  text: edit.kind.label,
  start: _ms(from),
  end: _ms(to),
  timing: edit,
);

TimeMap _map(List<Caption> ramps) => TimeMap(
  layers: ramps,
  start: Duration.zero,
  end: ramps.last.end,
  sourceFrame: testSourceFrame,
);

void main() {
  final ramp = TimeEdit.defaults(TimeKind.speedRamp);
  final slow = TimeEdit.defaults(TimeKind.slowMotion);
  test('legacy Slow Motion is constant and curved settings round-trip', () {
    expect(slow.toJson(), isNot(contains('slowCurve')));
    expect(
      TimeEdit.fromJson(slow.toJson()).slowCurve,
      SlowMotionCurve.constant,
    );
    for (final curve in SlowMotionCurve.values) {
      final edit = slow.copyWith(slowCurve: curve, preservePitch: false);
      final saved = Caption.fromJson(_ramp(edit).toJson()).timing!;
      expect(saved, edit);
      expect(saved.slowCurve, curve);
      expect(saved.hashCode, edit.hashCode);
      if (curve != SlowMotionCurve.constant) {
        expect(
          saved,
          isNot(edit.copyWith(slowCurve: SlowMotionCurve.constant)),
        );
      }
    }
    for (final bad in [null, 3, false, 'unknown']) {
      expect(
        () => TimeEdit.fromJson({...slow.toJson(), 'slowCurve': bad}),
        throwsFormatException,
      );
    }
    expect(
      () => TimeEdit.fromJson({...ramp.toJson(), 'slowCurve': 'easeIn'}),
      throwsFormatException,
    );
  });

  for (final (curve, start, end, inputMs) in [
    (SlowMotionCurve.constant, .5, .5, 1000),
    (SlowMotionCurve.easeIn, 1.0, .5, 1125),
    (SlowMotionCurve.easeOut, .5, 1.0, 1125),
    (SlowMotionCurve.easeInOut, 1.0, 1.0, 1250),
  ]) {
    test('$curve eases only the selected ends and holds the target speed', () {
      final edit = slow.copyWith(slowCurve: curve);
      expect(edit.outputDuration(_ms(inputMs)), _ms(2000));
      expect(edit.speedAt(0), start);
      expect(edit.speedAt(.125), (start + .5) / 2);
      for (final t in [.25, .5, .75]) {
        expect(edit.speedAt(t), .5);
      }
      expect(edit.speedAt(.875), (end + .5) / 2);
      expect(edit.speedAt(1), end);
      expect(edit.inputForOutput(_ms(2000), _ms(4000)), _ms(inputMs));
      for (final speed in [.125, .25, .68, .999999, 1.0]) {
        final timing = edit.copyWith(speed: speed);
        final map = _map([_ramp(timing)]);
        final pass = map.plan!.passes.single;
        expect(pass.preservePitch, isTrue);
        expect(pass.sourceFraction(0), 0);
        expect(pass.sourceFraction(1), 1);
        for (var i = 0; i <= 200; i++) {
          final t = i / 200;
          expect(
            pass.outputFraction(timing.sourceFraction(t)),
            closeTo(t, 1e-12),
          );
          final source = _ms(1500) * t;
          final restored = map.sourceAt(map.outputAt(source));
          expect(
            (restored - source).inMicroseconds.abs(),
            lessThanOrEqualTo(1),
          );
        }
      }
    });
  }

  test('RIFE follows the slower middle even when the ends skip frames', () {
    final edit = slow.copyWith(
      speed: .125,
      slowCurve: SlowMotionCurve.easeInOut,
    );
    final plan = _map([_ramp(edit)]).plan!;
    expect(plan.duration, lessThan(_ms(6000)));
    expect(plan.canInterpolate(sourceFps: 240, outputFps: 60), isTrue);
    expect(plan.canInterpolate(sourceFps: 240, outputFps: 30), isFalse);
    for (final mode in [
      FrameInterpolation.rifeBalanced,
      FrameInterpolation.rifeMaxQuality,
    ]) {
      final graph = TimeFilters(
        plan,
        interpolation: mode,
      ).video('60', 60, pixels: 32 * 32, sourceFps: 240);
      expect(graph, contains('pamrife=input_frames=360'));
      expect(graph, contains(":position='"));
    }
  });

  test('old ramps stay linear and only known ramp curves load', () {
    final legacy = ramp.toJson()..remove('curve');
    expect(TimeEdit.fromJson(legacy), ramp);
    for (final curve in SpeedCurve.values) {
      final layer = _ramp(ramp.copyWith(curve: curve));
      final saved = Caption.fromJson(layer.toJson());
      expect(saved, layer);
      expect(saved.hashCode, layer.hashCode);
      expect(saved.timing!.copyWith(speed: 3).curve, curve);
      if (curve != SpeedCurve.linear) expect(saved.timing, isNot(ramp));
    }
    for (final bad in [null, 2, false, 'unknown']) {
      expect(
        () => TimeEdit.fromJson({...legacy, 'curve': bad}),
        throwsFormatException,
      );
    }
    expect(
      () => TimeEdit.fromJson({
        ...TimeEdit.defaults(TimeKind.slowMotion).toJson(),
        'curve': 'easeIn',
      }),
      throwsFormatException,
    );
  });

  for (final (curve, duration, speed, source) in [
    (SpeedCurve.linear, 1200, 1.25, .35),
    (SpeedCurve.easeIn, 1500, .875, .3125),
    (SpeedCurve.easeOut, 1000, 1.625, .375),
    (SpeedCurve.easeInOut, 1200, 1.25, .3125),
  ]) {
    test('$curve uses integrated speed for video, live audio and export', () {
      final edit = ramp.copyWith(curve: curve);
      final map = _map([_ramp(edit)]);
      expect(map.duration, _ms(duration));
      expect(edit.speedAt(0), .5);
      expect(edit.speedAt(.5), speed);
      expect(edit.speedAt(1), 2);
      expect(edit.sourceFraction(.5), closeTo(source, 1e-12));
      expect(map.sourceAt(map.duration ~/ 2), _ms(1500) * source);
      expect(edit.inputForOutput(_ms(duration ~/ 2), _ms(1500)), _ms(750));
      final mixer = LiveAudioMixer(map, AudioMix(const []));
      final halfway = mixer.length / 2;
      final sample = audioFrame(_ms(1500) * source);
      expect(mixer.lookAhead(halfway, halfway + 1).first, sample);
      // All four durations fit an even number of export audio windows.
      expect(
        TimeFilters(map.plan!).audio,
        contains('atrim=start_sample=$sample:'),
      );
    });

    test('$curve is reversible across the full range of speeds', () {
      for (final (a, b) in [
        (.125, 8.0),
        (8.0, .125),
        (1.00001, 1.0),
        (.2, .2),
      ]) {
        final edit = ramp.copyWith(curve: curve, speed: a, endSpeed: b);
        final map = _map([_ramp(edit)]);
        final pass = map.plan!.passes.single;
        expect(pass.curve, curve);
        for (var i = 0; i <= 200; i++) {
          final t = i / 200;
          expect(
            pass.outputFraction(edit.sourceFraction(t)),
            closeTo(t, 1e-12),
          );
          final source = _ms(1500) * t;
          final restored = map.sourceAt(map.outputAt(source));
          expect(
            (restored - source).inMicroseconds.abs(),
            lessThanOrEqualTo(5),
          );
        }
      }
    });
  }

  test(
    'FFmpeg and preview select identical frames across adjacent speed curves',
    () async {
      final ramps = <Caption>[];
      for (final curve in SlowMotionCurve.values) {
        final from = ramps.length * 817;
        ramps.add(
          _ramp(
            slow.copyWith(slowCurve: curve, speed: .125),
            from: from,
            to: from + 817,
          ),
        );
      }
      for (final curve in SpeedCurve.values) {
        for (final (a, b) in [(.125, 8.0), (2.0, .5), (.125, .375)]) {
          final from = ramps.length * 817;
          ramps.add(
            _ramp(
              ramp.copyWith(curve: curve, speed: a, endSpeed: b),
              from: from,
              to: from + 817,
            ),
          );
        }
      }
      final plan = _map(ramps).plan!;
      const fps = 30000 / 1001;
      final grid = FrameGrid(Duration.zero, plan.duration, fps);
      final graph = TimeFilters(plan).video('30000/1001', fps, pixels: 32 * 32);
      // Read each output frame's original input index before encoding.
      final result = await Process.run(_ffmpeg, [
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=32x32:rate=30000/1001:duration=14',
        '-vf',
        graph,
        '-stats_enc_pre',
        'pipe:1',
        '-stats_enc_pre_fmt',
        '{ni}',
        '-f',
        'null',
        '-',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final frames = const LineSplitter().convert(result.stdout as String);
      expect(frames.map(int.parse), [
        for (var i = 0; i < grid.count; i++) plan.sample(i, grid).index,
      ]);
    },
    skip: !File(_ffmpeg).existsSync(),
  );
}
