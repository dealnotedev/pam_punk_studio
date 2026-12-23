import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';

class GallerySectionHeader extends StatelessWidget {
  const GallerySectionHeader({
    super.key,
    required this.icon,
    required this.onIconTap,
    required String this.iconLabel,
    this.foregroundColor,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.below,
  }) : expanded = null;

  const GallerySectionHeader.collapsible({
    super.key,
    required bool this.expanded,
    required VoidCallback onToggle,
    this.foregroundColor,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.below,
  }) : icon = expanded ? PunkGlyph.chevronDown : PunkGlyph.chevronRight,
       onIconTap = onToggle,
       iconLabel = null;

  // Leave room for the hover animation above the first row.
  static const cardGap = 12.0;
  static const gridTop = 4.0;
  static const padding = EdgeInsets.fromLTRB(14, 10, 14, cardGap - gridTop);

  final PunkGlyph icon;
  final VoidCallback? onIconTap;
  final String? iconLabel;
  final Color? foregroundColor;
  final bool? expanded;
  final Widget title;
  final Widget subtitle;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Semantics(
                expanded: expanded,
                label: switch (expanded) {
                  true => context.l10n.highlightsCollapseSection,
                  false => context.l10n.highlightsExpandSection,
                  null => iconLabel,
                },
                child: RippleIcon(
                  size: 19,
                  padding: 9,
                  borderRadius: BorderRadius.circular(7),
                  background: theme.gallerySectionToggleSurface,
                  onTap: onIconTap,
                  iconWidget: PunkIcon(
                    icon,
                    size: 19,
                    color: foregroundColor ?? theme.textColorPrimary,
                  ),
                ),
              ),
              const Gap(10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: DefaultTextStyle.merge(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: foregroundColor ?? theme.textColorPrimary,
                        ),
                        child: title,
                      ),
                    ),
                    DefaultTextStyle.merge(
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: foregroundColor ?? theme.textColorSecondary,
                      ),
                      child: subtitle,
                    ),
                  ],
                ),
              ),
              if (trailing case final action?) ...[const Gap(8), action],
            ],
          ),
          if (below case final controls?) ...[const Gap(6), controls],
        ],
      ),
    );
  }
}
