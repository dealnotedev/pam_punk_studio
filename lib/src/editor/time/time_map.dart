import 'package:flutter/foundation.dart' show listEquals;

import '../../media/frame_grid.dart';
import '../../media/time_plan.dart';
import '../text/caption.dart';
import '../timeline_position.dart';
import 'time_edit.dart';

Duration _min(Duration a, Duration b) => a < b ? a : b;
Duration _max(Duration a, Duration b) => a > b ? a : b;

Duration _passLength(TimeEdit edit, Duration input) =>
    edit.kind == TimeKind.pause
    ? edit.hold
    : _max(
        const Duration(microseconds: 1),
        edit.outputDuration(input) ~/ edit.passCount,
      );

/// A pause plays a hold without consuming footage. Every other edit
/// replaces its source range with one or more passes of equal length.
List<TimePass> _editPasses(
  TimeEdit edit,
  Duration from,
  Duration to,
  Duration start,
) {
  final kind = edit.kind;
  final pause = kind == TimeKind.pause;
  final count = edit.passCount;
  final length = _passLength(edit, to - from);
  final speed = kind.isSpeedChange ? edit.speed : 1.0;
  return List.unmodifiable([
    for (var i = 0; i < count; i++)
      TimePass(
        from: from,
        to: pause ? from : to,
        start: start + length * i,
        end: start + length * (i + 1),
        mode: switch (kind) {
          TimeKind.pause || TimeKind.freezeFrame => PassMode.freeze,
          TimeKind.reverse => PassMode.reverse,
          TimeKind.boomerang when i == 1 => PassMode.reverse,
          _ => PassMode.forward,
        },
        mute: edit.muteAudio,
        preservePitch: kind.supportsPreservePitch && edit.preservePitch,
        initial: speed,
        finalRate: kind == TimeKind.speedRamp ? edit.endSpeed : speed,
        curve: edit.curve,
        slowCurve: edit.slowCurve,
      ),
  ]);
}

/// One active edit. The complete [layer] stays on the recording. [source]
/// is the part inside the cut, and [start]–[end] is its bar on the ruler.
/// Only [passes] use the player's zero-based clock.
final class TimeSection {
  TimeSection._(this.layer, Duration origin, Duration to, this.passes)
    : source = (start: origin + passes.first.from, end: to),
      start = origin + passes.first.start,
      end = origin + passes.last.end;

  final Caption layer;
  TimeEdit get timing => layer.timing!;
  final ({Duration start, Duration end}) source;
  final Duration start, end;
  final List<TimePass> passes;

  // Only a clipped performance needs the passes from before the trim.
  late final _whole = _editPasses(
    timing,
    Duration.zero,
    layer.end - layer.start,
    Duration.zero,
  );

  Duration get _first => passes.first.start;
  bool get _pause => timing.kind == TimeKind.pause;

  // A pause plays only its hold. Trimming and insertion also account for
  // the single recording timestamp reserved before the next edit can start.
  Duration get _resume =>
      _pause ? passes.last.end + (source.end - source.start) : passes.last.end;
}

/// The player and encoder start at zero. The editor also shows the untrimmed
/// margins and places the first output sample at the trim's start.
final class TimeMap {
  TimeMap({
    required List<Caption> layers,
    required this.start,
    required this.end,
    required this.sourceFrame,
  }) : edits = List.unmodifiable(Caption.timeTrack(layers)) {
    final active = <TimeSection>[];
    final passes = <TimePass>[];
    void playUntil(Duration to) {
      final from = passes.lastOrNull?.to ?? Duration.zero;
      if (to <= from) return;
      final at = passes.lastOrNull?.end ?? Duration.zero;
      passes.add(
        TimePass(
          from: from,
          to: to,
          start: at,
          end: at + (to - from),
          mode: PassMode.uninterrupted,
        ),
      );
    }

    for (final layer in edits) {
      if (layer.bypassed || end <= start || !layer.intersectsTrim(start, end)) {
        continue;
      }
      final from = _max(layer.start, start);
      final to = _min(layer.end, end);
      if ((active.isNotEmpty && from < active.last.source.end) ||
          to <= from ||
          !layer.timing!.isValid) {
        throw const FormatException('Invalid time track');
      }
      playUntil(from - start);
      final section = TimeSection._(
        layer,
        start,
        to,
        _editPasses(
          layer.timing!,
          from - start,
          to - start,
          passes.lastOrNull?.end ?? Duration.zero,
        ),
      );
      active.add(section);
      passes.addAll(section.passes);
    }
    sections = List.unmodifiable(active);
    if (sections.isEmpty) {
      plan = null;
      return;
    }
    playUntil(end - start);
    plan = TimePlan(passes);
  }

  final Duration start, end;

  /// The complete source track, including bypassed and trimmed-out edits.
  final List<Caption> edits;

