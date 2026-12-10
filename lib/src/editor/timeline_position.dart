enum TimelineTarget { start, playhead, end }

({Duration min, Duration max}) timelineBounds(
  TimelineTarget target, {
  required Duration duration,
  required Duration start,
  required Duration end,
  required Duration minimumRange,
}) => switch (target) {
  TimelineTarget.start => (
    min: Duration.zero,
    max: clampTimelinePosition(end - minimumRange, Duration.zero, duration),
  ),
  TimelineTarget.playhead => (min: Duration.zero, max: duration),
  TimelineTarget.end => (
    min: clampTimelinePosition(start + minimumRange, Duration.zero, duration),
    max: duration,
  ),
};

Duration clampTimelinePosition(Duration position, Duration min, Duration max) {
  if (position < min) return min;
  if (position > max) return max;
  return position;
}

/// Moves to the adjacent timestamp on the source's nominal frame grid.
Duration stepTimelineFrame(
  Duration position,
  double? frameRate,
  int direction,
) {
  final rate = frameRate != null && frameRate.isFinite && frameRate > 0
      ? frameRate
      : 30.0;
  final period = Duration.microsecondsPerSecond / rate;
  final frame = position.inMicroseconds / period;
  final nearest = frame.round();
  // Frame timestamps reported by the player may be truncated to microseconds.
  final onFrame = (nearest * period - position.inMicroseconds).abs() <= 1;
  final next = direction > 0
      ? (onFrame ? nearest : frame.floor()) + 1
      : (onFrame ? nearest : frame.ceil()) - 1;
  return Duration(microseconds: (next * period).round());
}
