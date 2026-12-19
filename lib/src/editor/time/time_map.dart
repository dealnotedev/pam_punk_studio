import '../../media/time_plan.dart';
import '../text/caption.dart';
import '../timeline_position.dart';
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
      append(cursor, from, from - cursor);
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
    append(cursor, end - start, end - start - cursor);
    plan = TimePlan(passes);
  }

  final Duration start, end;
  late final TimePlan? plan;
  Duration get duration => plan?.duration ?? end - start;
  Duration get timelineEnd => start + duration;

  Duration timelineSource(Duration position) {
    if (position < start) return position;
    if (position >= timelineEnd) return end + (position - timelineEnd);
    return sourceAt(position - start);
  }

  Duration timelinePosition(Duration source) => start + outputAt(source);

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
    final at = position - start;
    for (final section in _sections) {
      if (at < section.first) break;
      final held = switch (section.pause) {
        final hold? => at <= section.first + hold,
        null =>
          section.edit.timing!.kind == TimeKind.freezeFrame &&
              at < section.last,
      };
      if (held || at < section.last && section.last - at <= frame) {
        return start + section.to;
      }
    }
    return timeEditSource(position);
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

  /// One frame from [position] on the ruler. The result counts frames from
  /// the cut start. The margins use the recording's own frame grid.
  Duration stepFrame(Duration position, double? frameRate, int direction) {
    final inside = direction > 0
        ? position >= start && position < timelineEnd
        : position > start && position <= timelineEnd;
    if (inside) {
      return start + stepTimelineFrame(position - start, frameRate, direction);
    }
    return timelinePosition(
      stepTimelineFrame(timelineSource(position), frameRate, direction),
    );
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

  bool includes(Caption layer) =>
      layer.intersectsTrim(start, layer.outputTime ? timelineEnd : end);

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
  Duration _groupPosition(Duration source, int group) {
    final s = source - start;
    for (final section in _sections) {
      final from = section.edit.start - start;
      final to = section.edit.end - start;
      if (section.group != group || s < from || s > to) continue;
      if (from == section.from && to == section.to) {
        return section.first +
            (section.last - section.first) *
                ((s - section.from).inMicroseconds /
                    (section.to - section.from).inMicroseconds);
      }
      return _clippedGroupPosition(section, s);
    }
    return outputAt(source);
  }

  /// The cut removes footage from every pass of a trimmed edit. Place the
  /// member on the complete performance first, then keep it on the same pass
  /// and frame of what remains. Parts that were cut away collapse.
  Duration _clippedGroupPosition(_Section section, Duration s) {
    final edit = section.edit;
    final whole = TimeMap(layers: [edit], start: edit.start, end: edit.end);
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
    if (remaining.isEmpty) return section.first;
    final target = remaining[index.clamp(0, remaining.length - 1)];
    if (target.freeze) {
      final elapsed = at - reference.start;
      return target.start + _min(elapsed, target.output);
    }
    return target.outputAt(offset + reference.sourceAt(at));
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
      final at = pass.freeze ? _held(pass, a) : pass.outputAt(a);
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
        if (b > a && b > Duration.zero && a < duration) {
          result.add(
            layer.isCensor
                ? layer.trimTo(a, b)
                : layer.copyWith(start: a, end: b),
          );
        }
      }

      if (group != null && _sections.any((s) => s.group == group)) {
        emit(
          _groupPosition(layer.start, group),
          _groupPosition(layer.end, group),
        );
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
  for (final edit in edits) {
    final whole = switch (edit.timing!.kind) {
      TimeKind.slowMotion || TimeKind.speedUp || TimeKind.speedRamp => false,
      _ => true,
    };
    if (whole && next > edit.start && next < edit.end) {
      next = direction > 0 ? edit.end : edit.start;
    }
  }
  next = clampTimelinePosition(next, bounds.min, bounds.max);
  return next == current ? null : next;
}
