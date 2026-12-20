part of 'caption_controller.dart';

/// A Pause between two slow motions moves the end of the first one.
/// Its speed determines the new frame in either direction, even over
/// the still frame where the usual video-to-recording map is constant.
final class PauseRoll {
  PauseRoll._(this.left, this.right, TimeMap map, Duration original) {
    _from = left.start < map.start ? map.start : left.start;
    _origin = map.timelinePosition(_from);
    final to = right.end > map.end ? map.end : right.end;
    // Leave each neighbor one recording frame, or its shorter span at
    // pointer down. A drag can always return to the original cut.
    final first = _from + map.sourceFrame;
    final last = to - map.sourceFrame - TimeKind.pause.duration;
    min = first < original ? first : original;
    max = last > original ? last : original;
  }

  final Caption left, right;
  late final Duration _from, _origin;
  late final Duration min, max;

  Duration position(Duration source) =>
      _origin + left.timing!.outputDuration(source - _from);

  Duration sourceAt(Duration position) {
    final input = left.timing!.inputForOutput(position - _origin, max - _from);
    return clampTimelinePosition(_from + input, min, max);
  }
}
