part of 'caption_controller.dart';

/// The same [TimeMap] drives preview and the ripple of independent layers.
/// A pause takes space on this track without consuming source time.
final class _EditTrack {
  _EditTrack(List<Caption> edits, ProjectFraming framing)
    : map = TimeMap(layers: edits, start: framing.start, end: framing.end) {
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
      starts[span.start] = clipped.start;
      if (edit.timing!.kind == TimeKind.pause) pauses[edit.start] = span.end;
    }
  }

  final TimeMap map;
  final hidden = <int>{};
  final spans = <int, Caption>{};
  final starts = <Duration, Duration>{};
  final pauses = <Duration, Duration>{};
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
      if (length == nextLength) return target.start + offset;
      final kind = span.timing!.kind;
      if (kind == TimeKind.pause || kind == TimeKind.freezeFrame) {
        return target.start + (offset < nextLength ? offset : nextLength);
      }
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
    final source =
        before.starts[position] ?? before.map.timelineSource(position);
    final resume = after.pauses[source];
    if (!end && resume != null) return resume;
    return after.map.timelinePosition(source);
  }

  Caption move(Caption layer) {
    final length = layer.end - layer.start;
    var from = _edge(layer.start, end: false);
    var to = layer.isSound ? from + length : _edge(layer.end, end: true);
    // A disabled or trimmed pass no longer has a unique inverse on the
    // output clock. Save only this lost offset until the pass is restored.
    var anchor = layer.suspendedAnchor;
    if (anchor == null && after.hidden.isNotEmpty) {
      for (final span in before.spans.values) {
        if (after.hidden.contains(span.id) && span.visibleAt(layer.start)) {
          anchor = (editId: span.id, offset: layer.start - span.start);
          break;
        }
      }
    }
    if (anchor != null && !after.hidden.contains(anchor.editId)) {
      final active = after.spans[anchor.editId];
      if (active != null) {
        from = active.start + anchor.offset;
        to = from + length;
      }
      anchor = null;
    }
    // A recording keeps its playback rate. A removed hold can also collapse
    // both visual endpoints to a single instant. Keep the layer editable.
    if (to <= from) to = from + length;
    if (to > limit) {
      from = clampTimelinePosition(from - (to - limit), Duration.zero, limit);
      to = limit;
    }
    if (from == layer.start &&
        to == layer.end &&
        anchor == layer.suspendedAnchor) {
      return layer;
    }
    if (layer.isSound && to - from < length) {
      layer = layer.trimTo(layer.start, layer.start + (to - from));
    }
    return layer.copyWith(start: from, end: to, suspendedAnchor: anchor);
  }
}