  /// Recording reservations on either side of [at]. An edit covering the
  /// point is `after`, so a caller can tell a collision from free space.
  /// A move ignores the layer or group that is leaving its old location.
  ({Caption? before, Caption? after}) neighbors(
    Duration at, {
    int? exceptId,
    int? exceptGroup,
  }) {
    Caption? before;
    for (final other in edits) {
      if (other.id == exceptId ||
          exceptGroup != null && other.groupId == exceptGroup) {
        continue;
      }
      if (other.end > at) return (before: before, after: other);
      before = other;
    }
    return (before: before, after: null);
  }

  TimeMap withCut(Duration from, Duration to) => from == start && to == end
      ? this
      : TimeMap(layers: edits, start: from, end: to, sourceFrame: sourceFrame);

  /// Overlay updates must leave the playback clock running. Only the time
  /// track contributes to this map, including reservations in the margins.
  TimeMap withLayers(List<Caption> layers) {
    final track = layers.where((layer) => layer.isTime);
    if (listEquals(edits, track.toList())) return this;
    return TimeMap(
      layers: layers,
      start: start,
      end: end,
      sourceFrame: sourceFrame,
    );
  }

  /// Moving an edit uses the ruler without its own contribution. Otherwise
  /// every position inside a pause would land on the same recording frame.
  TimeMap without(Caption edit, {bool wholeGroup = false}) => TimeMap(
    layers: [
      for (final other in edits)
        if (other.id != edit.id &&
            !(wholeGroup &&
                edit.groupId != null &&
                other.groupId == edit.groupId))
          other,
    ],
    start: start,
    end: end,
    sourceFrame: sourceFrame,
  );

  /// The edits that actually play, in output order.
  late final List<TimeSection> sections;
  late final _byId = {for (final s in sections) s.layer.id: s};
  TimeSection? section(int id) => _byId[id];

  /// One source frame of the recording this map describes, from its
  /// VideoInfo.sourceFrame. Only steps on the source side use it, never the
  /// output frame grid of the preview or export.
  final Duration sourceFrame;
  late final TimePlan? plan;
  Duration get duration => plan?.duration ?? end - start;
  Duration get timelineEnd => start + duration;

  /// The whole ruler, including both untrimmed margins.
  Duration timelineDuration(Duration recording) =>
      timelineEnd + (recording - end);

  Duration timelineSource(Duration position) {
    if (position < start) return position;
    if (position >= timelineEnd) return end + (position - timelineEnd);
    return sourceAt(position - start);
  }

  Duration timelinePosition(Duration source) => start + outputAt(source);

  /// Whether the edited clip shows [position] on the ruler, in a recording
  /// of [duration]. The margins show the recording, from the end of the cut
  /// on, like [timelineSource] and [stepFrame] count it. The edited clip has
  /// no frame at its end. Its preview would rest on its last frame there,
  /// which starts earlier. When the cut ends with the recording, no margin
  /// follows, so the edited clip still shows there and the playhead rests
  /// on its last frame, like at the end of playback.
  bool showsEdit(Duration position, {required Duration duration}) =>
      plan != null &&
      position >= start &&
      (position < timelineEnd || position == timelineEnd && end >= duration);

  /// The right edge of a hold and its first resumed frame share an image.
  /// Place a new time edit on the free side of the insertion timestamp.
  Duration timeEditSource(Duration position) {
    for (final section in sections) {
      if (position < section.start) break;
      if (section._pause && position == section.end) {
        return section.source.end;
      }
    }
    return timelineSource(position);
  }

  /// Where a time edit added with the playhead at [position] begins. On a
  /// held frame, or within [frame] of an edit's end (where a finished
  /// preview parks), the next free footage is where playback resumes.
  Duration timeInsertionSource(
    Duration position, {
    Duration frame = Duration.zero,
  }) {
    if (_resumedAfter(position - start, frame) case final section?) {
      return section.source.end;
    }
    return timeEditSource(position);
  }

  /// The edit after which playback resumes when [at] on the output clock is
  /// on its hold or within [frame] of its end.
  TimeSection? _resumedAfter(Duration at, Duration frame) {
    for (final section in sections) {
      if (at < section._first) break;
      if (at < section._resume &&
          (section.passes.first.freeze || section._resume - at <= frame)) {
        return section;
      }
    }
    return null;
  }

