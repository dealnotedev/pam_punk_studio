part of 'caption_controller.dart';

/// The same [TimeMap] drives preview and the ripple of independent layers.
/// A pause takes space on this track without consuming source time.
final class _EditTrack {
  _EditTrack(List<Caption> edits, this.map) {
    for (final edit in edits) {
      if (edit.bypassed || !map.includes(edit)) {
        hidden.add(edit.id);
        continue;
      }
      final clipped = edit.copyWith(
        start: edit.start < map.start ? map.start : edit.start,
        end: edit.end > map.end ? map.end : edit.end,
      );
      final span = map.timelineSpans(clipped).single;
      spans[edit.id] = span;
      sources[edit.id] = (start: clipped.start, end: clipped.end);
      starts[span.start] = clipped.start;
      if (edit.timing!.kind == TimeKind.pause) pauses[edit.start] = span.end;
    }
  }

  final TimeMap map;
  final hidden = <int>{};
  final spans = <int, Caption>{};
  final sources = <int, ({Duration start, Duration end})>{};
  final starts = <Duration, Duration>{};
  final pauses = <Duration, Duration>{};

  /// Reverse keeps the length of its footage. Ripple it like forward
  /// footage so adding, moving or removing one leaves layers in place.
  Duration source(Duration position) {
    for (final MapEntry(key: id, value: span) in spans.entries) {
      if (span.timing!.kind == TimeKind.reverse && span.visibleAt(position)) {
        return sources[id]!.start + (position - span.start);
      }
    }
    return starts[position] ?? map.timelineSource(position);
  }

  Duration position(Duration source) {
    for (final MapEntry(key: id, value: range) in sources.entries) {
      final span = spans[id]!;
      if (span.timing!.kind == TimeKind.reverse &&
          source >= range.start &&
          source < range.end) {
        return span.start + (source - range.start);
      }
    }
    return map.timelinePosition(source);
  }

  /// Whether [layer] lies within one backward pass, so its two edges map
  /// to the recording in reverse order.
  bool backward(Caption layer) {
    final from = layer.start - map.start;
    final to = layer.end - map.start;
    return map.plan?.passes.any(
          (p) => p.reverse && from >= p.start && to <= p.end,
        ) ??
        false;
  }

  /// The passes that play one edit, in output order.
  List<TimePass> passes(Caption span) => [
    for (final pass in map.plan?.passes ?? const <TimePass>[])
      if (map.start + pass.start >= span.start &&
          map.start + pass.end <= span.end)
        pass,
  ];
}

final class _OutputRipple {
  _OutputRipple({
    required this.before,
    required this.after,
    required Duration duration,
  }) : limit = duration + (after.map.timelineEnd - after.map.end);

  final _EditTrack before, after;
  final Duration limit;

  Duration _edge(Duration position, {required bool end}) {
    // Associate an exclusive end with the preceding section and a start
    // with the following one. The two edges can straddle a new pause.
    for (final span in before.spans.values) {
      if (position < span.start || end && position == span.start) break;
      if (position > span.end || !end && position == span.end) continue;
      final target = after.spans[span.id];
      if (target == null) break;
      final offset = position - span.start;
      final length = span.end - span.start;
      final nextLength = target.end - target.start;
      final kind = span.timing!.kind;
      final was = before.sources[span.id]!;
      final now = after.sources[span.id]!;
      if (kind == TimeKind.pause || kind == TimeKind.freezeFrame) {
        // A hold that now shows another frame no longer holds this one. The
        // layer stays on its frame, which plays once.
        if (was.start != now.start) break;
        // A layer that ends with the still frame keeps covering a longer hold.
        if (end && offset == length) return target.end;
        return target.start + (offset < nextLength ? offset : nextLength);
      }
      if (was != now) return _footage(span, target, position, end: end);
      if (length == nextLength) return target.start + offset;
      // Preserve the occurrence of a repeated layer. Adding another pass
      // should leave a title on pass two exactly where the user put it.
      final repeated = kind == TimeKind.replay || kind == TimeKind.stutter;
      final oldPass = repeated ? length ~/ span.timing!.repeats : length;
      final newPass = repeated
          ? nextLength ~/ target.timing!.repeats
          : nextLength;
      final scaled = newPass * (offset.inMicroseconds / oldPass.inMicroseconds);
      return target.start + (scaled < nextLength ? scaled : nextLength);
    }
    final source = before.source(position);
    // A layer on the resume side of a pause stays there. A pause added or
    // moved under the first frame of a layer shows the layer during the hold.
    final resume = after.pauses[source];
    if (!end && resume != null && before.pauses[source] == position) {
      return resume;
    }
    return after.position(source);
  }

