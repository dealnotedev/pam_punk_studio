import 'package:flutter/foundation.dart';

import '../text/caption.dart';
import '../text/caption_controller.dart';
import 'time_edit.dart';

/// Decide which preview to request when the source time track changes.
final class TimeEditMonitor {
  List<Caption> _edits = const [];

  void reset() => _edits = const [];

  void update(
    CaptionController controller, {
    required bool enabled,
    required bool editingTime,
    required VoidCallback refresh,
    required void Function(Caption bar, bool play, bool adjust) preview,
  }) {
    final edits = controller.layers.where((l) => l.isTime).toList();
    if (listEquals(_edits, edits)) return;
    final previous = _edits;
    _edits = edits;
    // Still remember the new track, so pointer-up cannot replay the edit.
    if (!enabled || !controller.ready || controller.timelineSeekPending) return;
    final layer = controller.selected;
    final map = controller.timeMap;
    // Only the part of an edit inside the cut plays on the result clock.
    // An edit in a trimmed-off margin keeps the playhead where it is.
    final bar = layer == null ? null : controller.timelineSpan(layer);
    if (editingTime &&
        layer != null &&
        bar != null &&
        layer.isTime &&
        !layer.bypassed &&
        map.plan != null &&
        bar.end > map.start &&
        bar.start < map.timelineEnd &&
        !previous.contains(layer)) {
      final play =
          !controller.gestureActive && layer.timing!.kind != TimeKind.pause;
      final adjust = previous.any((old) => old.id == layer.id);
      preview(
        bar.copyWith(
          start: bar.start < map.start ? map.start : bar.start,
          end: bar.end > map.timelineEnd ? map.timelineEnd : bar.end,
        ),
        play,
        adjust,
      );
    } else {
      refresh();
    }
  }
}
