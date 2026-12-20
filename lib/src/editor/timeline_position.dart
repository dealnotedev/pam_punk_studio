import '../media/frame_grid.dart';

enum TimelineTarget { start, playhead, end }

/// The shortest cut is measured on the recording, regardless of playback
/// speed. A shorter recording can only be used in full.
Duration minimumCut(Duration recording) {
  const minimum = Duration(milliseconds: 100);
  return recording < minimum ? recording : minimum;
}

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

/// The ruler uses the nominal recording rate even above the preview limit.
double timelineFrameRate(double? rate) =>
    rate != null && rate.isFinite && rate > 0 ? rate : 30.0;

// The player can truncate timestamps by up to one microsecond.
int? _playerFrame(Duration position, double rate) {
  final frame = roundedFrame(position, rate);
  final distance = frameMicroseconds(frame, rate) - position.inMicroseconds;
  return distance.abs() <= 1 ? frame : null;
}

/// Restore frame timestamps truncated by the player without snapping seeks
/// or variable-rate samples that are between nominal frames.
Duration playerFramePosition(Duration position, double? frameRate) {
  if (frameRate == null || !frameRate.isFinite || frameRate <= 0) {
    return position;
  }
  final frame = _playerFrame(position, frameRate);
  return frame == null ? position : frameTime(frame, frameRate);
}

/// Moves to the adjacent timestamp on the source's nominal frame grid.
Duration stepTimelineFrame(
  Duration position,
  double? frameRate,
  int direction,
) {
  final rate = timelineFrameRate(frameRate);
  final frame = _playerFrame(position, rate);
  final next = direction > 0
      ? (frame ?? frameShown(position, rate)) + 1
      : (frame ?? outputFrame(position, rate)) - 1;
  return frameTime(next, rate);
}
