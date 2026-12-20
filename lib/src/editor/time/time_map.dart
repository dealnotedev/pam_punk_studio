import '../../media/frame_grid.dart';
import '../../media/time_plan.dart';
import '../text/caption.dart';
import '../timeline_position.dart';
import 'playback_clock.dart';
import 'time_edit.dart';

Duration _min(Duration a, Duration b) => a < b ? a : b;
Duration _max(Duration a, Duration b) => a > b ? a : b;

/// One time edit on the output clock. [edit] keeps its complete source range
/// when the cut trims [from] and [to].
typedef _Section = ({
  Duration from,
  Duration to,
  Duration first,
  Duration last,
  Duration? pause,
  int? group,
  Caption edit,
});

/// The player and encoder start at zero. The editor also shows the untrimmed
/// margins and places the first output sample at the trim's start.
final class TimeMap {
  TimeMap({
    required List<Caption> layers,
    required this.start,
    required this.end,
    required this.sourceFrame,
  }) {
    final edits = Caption.timeTrack(
      layers.where((l) => !l.bypassed && l.intersectsTrim(start, end)),
    );
    if (edits.isEmpty || end <= start) {
      plan = null;
      return;
    }
    final passes = <TimePass>[];
    var cursor = Duration.zero;
    var output = Duration.zero;
    void append(
      Duration from,
      Duration to,
      Duration length, {
      bool reverse = false,
      bool freeze = false,
      bool mute = false,
      double initial = 1,
      double finalRate = 1,
      bool uninterrupted = false,
    }) {
      if (length <= Duration.zero) return;
      final next = output + length;
      passes.add(
        TimePass(
          from: from,
          to: to,
          start: output,
          end: next,
          reverse: reverse,
          freeze: freeze,
          mute: mute,
          initial: initial,
          finalRate: finalRate,
          uninterrupted: uninterrupted,
        ),
      );
      output = next;
    }

    for (final layer in edits) {
      final edit = layer.timing!;
      final from = _max(layer.start, start) - start;
      final to = _min(layer.end, end) - start;
      if ((_sections.isNotEmpty && from < _sections.last.to) ||
          to <= from ||
          !edit.isValid) {
        throw const FormatException('Invalid time track');
      }
      append(cursor, from, from - cursor, uninterrupted: true);
      final length = _max(
        const Duration(microseconds: 1),
        edit.outputDuration(to - from),
      );
      _sections.add((
        from: from,
        to: to,
        first: output,
        last: output + length,
        pause: edit.kind == TimeKind.pause ? edit.hold : null,
        group: layer.groupId,
        edit: layer,
      ));
      if (edit.kind == TimeKind.pause) {
        // The hold consumes no source time. Leave the cursor here so the
        // following uninterrupted pass plays every frame and audio sample.
        append(from, from, edit.hold, freeze: true, mute: true);
        cursor = from;
        continue;
      }
      final count = switch (edit.kind) {
        TimeKind.boomerang => 3,
        TimeKind.replay || TimeKind.stutter => edit.repeats,
        _ => 1,
      };
      final freeze = edit.kind == TimeKind.freezeFrame;
      final ramp = edit.kind == TimeKind.speedRamp;
      final speed =
          ramp ||
              edit.kind == TimeKind.speedUp ||
              edit.kind == TimeKind.slowMotion
          ? edit.speed
          : 1.0;
      for (var pass = 0; pass < count; pass++) {
        append(
          from,
          to,
          length ~/ count,
          reverse:
              edit.kind == TimeKind.reverse ||
              (edit.kind == TimeKind.boomerang && pass == 1),
          freeze: freeze,
          mute: freeze || edit.muteAudio,
          initial: speed,
          finalRate: ramp ? edit.endSpeed : speed,
        );
      }
      cursor = to;
    }
    append(cursor, end - start, end - start - cursor, uninterrupted: true);
    plan = TimePlan(passes);
  }

  final Duration start, end;

