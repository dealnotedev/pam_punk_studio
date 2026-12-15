import '../../media/time_plan.dart';
import '../text/caption.dart';
import 'time_edit.dart';

Duration _min(Duration a, Duration b) => a < b ? a : b;
Duration _max(Duration a, Duration b) => a > b ? a : b;

/// A cut stays editable on the original recording. Only the output and the
/// timed player see this projection. Nothing in the saved layers is rewritten.
final class TimeMap {
  TimeMap({
    required List<Caption> layers,
    required this.start,
    required this.end,
  }) {
    final edits =
        layers
            .where(
              (l) => l.isTime && !l.bypassed && l.start < end && l.end > start,
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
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
      if (to <= from) return;
      final next = output + _max(const Duration(microseconds: 1), length);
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
      if (from < cursor || !edit.isValid) {
        throw const FormatException('Invalid time track');
      }
      append(cursor, from, from - cursor);
      final first = output;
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
          edit.outputDuration(to - from) ~/ count,
          reverse:
              edit.kind == TimeKind.reverse ||
              (edit.kind == TimeKind.boomerang && pass == 1),
          freeze: freeze,
          mute: freeze || edit.muteAudio,
          initial: speed,
          finalRate: ramp ? edit.endSpeed : speed,
        );
      }
      _sections.add((
        from: from,
        to: to,
        first: first,
        last: output,
        group: layer.groupId,
      ));
      cursor = to;
    }
    append(cursor, end - start, end - start - cursor);
    plan = TimePlan(passes);
  }

  final Duration start, end;
  late final TimePlan? plan;
  Duration get duration => plan?.duration ?? end - start;
  final _sections =
      <
        ({
          Duration from,
          Duration to,
          Duration first,
          Duration last,
          int? group,
        })
      >[];

  Duration sourceAt(Duration output) {
    if (output >= duration) return end;
    if (plan == null) return start + output;
    final pass = plan!.passes.firstWhere((p) => output < p.end);
    return start + pass.sourceAt(output);
  }

  /// Seek to the first play of a repeated frame. Beginning an edit starts
  /// with its first displayed frame, including for a reverse pass.
  Duration outputAt(Duration source) {
    if (source < start || plan == null) return source - start;
    if (source >= end) return duration + (source - end);
    final s = source - start;
    final pass = plan!.passes.firstWhere((p) => p.from <= s && s < p.to);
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
      if (layer.isTime || layer.start >= end || layer.end <= start) continue;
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
        if (a >= pass.to || b <= pass.from) continue;
        if (pass.freeze && a > pass.from) continue;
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
