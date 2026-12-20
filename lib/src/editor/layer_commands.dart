import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import 'group_actions.dart';
import 'text/caption_controller.dart';
import 'text/layer_label.dart';

/// Delete and Duplicate behave the same from the toolbar, the right-click
/// menu and the keyboard. A selected group acts as a whole.
bool canDuplicateSelection(CaptionController controller) =>
    controller.groupSelected
    ? controller.canDuplicateGroup
    : controller.canDuplicate;

/// Why Duplicate is unavailable, or null when the selection can be copied.
/// The right-click menu shows it on its disabled item.
String? duplicateBlockedReason(
  BuildContext context,
  CaptionController controller,
) => canDuplicateSelection(controller)
    ? null
    : context.l10n.captionDuplicateNoRoom;

/// Ctrl+D cannot be disabled, so it shows the same reason in a snackbar.
void duplicateSelection(BuildContext context, CaptionController controller) {
  if (duplicateBlockedReason(context, controller) case final reason?) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(reason)));
  } else if (controller.groupSelected) {
    controller.duplicateGroup();
  } else {
    duplicateLayer(context, controller);
  }
}

/// Duplicates the selected layer. A time edit copy finds no room in the cut
/// only rarely. Outside the cut it has no effect, so say where it went.
void duplicateLayer(BuildContext context, CaptionController controller) {
  final message = context.l10n.captionDuplicateOutside;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final original = controller.selected;
  final copy = controller.duplicate();
  final map = controller.timeMap;
  if (copy == null ||
      original == null ||
      !map.includes(original) ||
      map.includes(copy)) {
    return;
  }
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// A group goes through the removal confirmation. A single layer is removed
/// at once and the snackbar names it with an Undo action.
Future<void> deleteSelection(
  BuildContext context,
  CaptionController controller,
) async {
  if (!controller.ready) return;
  if (controller.groupSelected) {
    return confirmGroupRemoval(context, controller);
  }
  final layer = controller.selected;
  if (layer == null) return;
  // Removing can close the inspector that owns this context.
  final l10n = context.l10n;
  final name = layerName(context, layer);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final before = controller.layers;
  controller.remove();
  if (messenger == null || identical(before, controller.layers)) return;
  // A mute, a crop or a trim keeps the layer list but still moves the
  // history. Compare history positions, so Undo never reverts a later edit.
  final revision = controller.historyRevision;
  bool current() =>
      controller.historyRevision == revision && !controller.gestureActive;
  messenger.removeCurrentSnackBar();
  final notice = messenger.showSnackBar(
    SnackBar(
      content: Text(l10n.layerDeleted(name)),
      persist: false,
      action: SnackBarAction(
        label: l10n.layerDeletedUndo,
        onPressed: () {
          if (current()) controller.undo();
        },
      ),
    ),
  );
  // Any later edit makes the Undo action stale.
  var open = true;
  void follow() {
    if (!open || controller.historyRevision == revision) return;
    open = false;
    controller.removeListener(follow);
    notice.close();
  }

  controller.addListener(follow);
  notice.closed.whenComplete(() {
    open = false;
    controller.removeListener(follow);
  });
}
