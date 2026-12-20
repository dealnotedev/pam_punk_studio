import 'package:flutter/foundation.dart';

import '../text/caption.dart';
import '../text/caption_controller.dart';
import 'time_edit.dart';
import 'time_map.dart';

/// Decide which preview to request when the source time track changes.
final class TimeEditMonitor {
  List<Caption> _edits = const [];

  void reset() => _edits = const [];

  void update(
    CaptionController controller, {
    required bool enabled,
    required bool editingTime,
    required VoidCallback refresh,
    required void Function(TimeSection section, bool play, bool adjust) preview,
  }) {
    final map = controller.timeMap;
    if (listEquals(_edits, map.edits)) return;
    final previous = _edits;
    _edits = map.edits;
    // Still remember the new track, so pointer-up cannot replay the edit.
    if (!enabled || !controller.ready || controller.timelineSeekPending) return;
    final layer = controller.selected;
    final section = editingTime && layer != null ? map.section(layer.id) : null;
    if (section == null || previous.contains(section.layer)) {
      refresh();
      return;
    }
    final play =
        !controller.gestureActive && section.timing.kind != TimeKind.pause;
    final adjust = previous.any((old) => old.id == section.layer.id);
    preview(section, play, adjust);
  }
}
