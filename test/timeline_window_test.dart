import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';

void main() {
  const duration = Duration(microseconds: 12000123);
  const second = Duration(seconds: 1);
  final full = fullTimeline(duration);

  test('seeks and pan retain fractional timestamps up to the last frame', () {
    expect(full.timeAt(.5), const Duration(microseconds: 6000062));
    expect(full.timeAt(1.1), duration);
    final end = full.zoom(.001, 1, duration);
    expect(end.end, duration);
    expect(end.span, const Duration(milliseconds: 100));
    expect(end.pan(second, duration), end);
    expect(end.pan(-duration, duration).start, Duration.zero);
    expect(end.zoom(200, .5, duration), full);
    for (final point in [
      end.start,
      duration - const Duration(microseconds: 1),
      duration,
    ]) {
      expect(end.timeAt(end.fraction(point)), point);
    }
  });

  test('fit pads the selection and clips each edge to the source', () {
    expect(fitTimeline(duration, Duration.zero, second), (
      start: Duration.zero,
      end: const Duration(milliseconds: 1050),
    ));
    expect(fitTimeline(duration, duration - second, duration), (
      start: duration - const Duration(milliseconds: 1050),
      end: duration,
    ));
    expect(fitTimeline(duration, second, second), full);
    expect(full.intersects(duration, duration + second), isFalse);
    expect(full.intersects(-second, Duration.zero), isFalse);
  });

  test('ticks stay on the recording grid when the window moves', () {
    final shifted = full
        .zoom(.01, .5, duration)
        .pan(const Duration(milliseconds: 4), duration);
    final step = shifted.tickStep(1000);
    expect(step, const Duration(milliseconds: 20));
    expect(shifted.ticks(step).map((t) => t.inMilliseconds), [
      5960,
      5980,
      6000,
      6020,
      6040,
      6060,
    ]);
    expect(fullTimeline(Duration.zero).ticks(step), isEmpty);
  });

  test('ticks can count from the start of the cut', () {
    const origin = Duration(milliseconds: 2250);
    final window = (
      start: const Duration(milliseconds: 1000),
      end: const Duration(milliseconds: 4300),
    );
    expect(
      window
          .ticks(second, origin: origin)
          .map((t) => (t - origin).inMilliseconds),
      [-1000, 0, 1000, 2000],
    );
    expect(window.ticks(second).map((t) => t.inMilliseconds), [
      1000,
      2000,
      3000,
      4000,
    ]);
  });
}
