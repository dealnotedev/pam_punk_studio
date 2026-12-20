part of 'caption_controller.dart';

/// Independent layers follow footage between the two versions of the cut.
/// An edit that was removed loses its anchors. A hidden edit keeps them.
final class _OutputRipple {
  _OutputRipple({
    required this.before,
    required this.after,
    required Duration duration,
  }) : limit = after.timelineDuration(duration);

  final TimeMap before, after;
  final Duration limit;
  late final _hidden = {
    for (final edit in after.edits)
      if (after.section(edit.id) == null) edit.id,
  };
  late final _suspended = [
    for (final span in before.sections)
      if (_hidden.contains(span.layer.id)) span,
  ];

  /// Reverse preserves duration. Ripple through it as if the footage still
  /// played forward, so adding, moving or removing one leaves layers in place.
  Duration _source(Duration position) {
    for (final span in before.sections) {
      if (position < span.start) break;
      if (position >= span.end) continue;
      if (span.timing.kind == TimeKind.reverse) {
        return span.source.start + (position - span.start);
      }
      break;
    }
    return before.timelineSource(position);
  }

  Duration _position(Duration source, {bool resumed = false}) {
    for (final span in after.sections) {
      if (source < span.source.start) break;
      if (source >= span.source.end) continue;
      final kind = span.timing.kind;
      if (kind == TimeKind.reverse) {
        return span.start + (source - span.source.start);
      }
      if (resumed && kind == TimeKind.pause) return span.end;
      break;
    }
    return after.timelinePosition(source);
  }

  /// Whether both edges belong to a single backward play.
  bool _backward(Caption layer) {
    final from = layer.start - before.start;
    final to = layer.end - before.start;
    return before.plan?.passes.any(
          (p) => p.reverse && from >= p.start && to <= p.end,
        ) ??
        false;
  }

  Duration _edge(Caption layer, {required bool end}) {
    final position = end ? layer.end : layer.start;
    // Associate an exclusive end with the preceding section and a start
    // with the following one. The two edges can straddle a new pause.
    for (final span in before.sections) {
      if (position < span.start || end && position == span.start) break;
      if (position > span.end) continue;
      final kind = span.timing.kind;
      if (!end && position == span.end) {
        // A start on the first resumed frame stays after this hold.
        // A newly added pause instead shows the layer during the hold.
        if (kind == TimeKind.pause) {
          return _position(span.source.start, resumed: true);
        }
        continue;
      }
      final target = after.section(span.layer.id);
      if (target == null) break;
      final offset = position - span.start;
      final nextLength = target.end - target.start;
      if (kind.holdsFrame) {
        // A hold that now shows another frame no longer holds this one.
        if (span.source.start != target.source.start) break;
        if (end && position == span.end) return target.end;
        return target.start + (offset < nextLength ? offset : nextLength);
      }
      if (span.source != target.source) {
        return _footage(span, target, position, end: end);
      }
      // A title over the whole edit covers every added play. Otherwise
      // keep the same occurrence, even when the repeat count changes.
      if (end && position == span.end && layer.start <= span.start) {
        return target.end;
      }
      if (span.end - span.start == nextLength) return target.start + offset;
      final oldPass = span.passes.first.output;
      final newPass = target.passes.first.output;
      final scaled = newPass * (offset.inMicroseconds / oldPass.inMicroseconds);
      return target.start + (scaled < nextLength ? scaled : nextLength);
    }
    return _position(_source(position));
  }

  /// The edit covers different footage. Keep each edge in its original play
  /// while possible, otherwise where its frame now plays once. Only frames
  /// outside the cut collapse onto the nearer edge of the edit.
  Duration _footage(
    TimeSection span,
    TimeSection target,
    Duration position, {
    required bool end,
  }) {
    Duration frame(Duration source) {
      final position = _position(source);
      return source < after.start || source > after.end
          ? clampTimelinePosition(position, target.start, target.end)
          : position;
    }

    if (span.timing.kind == TimeKind.reverse) {
      return frame(_source(position));
    }
    final at = position - before.start;
    final index = span.passes.indexWhere((p) => end ? at <= p.end : at < p.end);
    final pass = span.passes[index];
    final source = before.start + pass.edgeAt(at);
    final range = target.source;
    // A backward play starts at the exclusive end of the footage and
    // finishes at its inclusive start.
    final inside = end != pass.reverse
        ? source > range.start && source <= range.end
        : source >= range.start && source < range.end;
    if (!inside) return frame(source);
    final into = target.passes.elementAtOrNull(index) ?? target.passes.last;
    return after.start + into.outputAt(source - after.start);
  }

