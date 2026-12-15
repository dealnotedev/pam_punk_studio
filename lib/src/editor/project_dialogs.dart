import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import '../platform/windows/windows_explorer.dart';
import 'text/caption_controller.dart';
import 'text/caption_store.dart';

enum _Action { retry, copy, reveal, review, fresh }

Future<T?> _choose<T>(
  BuildContext context,
  String title,
  String message,
  Map<T, String> actions,
) => showDialog<T>(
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
            style: CustomButtonStyle.secondary,
            onTap: () => Navigator.pop(context),
          ),
          for (final entry in actions.entries)
            CustomButton(
              text: entry.value,
              style: entry.key == actions.keys.last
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
}) async => await _choose(context, title, message, {true: action}) == true;

String projectProblem(BuildContext context, ProjectLoadState state) =>
    switch (state) {
      ProjectLoadState.newer => context.l10n.projectNewer,
      ProjectLoadState.damaged => context.l10n.projectDamaged,
      _ => context.l10n.captionReadFailed,
    };

/// A damaged file can only be replaced after the user reviews the recovery
/// and the store checks the original again. Future formats stay read-only.
Future<void> showProjectRecovery(
  BuildContext context,
  CaptionController controller,
  CaptionStore store,
) async {
  final source = controller.source;
  final key = controller.sourceKey;
  if (source == null || !controller.loadState.failed) return;
  final l10n = context.l10n;
  final damaged = controller.loadState == ProjectLoadState.damaged;
  final choice = await _choose(
    context,
    l10n.projectRecovery,
    projectProblem(context, controller.loadState),
    {
      if (key != null) _Action.reveal: l10n.highlightsOpenFolder,
      if (damaged && key != null) _Action.fresh: l10n.projectStartFresh,
      if (damaged && key != null) _Action.review: l10n.projectRecover,
      _Action.retry: l10n.clipTagsRetry,
    },
  );
  bool current() =>
      context.mounted &&
      identical(source, controller.source) &&
      controller.loadState.failed &&
      controller.sourceKey == key;
  if (!context.mounted || choice == null || !current()) return;
  if (choice == _Action.reveal) {
    await WindowsExplorer.revealFile(store.projectFile(key!).path);
    return;
  }
  if (choice == _Action.review) {
    final result = await store.recover(key!, source);
    if (!context.mounted || !current()) return;
    final approve = await confirmProjectAction(
      context,
      title: l10n.projectRecovery,
      message: [
        if (result.fromBackup) l10n.projectFromBackup,
        l10n.projectReview(result.project.layers.length),
        if (result.omitted.isNotEmpty)
          l10n.projectSkipped(result.omitted.join(', ')),
        if (result.adjusted.isNotEmpty)
          l10n.projectAdjusted(result.adjusted.join(', ')),
        if (result.framingReset) l10n.projectFramingReset,
        result.file.path,
      ].join('\n\n'),
      action: l10n.projectUseCopy,
    );
    if (!approve || !current()) return;
    await store.restore(key, result);
  } else if (choice == _Action.fresh) {
    final approve = await confirmProjectAction(
      context,
      title: l10n.projectRecovery,
      message: l10n.projectFreshPrompt,
      action: l10n.projectStartFresh,
    );
    if (!approve || !current()) return;
    await store.startFresh(key!, video: source);
  }
  if (current()) await controller.open(source);
}

/// Keep the player and the window usable when closing is cancelled.
Future<bool> saveProjectsBeforeExit(
  BuildContext context,
  CaptionController controller, {
  Future<String?> Function()? chooseDirectory,
}) async {
  final l10n = context.l10n;
  await controller.flush();
  while (controller.dirty) {
    if (!context.mounted) return false;
    final action = await _choose(
      context,
      l10n.projectUnsaved,
      l10n.projectBeforeExit,
      {
        _Action.copy: l10n.projectCopyAndExit,
        _Action.retry: l10n.clipTagsRetry,
      },
    );
    if (action == null || !context.mounted) return false;
    if (action == _Action.retry) {
      await controller.flush();
      continue;
    }
    try {
      final path = await (chooseDirectory ?? getDirectoryPath)();
      if (path == null) return false;
      await controller.saveCopies(Directory(path));
      return true;
    } catch (error) {
      debugPrint('Could not save a recovery copy: $error');
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.captionSaveFailed)));
      }
    }
  }
  return !controller.dirty;
}
