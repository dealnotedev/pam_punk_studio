import '../../media/time_plan.dart';
import '../text/caption.dart';
import 'time_edit.dart';

Duration _min(Duration a, Duration b) => a < b ? a : b;
Duration _max(Duration a, Duration b) => a > b ? a : b;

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

  /// Trim selects source intervals. A displayed frame can go backwards or
  /// recur, but the cut must progress monotonically across the whole edit.
  Duration trimSource(Duration position) {
    final at = position - start;
    for (final section in _sections) {
      if (at < section.first) break;
      if (at > section.last) continue;
      final elapsed = at - section.first;
      if (section.pause case final hold?) {
        // The pause is attached to one timestamp. Snap to either side.
        if (elapsed < hold ~/ 2) return start + section.from;
        return start +
            section.from +
            _max(TimeKind.pause.duration, elapsed - hold);
      }
      final fraction =
          elapsed.inMicroseconds /
          (section.last - section.first).inMicroseconds;
      return start + section.from + (section.to - section.from) * fraction;
    }
    return timelineSource(position);
  }

  /// Sounds keep their full length across time edits, up to the cut.
  ({Duration start, Duration end}) insertionRange(
    Duration at,
    Duration length,
  ) {
    final from = at >= timelineEnd
        ? _max(start, timelineEnd - length)
        : _max(start, at);
    return (start: from, end: _min(timelineEnd, from + length));
  }

  /// A visual added during a hold initially ends with the still image.
  ({Duration start, Duration end}) visualInsertionRange(
    Duration at,
    Duration length,
  ) {
    final range = insertionRange(at, length);
    final pass = plan?.passes.firstWhere((p) => p.end > range.start - start);
    if (pass == null || !pass.freeze) return range;
    return (start: range.start, end: _min(range.end, start + pass.end));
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

  final _sections =
      <
        ({
          Duration from,
          Duration to,
          Duration first,
          Duration last,
          Duration? pause,
          int? group,
        })
      >[];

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

  // A preset is a single performance. Its punch lines, titles and sound
  // triggers occupy the complete edit, even if it contains repeated passes.
  Duration _groupPosition(Duration source, int group) {
    final s = source - start;
    for (final section in _sections) {
      if (section.group == group && s >= section.from && s <= section.to) {
        return section.first +
            (section.last - section.first) *
                ((s - section.from).inMicroseconds /
                    (section.to - section.from).inMicroseconds);
      }
    }
    return outputAt(source);
  }

  /// Independent visuals follow the source in each pass. Merge adjacent
  /// pieces across ordinary speed boundaries to keep animations continuous.
  /// Sound effects fire on entry and keep the original sample rate and length.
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
      void emit(Duration a, Duration b) {
        if (layer.isSound) b = a + (layer.end - layer.start);
        if (b > a && b > Duration.zero && a < duration) {
          result.add(layer.copyWith(start: a, end: b));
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
      Duration? first, last;
      TimePass? previous;
      for (final pass in p.passes) {
        // A hold shows only the frame at its start, even for a pause
        // whose source interval is empty.
        if (b <= pass.from || (pass.freeze ? a > pass.from : a >= pass.to)) {
          continue;
        }
        final left = pass.freeze
            ? pass.start
            : pass.outputAt(pass.reverse ? b : a);
        final right = pass.freeze
            ? pass.end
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