  /// The edit now covers different footage. Keep each edge on its frame:
  /// in the same pass while the edit still plays that frame, and where the
  /// frame plays once after it left the edit. Only a frame that is no
  /// longer in the cut lands on the nearer edge of the edit.
  Duration _footage(
    Caption span,
    Caption target,
    Duration position, {
    required bool end,
  }) {
    Duration clamp(Duration value) => value < target.start
        ? target.start
        : value > target.end
        ? target.end
        : value;
    final range = after.sources[target.id]!;
    final cut = after.map;
    // A start belongs to the footage that follows it, an end to the
    // footage before it.
    bool inside(Duration source, Duration from, Duration to) =>
        end ? source > from && source <= to : source >= from && source < to;
    Duration frame(Duration source) {
      final position = after.position(source);
      return source < cut.start || source > cut.end
          ? clamp(position)
          : position;
    }

    if (span.timing!.kind == TimeKind.reverse) {
      return frame(before.source(position));
    }
    final passes = before.passes(span);
    final next = after.passes(target);
    if (passes.isEmpty || next.isEmpty) {
      return clamp(target.start + (position - span.start));
    }
    final at = position - before.map.start;
    var index = passes.indexWhere((p) => end ? at <= p.end : at < p.end);
    if (index < 0) index = passes.length - 1;
    final pass = passes[index];
    final t = ((at - pass.start).inMicroseconds / pass.output.inMicroseconds)
        .clamp(0.0, 1.0);
    final fraction = pass.sourceFraction(t);
    final source =
        before.map.start +
        pass.from +
        pass.input * (pass.reverse ? 1 - fraction : fraction);
    if (!inside(source, range.start, range.end)) return frame(source);
    final into = next[index < next.length ? index : next.length - 1];
    return cut.start + into.outputAt(source - cut.start);
  }

  Caption move(Caption layer) {
    final length = layer.end - layer.start;
    var from = _edge(layer.start, end: false);
    // A censor beep covers footage, so its end follows the frames.
    final sound = layer.isSound && !layer.isCensor;
    var to = sound ? from + length : _edge(layer.end, end: true);
    // A layer over a whole edit keeps covering it, for example a title over
    // every play of a Replay when another play is added. When the edit
    // covers other footage instead, both edges stay on their frames.
    for (final span in before.spans.values) {
      final target = after.spans[span.id];
      if (target == null ||
          before.sources[span.id] != after.sources[span.id] ||
          layer.start > span.start ||
          layer.end < span.end) {
        continue;
      }
      if (layer.start == span.start) from = target.start;
      if (layer.end == span.end && !sound) to = target.end;
    }
    // A sound always plays its own length from its first frame.
    if (sound) to = from + length;
    // A disabled or trimmed pass no longer has a unique inverse on the
    // output clock. Save the lost offsets until the pass is restored.
    var anchor = layer.suspendedAnchor;
    if (anchor == null && after.hidden.isNotEmpty) {
      for (final span in before.spans.values) {
        // The first resumed frame of a pause shows the same image as its hold.
        final resume =
            span.timing!.kind == TimeKind.pause && layer.start == span.end;
        // A layer that starts earlier keeps where it ends inside the pass.
        // A sound always ends its own length after its first frame.
        final ends =
            !sound &&
            layer.start < span.start &&
            layer.end > span.start &&
            layer.end <= span.end;
        if (after.hidden.contains(span.id) &&
            (span.visibleAt(layer.start) || resume || ends)) {
          anchor = (
            editId: span.id,
            offset: layer.start - span.start,
            endOffset: layer.end <= span.end ? layer.end - span.start : null,
          );
          break;
        }
      }
    }
    if (anchor != null && !after.hidden.contains(anchor.editId)) {
      final active = after.spans[anchor.editId];
      if (active != null) {
        // The edit may have become shorter while it was hidden.
        final room = active.end - active.start;
        Duration at(Duration offset) =>
            active.start + (offset < room ? offset : room);
        if (anchor.offset.isNegative) {
          // The layer starts on earlier footage, which kept its start. Only
          // its end was inside the pass. Once the pass starts before that
          // start, the layer no longer reaches into it.
          if (anchor.endOffset case final end?
              when !sound && active.start >= from) {
            to = at(end);
          }
        } else {
          from = at(anchor.offset);
          if (sound) {
            to = from + length;
          } else if (anchor.endOffset case final end?) {
            to = at(end);
          }
        }
      }
      anchor = null;
    }
    // Footage that plays backwards maps the two edges in reverse order.
    if (to < from && before.backward(layer)) (from, to) = (to, from);
    if (from.isNegative) from = Duration.zero;
    // A recording keeps its playback rate. A removed hold can also collapse
    // both visual endpoints to a single instant. Keep the layer editable.
    if (to <= from) to = from + length;
    if (to > limit) {
      // A sound keeps its first frame and loses the tail past the end.
      if (!sound || from >= limit) {
        from = clampTimelinePosition(from - (to - limit), Duration.zero, limit);
      }
      to = limit;
    }
    if (from == layer.start &&
        to == layer.end &&
        anchor == layer.suspendedAnchor) {
      return layer;
    }
    if (layer.isCensor || layer.isSound && to - from < length) {
      layer = layer.trimTo(layer.start, layer.start + (to - from));
    }
    return layer.copyWith(start: from, end: to, suspendedAnchor: anchor);
  }
}