  /// The recording that a footage layer of [length] covers when its bar
  /// starts at [position] on the ruler. It starts on the frame shown there.
  /// A backward play shows the end of the footage first, so there the
  /// footage ends on that frame instead, when the rest of that play shows
  /// all of it (see [_backwardFootage]). The layer never starts to play
  /// before [position] and keeps its [length]. The result can reach past
  /// either end of the recording. For a new layer on a hold that ends the
  /// cut it lies past the cut, where nothing plays.
  ///
  /// A new layer starts like [timeInsertionSource]: on a hold, or within
  /// [frame] of an edit's end, it starts with the footage that plays next,
  /// also when a backward play shows that footage. A layer that moves,
  /// toward the end of the video for a positive [direction] and toward its
  /// start for a negative one, follows [position] exactly instead. On a
  /// Freeze & Skip hold it then starts on the skipped footage in proportion
  /// to its place on the hold, where [project] shows that footage. Its bar
  /// lands on [position] or just beyond it in the direction it moves, so
  /// every keyboard step moves it, also onto a hold or the last frame of an
  /// edit. Toward the end it skips a Pause.
  ({Duration start, Duration end}) footageAt(
    Duration position,
    Duration length, {
    Duration frame = Duration.zero,
    int? direction,
  }) {
    final at = position - start;
    final resumed = switch (direction) {
      null => _resumedAfter(at, frame),
      // A Pause holds one frame, so no footage starts later on its hold.
      // Moved onto it toward the end, a layer starts after it.
      > 0 => switch (_resumedAfter(at, Duration.zero)) {
        final section? when section._pause && at > section._first => section,
        _ => null,
      },
      _ => null,
    };
    if (resumed != null) {
      if (_passAfter(resumed) case final next? when next.reverse) {
        return _backwardFootage(
          next,
          next.to,
          length,
          frame: frame,
          direction: direction,
        );
      }
      final from = resumed.source.end;
      return (start: from, end: from + length);
    }
    final pass = at.isNegative || at >= duration
        ? null
        : plan?.passes.where((p) => at < p.end).firstOrNull;
    if (pass == null) {
      final from = timelineSource(position);
      return (start: from, end: from + length);
    }
    // The footage edge shown at [at]: the end of a backward play's footage,
    // otherwise its start.
    var edge = pass.freeze
        ? pass.from +
              pass.input *
                  ((at - pass.start).inMicroseconds /
                      pass.output.inMicroseconds)
        : pass.edgeAt(at);
    if (direction != null && direction != 0 && pass.input > Duration.zero) {
      Duration shown(Duration edge) =>
          pass.freeze ? _held(pass, edge) : pass.outputAt(edge);
      // Rounding can show the bar a microsecond away from [at]. Step the
      // edge toward the side the layer moves to.
      final later = direction > 0;
      const tick = Duration(microseconds: 1);
      for (var i = 0; i < 8; i++) {
        final shownAt = shown(edge);
        if (later ? shownAt >= at : shownAt <= at) break;
        edge += later != pass.reverse ? tick : -tick;
      }
    }
    if (pass.reverse) {
      return _backwardFootage(
        pass,
        edge,
        length,
        frame: frame,
        direction: direction,
      );
    }
    return (start: start + edge, end: start + edge + length);
  }

  /// The footage of [length] for a layer whose bar starts where backward
  /// play [pass] shows [edge], the end of a frame. It ends on that frame
  /// when the rest of the play shows all of it, so it plays from there.
  /// Otherwise it would also cover footage before [pass], which plays
  /// earlier. On the play's first frame it then covers the play's whole
  /// footage and what plays after it, from that first frame. Moving toward
  /// the start of the video, it goes back to where it fits in the play, or
  /// to that first frame. Otherwise it starts with what plays after the
  /// play, see [footageAt]. A new layer also skips what replays this play's
  /// footage, like the last play of a Boomerang. This play would show it
  /// across [edge], so it would start before its bar. When nothing in the
  /// cut plays after that, such as at the end of the video, a new layer
  /// still ends on the frame at [edge], so it plays from there in this play
  /// and keeps its length. Its earlier footage plays before this play.
  ({Duration start, Duration end}) _backwardFootage(
    TimePass pass,
    Duration edge,
    Duration length, {
    required Duration frame,
    required int? direction,
  }) {
    if (edge - length >= pass.from) {
      return (start: start + edge - length, end: start + edge);
    }
    if (edge >= pass.to || direction != null && direction < 0) {
      return (start: start + pass.from, end: start + pass.from + length);
    }
    var after = pass.end;
    while (true) {
      final range = footageAt(
        start + after,
        length,
        frame: frame,
        direction: direction,
      );
      if (direction == null && range.start >= end) {
        return (start: start + edge - length, end: start + edge);
      }
      if (direction != null ||
          range.start - start >= pass.to ||
          range.end - start <= pass.from) {
        return range;
      }
      after = plan!.passes.firstWhere((p) => after < p.end).end;
    }
  }

  /// The play that follows [section] on the output clock.
  TimePass? _passAfter(TimeSection section) => plan?.passes
      .where((p) => p.start >= section._first && p.end > section._resume)
      .firstOrNull;

  /// Whether the ruler shows [position] in a backward play, such as a
  /// Reverse or the middle play of a Boomerang.
  bool playsBackward(Duration position) => _backwardAt(position) != null;

  TimePass? _backwardAt(Duration position) {
    final at = position - start;
    return plan?.passes
        .where((p) => p.reverse && p.start <= at && at < p.end)
        .firstOrNull;
  }