  Caption move(Caption layer) {
    // A recording plays its own duration from its first frame. A censor
    // beep covers footage like a visual, so its end follows the frames.
    final sound = layer.isCue;
    final length = layer.uncut?.length ?? layer.end - layer.start;
    var from = _edge(layer, end: false);
    var to = sound ? from + length : _edge(layer, end: true);
    // A disabled or trimmed pass no longer has a unique inverse on the
    // output clock. Save the lost offsets until the pass is restored. Each
    // end has its own anchor, so a layer that starts in one hidden pass and
    // ends in another gets both back, in any order.
    var anchor = layer.suspendedAnchor;
    var endAnchor = layer.suspendedEnd;
    for (final span in _suspended) {
      // The first resumed frame of a pause shows the same image as its hold.
      final resume =
          span.timing.kind == TimeKind.pause && layer.start == span.end;
      final endsInside = layer.end > span.start && layer.end <= span.end;
      final startsInside = layer.start >= span.start && layer.start < span.end;
      if (anchor == null && (startsInside || resume)) {
        anchor = (
          editId: span.layer.id,
          offset: layer.start - span.start,
          endOffset: endsInside ? layer.end - span.start : null,
        );
      } else if (endAnchor == null && endsInside && !sound) {
        // A layer that starts somewhere else keeps where it ends inside the
        // pass. A sound always ends its own length after its first frame.
        endAnchor = (
          editId: span.layer.id,
          offset: layer.end - span.start,
          nested: anchor?.endOffset != null,
        );
      }
    }
    // The edit may have become shorter while it was hidden.
    Duration at(TimeSection active, Duration offset) {
      final room = active.end - active.start;
      return active.start + (offset < room ? offset : room);
    }

    // When both anchors hold the end, the one saved first wins. The other
    // one only keeps where the end went while that first pass was hidden.
    if (anchor != null && !_hidden.contains(anchor.editId)) {
      if (after.section(anchor.editId) case final active?) {
        from = at(active, anchor.offset);
        if (sound) {
          to = from + length;
        } else if (anchor.endOffset case final end?) {
          to = at(active, end);
          if (endAnchor?.nested ?? false) endAnchor = null;
        }
      }
      anchor = null;
    }
    if (endAnchor != null && !_hidden.contains(endAnchor.editId)) {
      // Once the pass starts before the start of the layer, the layer no
      // longer reaches into it and its end stays on its footage.
      if (after.section(endAnchor.editId) case final active?
          when !sound && active.start >= from) {
        to = at(active, endAnchor.offset);
        if (anchor case (:final editId, :final offset, endOffset: _?)
            when !endAnchor.nested) {
          anchor = (editId: editId, offset: offset, endOffset: null);
        }
      }
      endAnchor = null;
    }
    if (endAnchor case (:final editId, :final offset, nested: true)
        when anchor?.endOffset == null) {
      endAnchor = (editId: editId, offset: offset, nested: false);
    }
    // Footage that plays backwards maps the two edges in reverse order.
    if (to < from && _backward(layer)) (from, to) = (to, from);
    return _fitOutput(
      layer,
      limit,
      moved: (start: from, end: to, anchor: anchor, endAnchor: endAnchor),
    );
  }
}

/// Fit a result layer to the new video length, retaining a cut sound's
/// original length and fades even if its start did not move.
Caption _fitOutput(
  Caption layer,
  Duration limit, {
  ({
    Duration start,
    Duration end,
    OutputAnchor? anchor,
    OutputEndAnchor? endAnchor,
  })?
  moved,
}) {
  final sound = layer.isCue;
  final uncut = sound ? layer.uncut : null;
  final length = uncut?.length ?? layer.end - layer.start;
  var from = moved?.start ?? layer.start;
  var to = moved?.end ?? from + length;
  final anchor = moved == null ? layer.suspendedAnchor : moved.anchor;
  final endAnchor = moved == null ? layer.suspendedEnd : moved.endAnchor;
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
  // A cut sound remembers its whole length and fades until the video
  // grows again, also across reopening the clip.
  final cut = sound && to - from < length
      ? (
          length: length,
          fadeIn: uncut?.fadeIn ?? layer.fadeIn,
          fadeOut: uncut?.fadeOut ?? layer.fadeOut,
        )
      : null;
  if (from == layer.start &&
      to == layer.end &&
      anchor == layer.suspendedAnchor &&
      endAnchor == layer.suspendedEnd &&
      cut == layer.uncut) {
    return layer;
  }
  if (uncut != null) {
    layer = layer.copyWith(
      end: layer.start + uncut.length,
      fadeIn: uncut.fadeIn,
      fadeOut: uncut.fadeOut,
    );
  }
  if (layer.isCensor || layer.isSound && to - from < length) {
    layer = layer.trimTo(layer.start, layer.start + (to - from));
  }
  return layer.copyWith(
    start: from,
    end: to,
    suspendedAnchor: anchor,
    suspendedEnd: endAnchor,
    uncut: cut,
  );
}
