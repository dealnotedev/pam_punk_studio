import '../../media/time_plan.dart';
import '../time/time_edit.dart';
import '../time/time_map.dart';
import '../timeline_position.dart';
import 'caption.dart';
import 'caption_controller.dart';

enum LayerHandle {
  start,
  span,
  end,
  group;

  bool get moves => this == span || this == group;

  /// A moved layer is easiest to see after its entrance. The end is
  /// exclusive, so even a subframe bar previews inside its own interval.
  Duration preview(Caption bar, TimeMap map, double? frameRate) {
    if (this == span) return bar.restPosition;
    if (this != end) return bar.start;
    final last = map.frameBefore(bar.end, frameRate);
    return last < bar.start ? bar.start : last;
  }
}

/// One bar as it was when a step, drag or timecode edit began. [bar] is
/// always on the ruler. [original] is what the handles edit: recording
/// frames for a time edit, the visible pass for any other layer.
final class LayerTiming {
  LayerTiming(
    CaptionController controller,
    Caption source, {
    required this.bar,
    required this.frameRate,
    required Duration duration,
    this.group = false,
  }) : original = !group && source.isTime ? source : bar,
       map = controller.timeMap,
       gap = !group && source.isTime
           ? controller.timeBounds(source)
           : (min: Duration.zero, max: duration),
       roll = !group && source.timing?.kind == TimeKind.pause
           ? controller.pauseRoll(source.id)
           : null;

  final Caption bar, original;
  final TimeMap map;
  final double? frameRate;
  final bool group;
  final ({Duration min, Duration max}) gap;
  final PauseRoll? roll;

  TimeEdit? get _edit => group ? null : original.timing;
  bool get pause => _edit?.kind == TimeKind.pause;
  bool speedHandle(LayerHandle part) =>
      !part.moves && _edit?.kind.isSpeedChange == true;

  /// A hold moves by its left edge. Only the right edge edits the hold.
  /// A Freeze & Skip outside the cut shows its recording interval instead.
  bool get holds =>
      pause ||
      _edit?.kind == TimeKind.freezeFrame &&
          !original.bypassed &&
          map.includes(original);

  Duration get _length => original.end - original.start;
  Duration get _latest => gap.max - _length;
  bool get locked => roll == null ? gap.min >= _latest : roll!.min >= roll!.max;

  // A typed Start refers to the ruler without the moving edit. The edit's
  // own speed or hold must not distort its destination.
  late final _others = map.without(original);

  ({Duration min, Duration max}) get startBounds {
    if (roll case final cut?) {
      return (min: cut.position(cut.min), max: cut.position(cut.max));
    }
    return (
      min: _others.timelinePosition(gap.min),
      max: _others.timelinePosition(_latest),
    );
  }

  Duration sourceAt(Duration start) =>
      roll?.sourceAt(start) ??
      clampTimelinePosition(_others.timeEditSource(start), gap.min, _latest);

  /// Keep one video frame where possible. Sounds can be shorter and
  /// recorded cues must stay within the available audio.
  ({Duration min, Duration max}) bounds(LayerHandle edge) {
    final step = original.isSound
        ? const Duration(milliseconds: 1)
        : stepTimelineFrame(Duration.zero, frameRate, 1);
    final minimum = step > _length ? _length : step;
    var (:min, :max) = gap;
    if (original.isCue) {
      final origin = original.start - original.soundOffset;
      if (origin > min) min = origin;
      if (original.soundDuration < max - origin) {
        max = origin + original.soundDuration;
      }
    }
    return edge == LayerHandle.start
        ? (min: min, max: original.end - minimum)
        : (min: original.start + minimum, max: max);
  }

  /// Exact recording fields and handles share the same trim limits. A
  /// field validates them before submission, a dragged edge stops there.
  Caption trim(LayerHandle edge, Duration time) => edge == LayerHandle.start
      ? original.trimTo(time, original.end)
      : original.trimTo(original.start, time);

  /// Where the dragged speed handle will be when it reaches a recording
  /// timestamp. Only the part of the range inside the cut changes speed.
  Duration speedEdgeAt(LayerHandle edge, Duration source) =>
      edge == LayerHandle.start
      ? bar.start + (source - original.start)
      : bar.start + map.editBarLength(trim(edge, source));