  /// Trim selects source intervals. A displayed frame can go backwards or
  /// recur, so a trim edge cannot land in the middle of a reverse or repeat.
  /// It snaps to the nearer edge of that edit. An [end] inside a Pause or
  /// Freeze keeps the whole hold, and a start snaps to either side of it.
  /// Speed changes follow the pointer exactly.
  Duration trimSource(Duration position, {bool end = false}) {
    final at = position - start;
    for (final section in sections) {
      // An end on the left edge or a start on the right edge leaves the
      // section out of the cut.
      if (at < section._first) break;
      if (end && at == section._first) return section.source.start;
      if (end ? at > section._resume : at >= section._resume) continue;
      // An end on the right edge keeps exactly this section, also when a
      // Reverse follows and plays this moment from its other end.
      if (end && at == section._resume) return section.source.end;
      final kind = section.timing.kind;
      if (kind.holdsFrame && end) return section.source.end;
      if (!kind.isSpeedChange) {
        final elapsed = at - section._first;
        final nearer = elapsed * 2 < section._resume - section._first;
        return nearer ? section.source.start : section.source.end;
      }
      break;
    }
    return timelineSource(position);
  }

  /// Leftover time shorter than this is not a useful place for a new layer.
  static const insertionMinimum = Duration(milliseconds: 100);

  /// Where the ruler counts its frames from. With time edits the ruler shows
  /// the edited video, whose frames start at the cut. Without them it shows
  /// the recording on its own frame grid. Layer bar drags, key steps and
  /// edge previews all use this one rule.
  Duration get frameOrigin => plan != null ? start : Duration.zero;

  Duration _frameTime(int frame, double rate) =>
      frameOrigin + frameTime(frame, rate);

  /// The frame boundary of the ruler nearest [position], counted from
  /// [frameOrigin].
  Duration nearestFrame(Duration position, double? frameRate) {
    final rate = timelineFrameRate(frameRate);
    return _frameTime(roundedFrame(position - frameOrigin, rate), rate);
  }

  /// The frame boundary of the ruler where an edge at [position] switches
  /// the picture, by the rule of the preview and export ([outputFrame]). A
  /// speed edit's end lies on a whole microsecond of the recording, which
  /// at a slow speed or in a repeat can be a few microseconds of video
  /// before that boundary.
  Duration edgeFrame(Duration position, double? frameRate) {
    final rate = timelineFrameRate(frameRate);
    return _frameTime(outputFrame(position - frameOrigin, rate), rate);
  }

  /// The last frame inside an exclusive layer end. A single microsecond
  /// includes a frame, so use the exact edge instead of the player tolerance
  /// in [stepFrame]. The margins use the recording's frames on either side
  /// of the edited cut.
  Duration frameBefore(Duration position, double? frameRate) {
    final rate = timelineFrameRate(frameRate);
    Duration last(Duration origin, Duration lowerBound) {
      final frame = outputFrame(position - origin, rate) - 1;
      return _max(lowerBound, origin + frameTime(frame, rate));
    }

    if (position <= start) return last(Duration.zero, Duration.zero);
    if (position > timelineEnd) return last(timelineEnd - end, timelineEnd);
    return last(frameOrigin, start);
  }

  /// One frame from [position], counted from [frameOrigin]. Unlike
  /// [stepFrame] it keeps the same grid past the ends of the cut, like a
  /// dragged bar does.
  Duration stepVideoFrame(
    Duration position,
    double? frameRate,
    int direction,
  ) =>
      frameOrigin +
      stepTimelineFrame(position - frameOrigin, frameRate, direction);

  /// One frame from [position] on the ruler. The result counts frames from
  /// the cut start. The margins use the recording's own frame grid. A step
  /// that would cross either end of the cut stops there, so it never skips
  /// part of the edited clip, such as a Reverse it starts or ends with.
  Duration stepFrame(Duration position, double? frameRate, int direction) {
    final forward = direction > 0;
    // Up to the cut start the ruler is the recording. A cut that starts with
    // a Reverse first shows its last frame there, which lies ahead.
    if (forward ? position < start : position <= start) {
      final next = stepTimelineFrame(position, frameRate, direction);
      return forward && next > start ? start : next;
    }
    // After the cut it is the recording from the cut end.
    if (forward ? position >= timelineEnd : position > timelineEnd) {
      final next = stepTimelineFrame(
        end + (position - timelineEnd),
        frameRate,
        direction,
      );
      return !forward && next < end ? timelineEnd : timelineEnd + next - end;
    }
    final next = stepVideoFrame(position, frameRate, direction);
    if (forward) return next > timelineEnd ? timelineEnd : next;
    // Just after the cut start, a step back can count from the start's own
    // frame and go a whole frame past it.
    return next < start ? start : next;
  }

  /// A group of beeps can only lead on the first play of its footage.
  /// When that is impossible here, try again at the next pass.
  Duration? editPassEnd(Duration position) {
    final at = position - start;
    final pass = plan?.passes.where((p) => p.end > at).firstOrNull;
    if (pass == null || pass.uninterrupted || at < pass.start) return null;
    return start + pass.end;
  }

