import 'dart:io';

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/punk_dialog.dart';
import 'missing_clip_search.dart';

Future<MissingClipMatch?> chooseMissingClipMatch(
  BuildContext context,
  Directory directory,
  List<MissingClipMatch> matches,
) {
  final segments = directory.absolute.uri.pathSegments;
  final depth = segments.lastOrNull == ''
      ? segments.length - 1
      : segments.length;
  return showDialog<MissingClipMatch>(
    context: context,
    builder: (context) {
      final l10n = context.l10n;
      return PunkDialog(
        title: l10n.highlightsSearchMissingClipChoose,
        maxWidth: 500,
        scrollable: false,
        actions: [
          CustomButton(
            text: MaterialLocalizations.of(context).cancelButtonLabel,
            style: CustomButtonStyle.outlined,
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: matches.length,
          separatorBuilder: (_, _) => const Gap(8),
          itemBuilder: (context, index) {
            final match = matches[index];
            final relativePath = File(match.path).absolute.uri.pathSegments
                .skip(depth)
                .join(Platform.pathSeparator);
            final reason = switch ((match.sameName, match.sameModifiedTime)) {
              (true, true) => l10n.highlightsSearchMissingClipSameFile,
              (true, false) => l10n.highlightsSearchMissingClipSameName,
              _ => l10n.highlightsSearchMissingClipSameTime,
            };
            return PunkDialogItem(
              icon: PunkGlyph.movie,
              label: relativePath,
              subtitle: reason,
              onTap: () => Navigator.of(context).pop(match),
            );
          },
        ),
      );
    },
  );
}
