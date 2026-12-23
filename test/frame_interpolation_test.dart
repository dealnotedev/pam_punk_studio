import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/export/frame_interpolation.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';
import 'package:pam_punk_studio/src/media/time_plan.dart';

TimePass _slow({
  double speed = .25,
  Duration from = Duration.zero,
  Duration start = Duration.zero,
  Duration length = const Duration(seconds: 1),
}) => TimePass(
  from: from,
  to: from + length,
  start: start,
  end: start + length * (1 / speed),
  initial: speed,
  finalRate: speed,
);

void main() {
  const pixels = 1920 * 1080;
  for (final (mode, preset) in [
    (FrameInterpolation.rifeBalanced, 'balanced'),
    (FrameInterpolation.rifeMaxQuality, 'max_quality'),
  ]) {
    test('$mode only replaces retiming on passes with missing pictures', () {
      final plan = TimePlan([
        _slow(speed: .5),
        _slow(
          from: const Duration(seconds: 1),
          start: const Duration(seconds: 2),
        ),
        _slow(
          speed: .125,
          from: const Duration(seconds: 2),
          start: const Duration(seconds: 6),
        ),
      ]);
      final plain = TimeFilters(plan);
      final ai = TimeFilters(plan, interpolation: mode);
      expect(plan.canInterpolate(sourceFps: 60, outputFps: 30), isTrue);
      final result = ai.prepareVideo('30', 30, pixels: pixels, sourceFps: 60);
      expect(result.scratchBytes, 0);
      expect('pamrife'.allMatches(result.graph), hasLength(2));
      expect(result.graph, contains('trim=start_frame=0:end_frame=60,settb='));
      expect(
        result.graph,
        contains(
          'trim=start_frame=60:end_frame=120,'
          'pamrife=input_frames=60:output_frames=120:fps=30:preset=$preset[tvout1]',
        ),
      );
      expect(
        result.graph,
        contains(
          'trim=start_frame=120:end_frame=180,'
          'pamrife=input_frames=60:output_frames=240:fps=30:preset=$preset[tvout2]',
        ),
      );
      final repeat = plain.video('30', 30, pixels: pixels, sourceFps: 60);
      expect(repeat, isNot(contains('pamrife')));
      expect(repeat, contains('ceil('));
      expect(ai.audio, plain.audio);
    });

    test('$mode uses grid counts and an exact fractional frame rate', () {
      final plan = TimePlan([
        _slow(length: const Duration(milliseconds: 1001)),
      ]);
      final graph = TimeFilters(plan, interpolation: mode).video(
        '60000/1001',
        60000 / 1001,
        pixels: pixels,
        sourceFps: 120000 / 1001,
      );
      expect(
        graph,
        contains(
          'pamrife=input_frames=120:output_frames=240:fps=60000/1001:preset=$preset',
        ),
      );
      expect(graph, isNot(contains('ceil(')));
    });

    test('$mode uses actual input and output spans at an off-grid cut', () {
      const cut = Duration(milliseconds: 17);
      final plan = TimePlan([
        _slow(speed: 1, length: cut),
        _slow(from: cut, start: cut, length: const Duration(milliseconds: 79)),
      ]);
      final ai = TimeFilters(plan, interpolation: mode);
      expect(
        ai.video('60', 60, pixels: 320 * 180),
        contains(
          'trim=start_frame=1:end_frame=6,'
          'pamrife=input_frames=5:output_frames=18:fps=60:preset=$preset',
        ),
      );
    });
  }

  test(
    'a large reverse pass does not absorb a slow replay of the same frames',
    () {
      final plan = TimePlan([
        const TimePass(
          from: Duration.zero,
          to: Duration(seconds: 1),
          start: Duration.zero,
          end: Duration(seconds: 1),
          mode: PassMode.reverse,
        ),
        _slow(start: const Duration(seconds: 1)),
      ]);
      final result = TimeFilters(
        plan,
        interpolation: FrameInterpolation.rifeMaxQuality,
      ).prepareVideo('60', 60, pixels: 3840 * 2160);
      expect(result.scratchBytes, 3840 * 2160 * 60 * 3 ~/ 2);
      expect(result.graph, contains('pamloop=slot=0:plays=1:backwards=1'));
      expect(
        result.graph,
        contains(
          'pamrife=input_frames=60:output_frames=240:fps=60:preset=max_quality',
        ),
      );
    },
  );

  for (final (source, rate, fps, us) in [
    (119.99954, '60', 60.0, 112500),
    (119.879, '60000/1001', 60000 / 1001, 112613),
  ]) {
    test('a rounding gap at $source fps at half speed skips interpolation', () {
      final plan = TimePlan([
        _slow(speed: .5, length: Duration(microseconds: us)),
      ]);
      final grid = FrameGrid(Duration.zero, plan.duration, fps);
      final span = plan.frames(0, grid, sourceFps: source);
      expect((span.input, span.output), (13, 14));
      expect(plan.canInterpolate(sourceFps: source, outputFps: fps), isFalse);
      final plain = TimeFilters(plan)
          .video(rate, fps, pixels: pixels, sourceFps: source);
      for (final mode in FrameInterpolation.values) {
        final result = TimeFilters(
          plan,
          interpolation: mode,
        ).video(rate, fps, pixels: pixels, sourceFps: source);
        expect(result, plain);
      }
    });
  }

  test('one picture, ramps, holds and reverse keep their usual export', () {
    for (final pass in [
      _slow(speed: .125, length: const Duration(milliseconds: 17)),
      for (final mode in PassMode.values)
        TimePass(
          from: Duration.zero,
          to: const Duration(seconds: 1),
          start: Duration.zero,
          end: const Duration(seconds: 4),
          mode: mode,
          initial: .125,
          finalRate: mode == PassMode.forward ? .375 : .125,
        ),
    ]) {
      final plan = TimePlan([pass]);
      expect(plan.canInterpolate(sourceFps: 60, outputFps: 60), isFalse);
      final plain = TimeFilters(plan).video('60', 60, pixels: pixels);
      for (final mode in FrameInterpolation.values) {
        final result = TimeFilters(
          plan,
          interpolation: mode,
        ).video('60', 60, pixels: pixels);
        expect(result, plain);
      }
    }
  });
}