  /// A censor beep covers [length] on the recording, even when the video
  /// plays it faster. Keep the interval on that clock: converting its start
  /// back through a Reverse can select a different word.
  ({Duration start, Duration end, bool movedBack})? footageInsertionRange(
    Duration at,
    Duration length, {
    required Duration frame,
  }) {
    if (length <= Duration.zero || duration <= Duration.zero) return null;
    // After playback, sample just inside the cut, clear of rounding at its
    // end. Snap to the next edit only if there is another frame to play.
    const last = Duration(milliseconds: 1);
    final cursor = _max(start, at < timelineEnd ? at : timelineEnd - last);
    final shown = footageAt(
      cursor,
      length,
      frame: timelineEnd - cursor <= frame ? Duration.zero : frame,
    );
    // A final hold has no following footage. A backward play can need
    // audio before the recording starts. Neither can accept this beep.
    if (shown.start >= end || shown.start.isNegative) return null;
    if (shown.end > end) {
      return (start: _max(start, end - length), end: end, movedBack: true);
    }
    return (start: shown.start, end: shown.end, movedBack: false);
  }

  /// Sounds keep their full length across time edits, up to the cut. Near
  /// the end, for example on the last frame after playback, a new layer
  /// moves back so it keeps its length.
  ({Duration start, Duration end}) insertionRange(
    Duration at,
    Duration length,
  ) {
    final room = timelineEnd - at;
    final from = room < length && room < insertionMinimum
        ? _max(start, timelineEnd - length)
        : _max(start, at);
    return (start: from, end: _min(timelineEnd, from + length));
  }

  /// A visual added during a hold initially ends with the still image. Near
  /// the end of the hold it moves back to cover the hold's last part.
  ({Duration start, Duration end}) visualInsertionRange(
    Duration at,
    Duration length,
  ) {
    final range = insertionRange(at, length);
    final pass = plan?.passes.firstWhere((p) => p.end > range.start - start);
    if (pass == null || !pass.freeze) return range;
    final holdStart = start + pass.start;
    final holdEnd = start + pass.end;
    const useful = Duration(milliseconds: 500);
    if (holdEnd - range.start >= _min(length, useful)) {
      return (start: range.start, end: _min(range.end, holdEnd));
    }
    return (start: _max(holdStart, holdEnd - length), end: holdEnd);
  }

  /// Project a time edit or a proposed change to it. The parts on either
  /// side of the cut stay at normal speed. A Pause shows just its hold.
  Duration editBarLength(Caption layer) {
    final length = layer.end - layer.start;
    if (layer.bypassed || !layer.intersectsTrim(start, end)) return length;
    final edit = layer.timing!;
    final input = _min(layer.end, end) - _max(layer.start, start);
    final output = switch (section(layer.id)) {
      final active? when active.layer == layer => active.end - active.start,
      _ => _passLength(edit, input) * edit.passCount,
    };
    return edit.kind == TimeKind.pause ? output : length - input + output;
  }

  /// A time edit occupies its complete output span, including all passes.
  /// Independent source layers can appear once per pass. Keep excluded
  /// layers reachable on the ruler so they can be dragged back into the cut.
  List<Caption> timelineSpans(Caption layer) {
    if (plan == null || layer.outputTime) return [layer];
    if (!layer.isTime) {
      final visible = project([layer]);
      if (visible.isNotEmpty) {
        return [
          for (final part in visible)
            part.copyWith(start: start + part.start, end: start + part.end),
        ];
      }
    }
    final left = timelinePosition(layer.start);
    if (layer.isTime) {
      return [layer.copyWith(start: left, end: left + editBarLength(layer))];
    }
    final right = timelinePosition(layer.end);
    return [
      layer.copyWith(
        start: left,
        end: right > left ? right : left + (layer.end - layer.start),
      ),
    ];
  }

  Duration sourceAt(Duration output) {
    if (output >= duration) return end;
    if (plan == null) return start + output;
    final pass = plan!.passes.firstWhere((p) => output < p.end);
    return start + pass.sourceAt(output);
  }

  /// Whether [layer] plays in the cut. A member of a timed group counts
  /// while its group places it on what remains of the performance, also
  /// when its own timestamps lie in footage the cut removed from one play.
  bool includes(Caption layer) {
    if (_performer(layer) case final group?) {
      return _memberSpan(layer, group) != null;
    }
    return _intersectsCut(layer);
  }

  bool _intersectsCut(Caption layer) =>
      layer.intersectsTrim(start, layer.outputTime ? timelineEnd : end);

  /// Whether [layer] plays at its progress through the performance of its
  /// group's time edits, so its bar moves forward with its timestamps.
  bool followsPerformance(Caption layer) => _performer(layer) != null;

  /// The group whose time edit in the cut places [layer] by progress
  /// through its whole performance. Footage layers such as a censor beep
  /// cover their own footage once per pass instead, grouped or not. A timed
  /// group's time edits and its recording-clock members share one
  /// recording, later one clip.
  int? _performer(Caption layer) {
    final group = layer.groupId;
    if (group == null || layer.outputTime || layer.followsFootage) return null;
    return sections.any((s) => s.layer.groupId == group) ? group : null;
  }

