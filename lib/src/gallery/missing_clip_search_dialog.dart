import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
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
      final theme = Theme.of(context);
      return AlertDialog(
        title: Text(l10n.highlightsSearchMissingClipChoose),
        content: SizedBox(
          width: 460,
          height: math.min(
            MediaQuery.sizeOf(context).height * 0.5,
            matches.length * 80.0,
          ),
          child: ListView.separated(
            itemCount: matches.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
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
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: PunkIcon(PunkGlyph.movie, color: theme.accentColor),
                title: Text(
                  relativePath,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(reason),
                onTap: () => Navigator.of(context).pop(match),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
        ],
      );
    },
  );
}
