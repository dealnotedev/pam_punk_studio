import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import '../app/ui/themes.dart';

enum RatedClipSort { highestRated, newest, oldest, name }

class RatedClipSortToggle extends StatelessWidget {
  const RatedClipSortToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final RatedClipSort value;
  final ValueChanged<RatedClipSort>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Semantics(
      container: true,
      label: l10n.highlightsRatedSort,
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: Material(
          color: theme.inputBackground,
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(7),
              bottomLeft: Radius.circular(7),
            ),
            side: BorderSide(color: theme.border, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                _option(
                  theme,
                  RatedClipSort.highestRated,
                  l10n.highlightsSortRating,
                  tooltip: l10n.highlightsSortHighestRated,
                ),
                _option(theme, RatedClipSort.newest, l10n.highlightsSortNewest),
                _option(theme, RatedClipSort.oldest, l10n.highlightsSortOldest),
                _option(
                  theme,
                  RatedClipSort.name,
                  l10n.highlightsSortAlphabetical,
                  tooltip: l10n.highlightsSortName,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _option(
    ThemeData theme,
    RatedClipSort option,
    String label, {
    String? tooltip,
  }) {
    final change = onChanged;
    final enabled = change != null;
    final selected = option == value;
    final accent = theme.accentColor;
    final description = tooltip ?? label;
    final foreground = !enabled
        ? theme.textColorDisabled
        : selected
        ? theme.textColorPrimary
        : theme.textColorSecondary;
    final shape = BeveledRectangleBorder(
      borderRadius: const BorderRadius.only(
        topRight: Radius.circular(5),
        bottomLeft: Radius.circular(5),
      ),
      side: selected
          ? BorderSide(color: accent.withValues(alpha: enabled ? 0.68 : 0.3))
          : BorderSide.none,
    );
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: description,
      child: Tooltip(
        message: description,
        excludeFromSemantics: true,
        child: Material(
          color: selected ? theme.accentSubtle : Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: shape,
            hoverColor: accent.withValues(alpha: 0.10),
            focusColor: accent.withValues(alpha: 0.22),
            onTap: change == null ? null : () => change(option),
            child: ExcludeSemantics(
              child: Container(
                constraints: const BoxConstraints(minHeight: 28),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (option == RatedClipSort.highestRated) ...[
                      ClipRatingStar(
                        size: 12,
                        filled: selected,
                        color: selected && enabled ? accent : foreground,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