  /// Where a member of a timed group plays, or null when the cut removed
  /// all of it. Like any sound effect, a cue fires only on a play that still
  /// shows its first frame.
  ({Duration start, Duration end})? _memberSpan(Caption layer, int group) {
    final first = _groupPosition(layer.start, group);
    final cue = layer.isCue;
    if (cue && !first.shown) return null;
    final a = first.at;
    final b = cue
        ? a + (layer.end - layer.start)
        : _groupPosition(layer.end, group).at;
    return _plays(a, b) ? (start: a, end: b) : null;
  }

  bool _plays(Duration a, Duration b) =>
      b > a && b > Duration.zero && a < duration;

  /// Outside the cut the player reads the original recording directly.
  /// Only the parts of output layers in the two margins belong there.
  List<Caption> sourcePreview(List<Caption> layers) {
    if (plan == null) return layers;
    final result = <Caption>[];
    for (final layer in layers) {
      if (!layer.outputTime) {
        result.add(layer);
        continue;
      }
      if (layer.start < start) {
        result.add(layer.trimTo(layer.start, _min(layer.end, start)));
      }
      if (layer.end > timelineEnd) {
        final tail = layer.trimTo(_max(timelineEnd, layer.start), layer.end);
        result.add(
          tail.copyWith(
            start: timelineSource(tail.start),
            end: timelineSource(tail.end),
          ),
        );
      }
    }
    return result;
  }

  /// Seek to the first play of a repeated frame. Beginning an edit starts
  /// with its first displayed frame, including for a reverse pass.
  Duration outputAt(Duration source) {
    if (source < start || plan == null) return source - start;
    if (source >= end) return duration + (source - end);
    final s = source - start;
    final pass = plan!.passes.firstWhere(
      (p) => p.from == s || (p.from < s && s < p.to),
    );
    if (s == pass.from || pass.freeze) return pass.start;
    return pass.outputAt(s);
  }

  /// Find the same moment after the time track changed elsewhere: the same
  /// play of a repeated frame, or the same elapsed time on a hold. Returns
  /// null when the pass under [output] no longer exists in this map.
  Duration? remapOutput(TimeMap previous, Duration output) {
    final before = previous.plan?.passes;
    final after = plan?.passes;
    if (before == null ||
        after == null ||
        previous.start != start ||
        output.isNegative ||
        output >= previous.duration) {
      return null;
    }
    final index = before.indexWhere((p) => output < p.end);
    final old = before[index];
    bool same(TimePass p) =>
        p.from == old.from && p.to == old.to && p.freeze == old.freeze;
    var play = 0;
    while (index - play > 0 && same(before[index - play - 1])) {
      play++;
    }
    final first = after.indexWhere(same);
    if (first < 0) return null;
    var last = first;
    while (last + 1 < after.length && same(after[last + 1])) {
      last++;
    }
    final pass = after[first + play > last ? last : first + play];
    if (old.freeze) {
      final elapsed = output - old.start;
      return pass.start +
          (elapsed < pass.output
              ? elapsed
              : pass.output - const Duration(microseconds: 1));
    }
    return pass.outputAt(old.sourceAt(output));
  }

  /// Where the edited preview resumes after the time track changed. The
  /// preview played [output] on [previous]. Keep that play or moment of a
  /// hold, or else show the first play of [source], its frame.
  Duration resumeOutput(TimeMap? previous, Duration output, Duration source) =>
      (previous == null ? null : remapOutput(previous, output)) ??
      outputAt(source);

  // A preset is a single performance. Its punch lines, titles and sound
  // triggers occupy the complete edit, even if it contains repeated passes.
  // [shown] is false where the cut removed that frame from its play.
  ({Duration at, bool shown}) _groupPosition(Duration source, int group) {
    for (final section in sections) {
      final edit = section.layer;
      if (edit.groupId != group || source < edit.start || source > edit.end) {
        continue;
      }
      final progress =
          (source - edit.start).inMicroseconds /
          (edit.end - edit.start).inMicroseconds;
      if (edit.start == section.source.start &&
          edit.end == section.source.end) {
        return (
          at: section._first + (section._resume - section._first) * progress,
          shown: true,
        );
      }
      return _clippedGroupPosition(section, progress);
    }
    return (at: outputAt(source), shown: true);
  }

  /// The cut removes footage from every pass of a trimmed edit. Place the
  /// member on the complete performance first, then keep it on the same pass
  /// and frame of what remains. Parts that were cut away collapse.
  ({Duration at, bool shown}) _clippedGroupPosition(
    TimeSection section,
    double progress,
  ) {
    final passes = section._whole;
    final at = passes.last.end * progress;
    final found = passes.indexWhere((p) => at < p.end);
    final index = found < 0 ? passes.length - 1 : found;
    final reference = passes[index];
    final target = section.passes[index];
    if (target.freeze) {
      final elapsed = at - reference.start;
      return (at: target.start + _min(elapsed, target.output), shown: true);
    }
    final footage = section.layer.start - start + reference.sourceAt(at);
    return (
      at: target.outputAt(footage),
      // The end of the performance is the frame after the edit.
      shown: found < 0 || (footage >= target.from && footage < target.to),
    );
  }

