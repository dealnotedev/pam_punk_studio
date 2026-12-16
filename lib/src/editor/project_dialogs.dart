import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'text/caption_controller.dart';
import 'text/caption_store.dart';

enum _Action { retry, fresh }

Future<T?> _choose<T>(
  BuildContext context,
  String title,
  String message,
  Map<T, String> actions, {
  bool destructive = false,
}) => showDialog<T>(
  context: context,
  builder: (context) {
    final theme = Theme.of(context);
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: AlertDialog(
        backgroundColor: theme.surfaceSecondary,
        shape: BeveledRectangleBorder(
          side: BorderSide(color: theme.border),
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(12),
            bottomLeft: Radius.circular(12),
          ),
        ),
        insetPadding: const EdgeInsets.all(16),
        scrollable: true,
        title: Text(title),
        content: SizedBox(width: 410, child: Text(message)),
        actions: [
          CustomButton(
            text: MaterialLocalizations.of(context).cancelButtonLabel,
            style: destructive
                ? CustomButtonStyle.primary
                : CustomButtonStyle.secondary,
            onTap: () => Navigator.pop(context),
          ),
          for (final entry in actions.entries)
            CustomButton(
              text: entry.value,
              style: !destructive && entry.key == actions.keys.last
                  ? CustomButtonStyle.primary
                  : CustomButtonStyle.secondary,
              onTap: () => Navigator.pop(context, entry.key),
            ),
        ],
      ),
    );
  },
);

Future<bool> confirmProjectAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
}) async =>
    await _choose(context, title, message, {
      true: action,
    }, destructive: destructive) ==
    true;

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
  final choice = await _choose(
    context,
    l10n.projectLoadError,
    projectProblem(context, state),
    {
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
    final approve = await confirmProjectAction(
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

/// Keep the player and the window usable when closing is cancelled.
Future<bool> saveProjectsBeforeExit(
  BuildContext context,
  CaptionController controller,
) async {
  final l10n = context.l10n;
  await controller.flush();
  while (controller.dirty) {
    if (!context.mounted) return false;
    // Resolve temporary failures first so cancelling a retry never loses
    // unsaved edits from a different recording.
    final conflicts = controller.conflictedKeys;
    final discard = conflicts.isNotEmpty && !controller.hasRetryableWrites;
    final approved = await confirmProjectAction(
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
