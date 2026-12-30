import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/punk_dialog.dart';

Future<bool> confirmMissingClipsRemoval(
  BuildContext context, {
  required int clipCount,
  required int projectsWithLayers,
  int totalProjects = 0,
  bool hasMultipleProjects = false,
}) {
  if (clipCount <= 0) return Future.value(false);
  final l10n = context.l10n;
  return confirmPunkAction(
    context,
    title: l10n.missingDeleteTitle(clipCount),
    message: [
      l10n.missingDeletePrompt(clipCount),
      if (hasMultipleProjects)
        l10n.missingDeleteAllProjects(totalProjects)
      else if (clipCount > 1 && projectsWithLayers > 0)
        l10n.missingDeleteProjects(projectsWithLayers),
    ].join('\n'),
    action: l10n.highlightsDeleteClipDataAction,
    destructive: true,
  );
}