  /// Footage skipped by a Freeze Frame appears in proportion to its place
  /// in the skipped span. A pause hold shows only its single frame.
  static Duration _held(TimePass pass, Duration source) {
    if (source <= pass.from) return pass.start;
    if (source >= pass.to) return pass.end;
    return pass.start +
        pass.output *
            ((source - pass.from).inMicroseconds / pass.input.inMicroseconds);
  }

  /// A backward pass shows frame [source] once its playhead has passed the
  /// frame above it: from where it reaches [source] plus one source frame.
  Duration _backward(TimePass pass, Duration source) => _min(
    pass.outputAt(_min(source + sourceFrame, pass.to)),
    pass.end - const Duration(microseconds: 1),
  );

  /// A sound effect fires whenever a pass shows the frame it starts on, also
  /// in a backward pass. A pause hold and the frames it resumes play once.
  List<Duration> _cues(Duration a) {
    final passes = plan!.passes;
    if (a < passes.first.from) return [a];
    final cues = <Duration>[];
    TimePass? fired;
    for (final pass in passes) {
      final shows = pass.from == pass.to
          ? a == pass.from
          : pass.from <= a && a < pass.to;
      if (!shows) continue;
      if (fired != null && fired.freeze && fired.to == pass.from) continue;
      final at = pass.freeze
          ? _held(pass, a)
          : pass.reverse
          ? _backward(pass, a)
          : pass.outputAt(a);
      if (cues.isEmpty || cues.last != at) cues.add(at);
      fired = pass;
    }
    return cues;
  }

  /// Independent visuals follow the source in each pass. Merge adjacent
  /// pieces across ordinary speed boundaries to keep animations continuous.
  /// Sound effects fire on their first frame and keep the original sample
  /// rate and length. A censor beep covers footage like a visual layer.
  List<Caption> project(List<Caption> layers) {
    final p = plan;
    if (p == null) return layers;
    final result = <Caption>[];
    for (final layer in layers) {
      if (layer.isTime) continue;
      if (_performer(layer) case final group?) {
        if (_memberSpan(layer, group) case final span?) {
          result.add(layer.copyWith(start: span.start, end: span.end));
        }
        continue;
      }
      if (!_intersectsCut(layer)) continue;
      if (layer.outputTime) {
        result.add(
          layer.copyWith(start: layer.start - start, end: layer.end - start),
        );
        continue;
      }
      final cue = layer.isCue;
      void emit(Duration a, Duration b) {
        if (cue) b = a + (layer.end - layer.start);
        if (_plays(a, b)) {
          result.add(
            layer.isCensor
                ? layer.trimTo(a, b)
                : layer.copyWith(start: a, end: b),
          );
        }
      }

      final a = layer.start - start;
      final b = layer.end - start;
      if (cue) {
        for (final at in _cues(a)) {
          emit(at, at);
        }
        continue;
      }
      Duration? first, last;
      TimePass? previous;
      for (final pass in p.passes) {
        // A pause hold shows only the frame at its start, because its
        // source interval is empty.
        if (b <= pass.from ||
            (pass.from == pass.to ? a > pass.from : a >= pass.to)) {
          continue;
        }
        final left = pass.freeze
            ? _held(pass, a)
            : pass.outputAt(pass.reverse ? b : a);
        // A layer on the held frame stays for the whole hold.
        final right = pass.freeze
            ? (a <= pass.from ? pass.end : _held(pass, b))
            : pass.outputAt(pass.reverse ? a : b);
        final across = previous != null && previous.to == pass.from;
        final spans = a < pass.from && b > pass.to;
        if (last != left || !(across || spans)) {
          if (first != null) emit(first, last!);
          first = left == Duration.zero && a.isNegative && !pass.reverse
              ? a
              : left;
        }
        last = right;
        previous = pass;
      }
      if (first != null) {
        emit(
          first,
          last == duration && layer.end > end && !previous!.reverse
              ? duration + (layer.end - end)
              : last!,
        );
      }
    }
    return result;
  }
}

/// The active hold or repeat among [layers] that [time] lies strictly
/// inside.
Caption? _wholeEditAt(Iterable<Caption> layers, Duration time) => layers
    .where(
      (layer) =>
          layer.isTime &&
          !layer.bypassed &&
          !layer.timing!.kind.isSpeedChange &&
          time > layer.start &&
          time < layer.end,
    )
    .firstOrNull;

/// Where a trim edge set to recording time [edge] lands within [bounds], for
/// example to keep the shortest clip. When they would stop it strictly
/// inside a hold or repeat, it goes to the side of that edit they allow,
/// like a keyboard step, so the cut never starts or ends inside one.
Duration clampTrimEdge(
  List<Caption> layers,
  Duration edge, {
  required ({Duration min, Duration max}) bounds,
}) {
  final kept = clampTimelinePosition(edge, bounds.min, bounds.max);
  if (kept == edge) return kept;
  final edit = _wholeEditAt(layers, kept);
  if (edit == null) return kept;
  final low = edit.start >= bounds.min;
  final high = edit.end <= bounds.max;
  if (low && (!high || kept - edit.start <= edit.end - kept)) {
    return edit.start;
  }
  return high ? edit.end : kept;
}

