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
    if (editingTime &&
        layer != null &&
        layer.isTime &&
        !layer.bypassed &&
        controller.timeMap.plan != null &&
        !previous.contains(layer)) {
      final play =
          !controller.gestureActive && layer.timing!.kind != TimeKind.pause;
      final adjust = previous.any((old) => old.id == layer.id);
      preview(controller.timelineSpan(layer), play, adjust);
    } else {
      refresh();
    }
  }
}
