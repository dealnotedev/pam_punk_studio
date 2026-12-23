import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';

void main() {
  const duration = Duration(microseconds: 12000123);
  const second = Duration(seconds: 1);
  final full = fullTimeline(duration);

  test('a shorter recording never reverses an outward pan', () {
    final ruler = fullTimeline(second * 11);
    final media = second * 7;
    var view = ruler;
    for (var i = 0; i < 10; i++) {
      view = view.pan(const Duration(milliseconds: 16), media);
      expect(view, ruler);
    }
    expect(view.media(media), fullTimeline(media));
    expect(view.zoom(1.25, .5, media), view);
    expect(view.zoom(.5, 0, media).span, ruler.span ~/ 2);
  });

  test('a view over the end can pan back without snapping to the end', () {
    final view = (start: second * 3, end: second * 9);
    final media = second * 7;
    expect(view.pan(second, media), view);
    expect(view.pan(Duration.zero, media), view);
    expect(view.pan(-second, media), (start: second * 2, end: second * 8));
    expect(view.media(media), (start: second * 3, end: media));
    expect(view.media(second), (start: second, end: second));
  });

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