  /// One source frame of the recording this map describes, from its
  /// VideoInfo.sourceFrame. Only steps on the source side use it, never the
  /// output frame grid of the preview or export.
  final Duration sourceFrame;
  late final TimePlan? plan;
  Duration get duration => plan?.duration ?? end - start;
  Duration get timelineEnd => start + duration;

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
    final at = position - start;
    for (final section in _sections) {
      if (at < section.first) break;
      if (section.pause case final hold? when at == section.first + hold) {
        return start + section.to;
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
      return start + section.to;
    }
    return timeEditSource(position);
  }

  /// The edit after which playback resumes when [at] on the output clock is
  /// on its hold or within [frame] of its end.
  _Section? _resumedAfter(Duration at, Duration frame) {
    for (final section in _sections) {
      if (at < section.first) break;
      final held = switch (section.pause) {
        final hold? => at <= section.first + hold,
        null =>
          section.edit.timing!.kind == TimeKind.freezeFrame &&
              at < section.last,
      };
      if (held || at < section.last && section.last - at <= frame) {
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
        final section? when section.pause != null && at > section.first =>
          section,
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
      final from = start + resumed.to;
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
  TimePass? _passAfter(_Section section) => plan?.passes
      .where((p) => p.start >= section.first && p.end > section.last)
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
    for (final section in _sections) {
      // An end on the left edge or a start on the right edge leaves the
      // section out of the cut.
      if (at < section.first) break;
      if (end && at == section.first) return start + section.from;
      if (end ? at > section.last : at >= section.last) continue;
      // An end on the right edge keeps exactly this section, also when a
      // Reverse follows and plays this moment from its other end.
      if (end && at == section.last) return start + section.to;
      final kind = section.edit.timing!.kind;
      final hold = kind == TimeKind.pause || kind == TimeKind.freezeFrame;
      if (hold && end) return start + section.to;
      if (hold ||
          kind == TimeKind.reverse ||
          kind == TimeKind.replay ||
          kind == TimeKind.boomerang ||
          kind == TimeKind.stutter) {
        final elapsed = at - section.first;
        final nearer = elapsed * 2 < section.last - section.first;
        return start + (nearer ? section.from : section.to);
      }
      break;
    }
    return timelineSource(position);
  }

  /// Leftover time shorter than this is not a useful place for a new layer.
  static const insertionMinimum = Duration(milliseconds: 100);

  /// Where a trim handle dropped at [position] ends up on the ruler.
  Duration trimPosition(Duration position, {bool end = false}) =>
      timelinePosition(trimSource(position, end: end));

  /// Where a trim handle dragged to [position] shows on the ruler when it
  /// must stay within [min]–[max], for example to keep the shortest clip.
  /// Like [trimPosition] it never stops strictly inside a hold or repeat.
  /// When the limits would keep it there, it goes to the side of that edit
  /// they allow, like [clampTrimEdge] does when the cut is set.
  Duration trimPositionWithin(
    Duration position, {
    bool end = false,
    required Duration min,
    required Duration max,
  }) {
    final snapped = trimPosition(position, end: end);
    final kept = clampTimelinePosition(snapped, min, max);
    if (kept == snapped) return kept;
    final at = kept - start;
    for (final section in _sections) {
      if (at <= section.first) break;
      if (at >= section.last || !_whole(section.edit)) continue;
      final low = timelinePosition(start + section.from);
      final high = timelinePosition(start + section.to);
      if (low >= min && (high > max || kept - low <= high - kept)) return low;
      if (high <= max) return high;
      break;
    }
    return kept;
  }

  /// Where the ruler counts its frames from. With time edits the ruler shows
  /// the edited video, whose frames start at the cut. Without them it shows
  /// the recording on its own frame grid. Layer bar drags, key steps and
  /// edge previews all use this one rule.
  Duration get frameOrigin => plan != null ? start : Duration.zero;

  static double _frameRate(double? frameRate) =>
      frameRate != null && frameRate.isFinite && frameRate > 0
      ? frameRate
      : 30.0;

  Duration _frameTime(int frame, double rate) =>
      frameOrigin + frameTime(frame, rate);

  /// The frame boundary of the ruler nearest [position], counted from
  /// [frameOrigin].
  Duration nearestFrame(Duration position, double? frameRate) {
    final rate = _frameRate(frameRate);
    final period = Duration.microsecondsPerSecond / rate;
    return _frameTime(
      ((position - frameOrigin).inMicroseconds / period).round(),
      rate,
    );
  }

  /// The frame boundary of the ruler where an edge at [position] switches
  /// the picture, by the rule of the preview and export ([outputFrame]). A
  /// speed edit's end lies on a whole microsecond of the recording, which
  /// at a slow speed or in a repeat can be a few microseconds of video
  /// before that boundary.
  Duration edgeFrame(Duration position, double? frameRate) {
    final rate = _frameRate(frameRate);
    return _frameTime(outputFrame(position - frameOrigin, rate), rate);
  }

  /// The last frame inside an exclusive layer end. A single microsecond
  /// includes a frame, so use the exact edge instead of the player tolerance
  /// in [stepFrame]. The margins use the recording's frames on either side
  /// of the edited cut.
  Duration frameBefore(Duration position, double? frameRate) {
    final rate = _frameRate(frameRate);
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

  /// Every time edit inside the cut with each of its passes on the ruler.
  List<({TimeEdit edit, List<({Duration start, Duration end})> passes})>
  get timeEdits {
    final passes = plan?.passes ?? const <TimePass>[];
    return [
      for (final section in _sections)
        (
          edit: section.edit.timing!,
          passes: [
            for (final pass in passes)
              if (pass.start >= section.first && pass.end <= section.last)
                (start: start + pass.start, end: start + pass.end),
          ],
        ),
    ];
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
    if (layer.timing?.kind == TimeKind.pause &&
        !layer.bypassed &&
        layer.intersectsTrim(start, end)) {
      return [layer.copyWith(start: left, end: left + layer.timing!.hold)];
    }
    final right = timelinePosition(layer.end);
    return [
      layer.copyWith(
        start: left,
        end: right > left ? right : left + (layer.end - layer.start),
      ),
    ];
  }

  final _sections = <_Section>[];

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
    return layer.intersectsTrim(start, layer.outputTime ? timelineEnd : end);
  }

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
    return _sections.any((s) => s.group == group) ? group : null;
  }

  /// Where a member of a timed group plays, or null when the cut removed
  /// all of it. Like any sound effect, a cue fires only on a play that still
  /// shows its first frame.
  ({Duration start, Duration end})? _memberSpan(Caption layer, int group) {
    final first = _groupPosition(layer.start, group);
    final cue = layer.isSound && !layer.isCensor;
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
    final s = source - start;
    for (final section in _sections) {
      final from = section.edit.start - start;
      final to = section.edit.end - start;
      if (section.group != group || s < from || s > to) continue;
      if (from == section.from && to == section.to) {
        return (
          at:
              section.first +
              (section.last - section.first) *
                  ((s - section.from).inMicroseconds /
                      (section.to - section.from).inMicroseconds),
          shown: true,
        );
      }
      return _clippedGroupPosition(section, s);
    }
    return (at: outputAt(source), shown: true);
  }

  /// The cut removes footage from every pass of a trimmed edit. Place the
  /// member on the complete performance first, then keep it on the same pass
  /// and frame of what remains. Parts that were cut away collapse.
  ({Duration at, bool shown}) _clippedGroupPosition(
    _Section section,
    Duration s,
  ) {
    final edit = section.edit;
    final whole = TimeMap(
      layers: [edit],
      start: edit.start,
      end: edit.end,
      sourceFrame: sourceFrame,
    );
    final offset = edit.start - start;
    final progress =
        (s - offset).inMicroseconds / (edit.end - edit.start).inMicroseconds;
    final at = whole.duration * progress;
    final passes = whole.plan!.passes;
    final found = passes.indexWhere((p) => at < p.end);
    final index = found < 0 ? passes.length - 1 : found;
    final reference = passes[index];
    final remaining = [
      for (final pass in plan!.passes)
        if (pass.start >= section.first && pass.end <= section.last) pass,
    ];
    if (remaining.isEmpty) return (at: section.first, shown: false);
    final target = remaining[index.clamp(0, remaining.length - 1)];
    if (target.freeze) {
      final elapsed = at - reference.start;
      return (at: target.start + _min(elapsed, target.output), shown: true);
    }
    final footage = offset + reference.sourceAt(at);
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
      if (layer.isTime || !includes(layer)) continue;
      if (layer.outputTime) {
        result.add(
          layer.copyWith(start: layer.start - start, end: layer.end - start),
        );
        continue;
      }
      final group = layer.groupId;
      final cue = layer.isSound && !layer.isCensor;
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

      // A timed group's time edits and its recording-clock members share one
      // recording (later, one clip). Members spread over the whole
      // performance, but a censor beep masks its own footage in every pass,
      // grouped or not, so grouping never changes what it covers.
      if (group != null &&
          !layer.followsFootage &&
          _sections.any((s) => s.group == group)) {
        if (_memberSpan(layer, group) case final span?) {
          result.add(layer.copyWith(start: span.start, end: span.end));
        }
        continue;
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

/// Whether [edit] plays its footage whole, as a hold or repeat. A trim edge
/// never lands inside one. Speed changes follow the edge.
bool _whole(Caption edit) => switch (edit.timing!.kind) {
  TimeKind.slowMotion || TimeKind.speedUp || TimeKind.speedRamp => false,
  _ => true,
};

/// The active hold or repeat among [layers] that [time] lies strictly
/// inside.
Caption? _wholeEditAt(Iterable<Caption> layers, Duration time) => layers
    .where(
      (layer) =>
          layer.isTime &&
          !layer.bypassed &&
          _whole(layer) &&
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
/// [target] of the cut of [ruler], in a recording of [duration] with
/// [layers]. It snaps out of a hold or repeat like [TimeMap.trimSource],
/// also out of one in the margins, which show the recording without its
/// time edits. It keeps the shortest clip of [minimumRange] of recording
/// like [clampTrimEdge]. A dragged handle shows here, and the cut is set
/// here on release, so the two always agree. Set start and Set end use it
/// too.
Duration trimEdgeAt(
  TimelineTarget target,
  Duration position, {
  required TimeMap ruler,
  required List<Caption> layers,
  required Duration duration,
  required Duration minimumRange,
}) {
  final end = target == TimelineTarget.end;
  var edge = ruler.trimSource(position, end: end);
  if (_wholeEditAt(layers, edge) case final edit?) {
    final kind = edit.timing!.kind;
    final hold = kind == TimeKind.pause || kind == TimeKind.freezeFrame;
    // Like [TimeMap.trimSource]: an end keeps a whole hold, otherwise the
    // nearer edge wins.
    final later =
        hold && end || (edge - edit.start) * 2 >= edit.end - edit.start;
    edge = later ? edit.end : edit.start;
  }
  return clampTrimEdge(
    layers,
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
/// cut of a recording of [duration] with [layers], or null when it cannot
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
  required List<Caption> layers,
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
      duration + (ruler.timelineEnd - ruler.end),
    );
    // Without recording after the cut, the end of the ruler shows the
    // edited clip, whose preview rests on its last frame, which starts
    // earlier. A press from that frame on would move the playhead back.
    if (direction > 0 &&
        next == ruler.timelineEnd &&
        ruler.showsEdit(next, duration: duration)) {
      // The preview's frame rate, see VideoInfo.samplingFrameRate.
      final clock = PlaybackClock(ruler, (frameRate ?? 30.0).clamp(1.0, 240.0));
      if (playhead >=
          ruler.start + clock.timeAt(clock.indexAt(ruler.duration))) {
        return null;
      }
    }
    return next == playhead ? null : next;
  }
  return stepTrimEdge(
    layers,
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
