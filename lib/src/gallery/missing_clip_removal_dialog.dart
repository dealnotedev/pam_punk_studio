import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/punk_dialog.dart';

Future<bool> confirmMissingClipRemoval(BuildContext context, String fileName) {
  final l10n = context.l10n;
  return confirmPunkAction(
    context,
    title: l10n.highlightsRemoveMissingClipTitle,
    item: PunkDialogItem(icon: PunkGlyph.movie, label: fileName),
    message: l10n.highlightsRemoveMissingClipPrompt,
    action: l10n.highlightsDeleteClipDataAction,
    destructive: true,
  );
}