/// The recording time where a trim handle at [position] on [ruler] sets
/// [target] of the cut of [ruler], in a recording of [duration]. It snaps
/// out of a hold or repeat like [TimeMap.trimSource],
/// also out of one in the margins, which show the recording without its
/// time edits. It keeps the shortest clip of [minimumRange] of recording
/// like [clampTrimEdge]. A dragged handle shows here, and the cut is set
/// here on release, so the two always agree. Set start and Set end use it
/// too.
Duration trimEdgeAt(
  TimelineTarget target,
  Duration position, {
  required TimeMap ruler,
  required Duration duration,
  required Duration minimumRange,
}) {
  final end = target == TimelineTarget.end;
  var edge = ruler.trimSource(position, end: end);
  if (_wholeEditAt(ruler.edits, edge) case final edit?) {
    final hold = edit.timing!.kind.holdsFrame;
    // Like [TimeMap.trimSource]: an end keeps a whole hold, otherwise the
    // nearer edge wins.
    final later =
        hold && end || (edge - edit.start) * 2 >= edit.end - edit.start;
    edge = later ? edit.end : edit.start;
  }
  return clampTrimEdge(
    ruler.edits,
    edge,
    bounds: timelineBounds(
      target,
      duration: duration,
      start: ruler.start,
      end: ruler.end,
      minimumRange: minimumRange,
    ),
  );
}

/// A keyboard step moves a trim edge by one frame of the recording. Like a
/// drag, it stops on the edges of time edits and never lands inside a hold
/// or repeat, so every press changes the edited clip. Returns null when the
/// edge cannot move.
Duration? stepTrimEdge(
  List<Caption> layers, {
  required Duration start,
  required Duration end,
  required bool endEdge,
  required int direction,
  required double? frameRate,
  required ({Duration min, Duration max}) bounds,
}) {
  final edits = [
    for (final layer in layers)
      if (layer.isTime && !layer.bypassed) layer,
  ];
  final current = endEdge ? end : start;
  bool between(Duration time, Duration limit) => direction > 0
      ? time > current && time < limit
      : time < current && time > limit;
  var next = stepTimelineFrame(current, frameRate, direction);
  for (final edit in edits) {
    for (final edge in [edit.start, edit.end]) {
      if (between(edge, next)) next = edge;
    }
  }
  if (_wholeEditAt(edits, next) case final edit?) {
    next = direction > 0 ? edit.end : edit.start;
  }
  next = clampTimelinePosition(next, bounds.min, bounds.max);
  // The shortest clip can stop the step inside a hold or repeat. Stay
  // before it then.
  if (_wholeEditAt(edits, next) case final edit?) {
    next = direction > 0 ? _max(edit.start, current) : _min(edit.end, current);
  }
  return next == current ? null : next;
}

/// Where a keyboard step moves [target] of the filmstrip of [ruler], the
/// cut of a recording of [duration], or null when it cannot
/// move. A trim edge gets the recording time of [stepTrimEdge], with or
/// without a time edit in the cut, so an edit just outside comes back
/// whole. The playhead moves one frame from [playhead] on the ruler: on the
/// edited clip's own frames from the cut start, or on the recording's
/// frames while the cut has no time edit. It stays on the ruler, which
/// shows the whole recording around the edited cut. Without recording
/// after the cut, it stops on the edited clip's last frame, where playback
/// ends too.
Duration? timelineKeyStep(
  TimelineTarget target,
  int direction, {
  required TimeMap ruler,
  required Duration duration,
  required Duration minimumRange,
  required Duration playhead,
  required double? frameRate,
}) {
  if (target == TimelineTarget.playhead) {
    final next = clampTimelinePosition(
      ruler.plan == null
          ? stepTimelineFrame(playhead, frameRate, direction)
          : ruler.stepFrame(playhead, frameRate, direction),
      Duration.zero,
      ruler.timelineDuration(duration),
    );
    // Without recording after the cut, the end of the ruler shows the
    // edited clip, whose preview rests on its last frame, which starts
    // earlier. A press from that frame on would move the playhead back.
    if (direction > 0 &&
        next == ruler.timelineEnd &&
        ruler.showsEdit(next, duration: duration)) {
      // The preview's frame rate, see VideoInfo.samplingFrameRate.
      final rate = previewFrameRate(frameRate);
      final grid = FrameGrid(ruler.start, ruler.timelineEnd, rate);
      if (playhead >= grid.lastTime) return null;
    }
    return next == playhead ? null : next;
  }
  return stepTrimEdge(
    ruler.edits,
    start: ruler.start,
    end: ruler.end,
    endEdge: target == TimelineTarget.end,
    direction: direction,
    frameRate: frameRate,
    bounds: timelineBounds(
      target,
      duration: duration,
      start: ruler.start,
      end: ruler.end,
      minimumRange: minimumRange,
    ),
  );
}
