import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/punk_dialog.dart';
import 'text/caption_controller.dart';
import 'text/caption_store.dart';

enum _Action { retry, fresh }

String projectProblem(BuildContext context, ProjectLoadState state) =>
    state == ProjectLoadState.damaged
    ? context.l10n.projectDamaged
    : context.l10n.captionReadFailed;

/// Only a confirmed reset can remove an unreadable project.
Future<void> showProjectLoadError(
  BuildContext context,
  CaptionController controller,
  CaptionStore store,
) async {
  final source = controller.source;
  final key = controller.sourceKey;
  final state = controller.loadState;
  if (source == null || !state.failed) return;
  final l10n = context.l10n;
  final choice = await showPunkChoice(
    context,
    title: l10n.projectLoadError,
    message: projectProblem(context, state),
    actions: {
      if (state == ProjectLoadState.damaged && key != null)
        _Action.fresh: l10n.projectStartFresh,
      _Action.retry: l10n.clipTagsRetry,
    },
  );
  bool current() =>
      context.mounted &&
      identical(source, controller.source) &&
      controller.loadState == state &&
      controller.sourceKey == key;
  if (!context.mounted || choice == null || !current()) return;
  if (choice == _Action.fresh) {
    final approve = await confirmPunkAction(
      context,
      title: l10n.projectStartFresh,
      message: l10n.projectFreshPrompt,
      action: l10n.projectDeleteEdits,
      destructive: true,
    );
    if (!approve || !current()) return;
    await store.startFresh(key!, video: source);
  }
  if (current()) await controller.open(source);
}

/// Changes that would make the project unreadable are never saved. Leaving
/// the clip drops them, so ask first. Cancelling keeps the clip open, where
/// Undo brings back a version that saves.
Future<bool> confirmLeavingUnreadableChanges(
  BuildContext context,
  CaptionController controller,
) async {
  if (!controller.unreadableChanges) return true;
  final l10n = context.l10n;
  return confirmPunkAction(
    context,
    title: l10n.projectChangesUnsaved,
    message: l10n.projectChangesUnsavedPrompt,
    action: l10n.projectLeaveWithoutChanges,
    destructive: true,
  );
}

/// Keep the player and the window usable when closing is cancelled.
Future<bool> saveProjectsBeforeExit(
  BuildContext context,
  CaptionController controller,
) async {
  final l10n = context.l10n;
  await controller.flush();
  if (!context.mounted ||
      !await confirmLeavingUnreadableChanges(context, controller)) {
    return false;
  }
  while (controller.dirty) {
    if (!context.mounted) return false;
    // Resolve temporary failures first so cancelling a retry never loses
    // unsaved edits from a different recording.
    final conflicts = controller.conflictedKeys;
    final discard = conflicts.isNotEmpty && !controller.hasRetryableWrites;
    final approved = await confirmPunkAction(
      context,
      title: l10n.projectUnsaved,
      message: discard
          ? l10n.projectConflictPrompt(conflicts.length)
          : l10n.projectBeforeExit,
      action: discard ? l10n.projectDiscardConflicts : l10n.clipTagsRetry,
      destructive: discard,
    );
    if (!approved || !context.mounted) return false;
    if (discard) {
      controller.discardConflicts(conflicts);
    } else {
      await controller.flush();
    }
  }
  return true;
}