  /// A cue plays for [length] starting at [anchor] on the recording.
  Duration speedCueEnd(LayerHandle edge, Duration anchor, Duration length) {
    final edit = _edit!;
    final from = original.start < map.start ? map.start : original.start;
    final until = gap.max < map.end ? gap.max : map.end;
    if (edge != LayerHandle.end ||
        original.bypassed ||
        !edit.hasVariableSpeed ||
        anchor <= from ||
        anchor >= until) {
      return speedEdgeAt(edge, anchor) + length;
    }

    // Extending the ramp also moves the cue's start. The output remaining
    // after that start grows monotonically. Find the shortest ramp that
    // fits the cue, using the same curve as preview and export.
    final start = bar.start + (from - original.start);
    TimePass ramp(int endUs) {
      final to = Duration(microseconds: endUs);
      return TimePass(
        from: from,
        to: to,
        start: start,
        end: start + edit.outputDuration(to - from),
        initial: edit.speed,
        finalRate: edit.kind == TimeKind.speedRamp ? edit.endSpeed : edit.speed,
        curve: edit.curve,
        slowCurve: edit.slowCurve,
      );
    }

    var low = anchor.inMicroseconds;
    var high = until.inMicroseconds;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final pass = ramp(mid);
      if (pass.end - pass.outputAt(anchor) < length) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    // Past the cut the ramp stops growing. The cue can end in the margin.
    return ramp(low).outputAt(anchor) + length;
  }

  Caption moveTo(Duration start) =>
      original.copyWith(start: start, end: start + _length);

  /// Step from the frame where the picture switches, even when the edge
  /// is between frames or a few microseconds before a frame boundary.
  Caption step(LayerHandle handle, int direction) {
    final position = handle == LayerHandle.end ? bar.end : bar.start;
    final from = map.edgeFrame(position, frameRate);
    final target = map.stepVideoFrame(from, frameRate, direction);
    return adjust(handle, target - position);
  }

  /// [delta] is always measured on the ruler from the original bar.
  Caption adjust(LayerHandle handle, Duration delta) {
    // Several recording edges can round to the same video timestamp.
    if (delta == Duration.zero) return original;
    if (handle.moves) {
      return moveTo(
        roll?.sourceAt(bar.start + delta) ??
            clampTimelinePosition(original.start + delta, gap.min, _latest),
      );
    }
    final start = handle == LayerHandle.start;
    var requested = (start ? original.start : original.end) + delta;
    final edit = _edit;
    if (!start && edit != null) {
      if (holds) {
        final hold = clampTimelinePosition(
          edit.hold + delta,
          TimeEdit.minHold,
          TimeEdit.maxHold,
        );
        return original.copyWith(timing: edit.copyWith(hold: hold));
      }
      if (!original.bypassed && !edit.kind.holdsFrame) {
        requested = _sourceEnd(edit, bar.end - bar.start + delta);
      }
    }
    final (:min, :max) = bounds(handle);
    return trim(handle, clampTimelinePosition(requested, min, max));
  }

  // Only the part inside the cut changes speed. Both margins stay at
  // normal speed, in either direction of the conversion.
  Duration _sourceEnd(TimeEdit edit, Duration length) {
    final from = original.start < map.start ? map.start : original.start;
    final input = map.end - from;
    final desired = length - (from - original.start);
    if (input <= Duration.zero || desired <= Duration.zero) {
      return from + desired;
    }
    final output = edit.outputDuration(input);
    if (desired >= output) return map.end + (desired - output);
    return from + edit.inputForOutput(desired, input);
  }

  /// Where a proposed step will appear on the ruler. A screen reader
  /// announces the same cut that will be drawn when the step is applied.
  ({Duration start, Duration end})? stepInterval(
    CaptionController controller,
    Caption next,
  ) {
    if (next.unmoved(original) == original) return null;
    if (group && map.edits.isNotEmpty) {
      return controller.groupStepBounds(original.groupId!, next.start);
    }
    final start =
        roll?.position(next.start) ?? bar.start + (next.start - original.start);
    final length = !group && next.isTime
        ? map.editBarLength(next)
        : next.end - next.start;
    return (start: start, end: start + length);
  }

  /// Edits to a projected bar reach the controller on the video clock.
  /// It maps them back to the recording when the layer follows footage.
  Caption _forStorage(Caption layer) =>
      !layer.isTime && !layer.outputTime && map.plan != null
      ? layer.copyWith(outputTime: true)
      : layer;

  bool unchanged(Caption next, Caption current) =>
      !group && current == _forStorage(next).unmoved(current);

  /// Apply one proposal and return its actual preview position after the
  /// controller has resolved limits, footage bindings and linked layers.
  Duration? apply(
    CaptionController controller,
    Caption next,
    LayerHandle handle, {
    Object? coalesceKey,
    void Function(Caption)? onConflict,
  }) {
    if (controller.gestureActive && next.unmoved(original) == original) {
      controller.restoreGestureOrigin();
      return handle.preview(bar, map, frameRate);
    }
    if (group) {
      final moved = controller.moveGroup(
        next.start,
        timeline: true,
        stopAtEdits: true,
        onConflict: onConflict,
        coalesceKey: (LayerHandle.group, next.groupId),
      );
      return moved ? controller.timelineGroupBounds?.start : null;
    }
    if (pause && handle == LayerHandle.span) {
      controller.movePause(next.start, coalesceKey: coalesceKey);
    } else {
      controller.update(_forStorage(next), coalesceKey: coalesceKey);
    }
    final selected = controller.selected;
    if (selected == null) return null;
    return handle.preview(
      controller.timelineSpan(selected),
      controller.timeMap,
      frameRate,
    );
  }
}
