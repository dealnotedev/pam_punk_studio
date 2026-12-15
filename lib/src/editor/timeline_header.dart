import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'trim_controls.dart';

class TimelineHeader extends StatelessWidget {
  const TimelineHeader({
    super.key,
    required this.onEdit,
    required this.loading,
    required this.trimControls,
    this.position,
  });

  final VoidCallback? onEdit;
  final bool loading;
  final TrimControls trimControls;
  final Widget? position;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final edit = CustomButton(
      text: l10n.editVideo,
      prefixIcon: PunkGlyph.edit,
      style: CustomButtonStyle.secondary,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      tooltip: loading ? l10n.captionLoading : null,
      onTap: loading ? null : onEdit,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        final showTitle = constraints.maxWidth >= 500 * scale;
        if (!showTitle && position == null && scale <= 1.2) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 12,
            children: [
              edit,
              Flexible(child: trimControls),
            ],
          );
        }
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            if (showTitle)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(
                    l10n.clipTimeline,
                    style: TextStyle(
                      color: theme.textColorPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  edit,
                ],
              )
            else
              edit,
            ?position,
            trimControls,
          ],
        );
      },
    );
  }
}
