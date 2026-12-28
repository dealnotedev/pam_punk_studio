import 'dart:io';

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/punk_dialog.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_rating_store.dart';

Future<bool> confirmMissingClipRemoval(
  BuildContext context,
  String fileName, {
  int totalProjects = 0,
}) {
  final l10n = context.l10n;
  return confirmPunkAction(
    context,
    title: l10n.highlightsRemoveMissingClipTitle,
    item: PunkDialogItem(icon: PunkGlyph.movie, label: fileName),
    message: [
      l10n.highlightsRemoveMissingClipPrompt,
      if (totalProjects > 1) l10n.missingDeleteAllProjects(totalProjects),
    ].join('\n'),
    action: l10n.highlightsDeleteClipDataAction,
    destructive: true,
  );
}

Future<bool> confirmMissingClipsRemoval(
  BuildContext context,
  List<CatalogClip> clips, {
  required int projectsWithLayers,
  int totalProjects = 0,
  bool hasMultipleProjects = false,
}) async {
  if (clips.isEmpty) return false;
  if (clips.length == 1) {
    return confirmMissingClipRemoval(
      context,
      File(clips.single.path).uri.pathSegments.last,
      totalProjects: totalProjects,
    );
  }
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final l10n = context.l10n;
      final theme = Theme.of(context);
      return PunkDialog(
        title: l10n.missingDeleteTitle(clips.length),
        maxWidth: 520,
        actions: [
          CustomButton(
            text: MaterialLocalizations.of(context).cancelButtonLabel,
            style: CustomButtonStyle.primary,
            onTap: () => Navigator.pop(context),
          ),
          CustomButton(
            text: l10n.highlightsDeleteClipDataAction,
            style: CustomButtonStyle.outlined,
            onTap: () => Navigator.pop(context, true),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.missingDeletePrompt,
              style: TextStyle(
                color: theme.textColorSecondary,
                fontSize: 14,
                height: 1.4,
              ),
            ),
            if (hasMultipleProjects || projectsWithLayers > 0) ...[
              const Gap(8),
              Text(
                hasMultipleProjects
                    ? l10n.missingDeleteAllProjects(totalProjects)
                    : l10n.missingDeleteProjects(projectsWithLayers),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: theme.textColorPrimary,
                ),
              ),
            ],
            const Gap(12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                primary: false,
                shrinkWrap: true,
                itemCount: clips.length,
                separatorBuilder: (_, _) => const Gap(8),
                itemBuilder: (context, index) {
                  final file = File(clips[index].path);
                  return PunkDialogItem(
                    icon: PunkGlyph.movie,
                    label: file.uri.pathSegments.last,
                    subtitle: file.parent.path,
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
  return confirmed == true;
}
