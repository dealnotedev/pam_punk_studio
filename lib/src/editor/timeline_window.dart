import 'dart:math' as math;

import 'timeline_position.dart';

/// A view on the editor ruler. Moving it never edits the trim or the project.
typedef TimelineWindow = ({Duration start, Duration end});

TimelineWindow fullTimeline(Duration duration) =>
    (start: Duration.zero, end: duration);

TimelineWindow fitTimeline(Duration duration, Duration start, Duration end) {
  if (end <= start) return fullTimeline(duration);
  final padding = (end - start) ~/ 20;
  return (
    start: clampTimelinePosition(start - padding, Duration.zero, duration),
    end: clampTimelinePosition(end + padding, Duration.zero, duration),
  );
}

extension TimelineScale on TimelineWindow {
  Duration get span => end - start;
  bool containsTime(Duration t) => start <= t && t <= end;
  bool intersects(Duration from, Duration until) => from < end && start < until;

  double fraction(Duration t) => span <= Duration.zero
      ? 0
      : ((t - start).inMicroseconds / span.inMicroseconds).clamp(0.0, 1.0);

  Duration timeAt(double fraction) => start + span * fraction.clamp(0.0, 1.0);

  /// The part of this ruler that still has footage, including trim margins.
  TimelineWindow media(Duration duration) => (
    start: clampTimelinePosition(start, Duration.zero, duration),
    end: clampTimelinePosition(end, Duration.zero, duration),
  );

  TimelineWindow pan(Duration by, Duration duration) {
    // A shorter edit can leave empty space on the right. Allow scrolling
    // back into the recording without ever forcing a pan in reverse.
    final last = duration - span;
    final rightmost = start > last ? start : last;
    final left = clampTimelinePosition(
      start + by,
      Duration.zero,
      rightmost.isNegative ? Duration.zero : rightmost,
    );
    return (start: left, end: left + span);
  }

  TimelineWindow zoom(double factor, double anchor, Duration duration) {
    const minSpan = Duration(milliseconds: 100);
    if (factor >= 1 && span >= duration) return this;
    if (duration <= minSpan) return fullTimeline(duration);
    final length = clampTimelinePosition(span * factor, minSpan, duration);
    final left = clampTimelinePosition(
      timeAt(anchor) - length * anchor,
      Duration.zero,
      duration - length,
    );
    return (start: left, end: left + length);
  }

  // Major ticks stay on whole steps from their origin, even after a pan.
  Duration tickStep(double width) {
    final target = span.inMicroseconds / math.max(1, width / 90);
    const steps = [
      10,
      20,
      50,
      100,
      200,
      500,
      1000,
      2000,
      5000,
      10000,
      15000,
      30000,
      60000,
      120000,
      300000,
      600000,
      900000,
      1800000,
      3600000,
    ];
    for (final ms in steps) {
      if (ms * 1000 >= target) return Duration(milliseconds: ms);
    }
    return Duration(hours: (target / Duration.microsecondsPerHour).ceil());
  }

  /// Ticks fall on whole steps from [origin]. The layer editor counts from
  /// the start of the cut, so its labels read 0:00, 0:05 and so on.
  Iterable<Duration> ticks(
    Duration step, {
    Duration origin = Duration.zero,
  }) sync* {
    final us = step.inMicroseconds;
    if (span <= Duration.zero || us <= 0) return;
    final offset = start.inMicroseconds - origin.inMicroseconds;
    // Round up to the next whole step on either side of the origin.
    final first =
        origin.inMicroseconds +
        (offset >= 0 ? (offset + us - 1) ~/ us * us : -(-offset ~/ us * us));
    for (var time = first; time <= end.inMicroseconds; time += us) {
      yield Duration(microseconds: time);
    }
  }
}
