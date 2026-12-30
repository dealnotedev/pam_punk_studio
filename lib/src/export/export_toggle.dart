import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../app/ui/themes.dart';

/// Mutually exclusive choices for export and publishing settings.
class ExportToggle extends StatelessWidget {
  const ExportToggle({
    super.key,
    required this.label,
    required this.options,
    this.axis = Axis.horizontal,
    this.columns,
  }) : assert(columns == null || columns > 0);

  final String label;
  final List<ExportToggleOption> options;
  final Axis axis;

  /// Split a horizontal choice into rows when the labels need more room.
  final int? columns;

  Widget _row(Iterable<ExportToggleOption> choices) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: [for (final option in choices) Expanded(child: option)],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = columns;
    final Widget choices;
    if (axis == Axis.vertical) {
      choices = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: options,
      );
    } else if (count != null) {
      choices = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          for (var i = 0; i < options.length; i += count)
            _row(options.skip(i).take(count)),
        ],
      );
    } else {
      choices = _row(options);
    }
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: Semantics(
        container: true,
        label: label,
        child: IntrinsicWidth(
          child: Material(
            color: theme.inputBackground,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
              side: BorderSide(color: theme.border, width: 0.5),
            ),
            child: Padding(padding: const EdgeInsets.all(2), child: choices),
          ),
        ),
      ),
    );
  }
}

class ExportToggleOption extends StatelessWidget {
  const ExportToggleOption({
    super.key,
    required this.selected,
    this.compact = false,
    this.dense = false,
    this.iconAboveLabel = false,
    required this.icon,
    required this.label,
    this.tooltip,
    required this.onTap,
  });

  final bool selected;
  final bool compact;
  final bool dense;
  final bool iconAboveLabel;
  final PunkGlyph icon;
  final String label;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = theme.accentColor;
    final enabled = onTap != null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(5),
      side: selected
          ? BorderSide(color: tint.withValues(alpha: enabled ? 0.48 : 0.24))
          : BorderSide.none,
    );
    final foreground = !enabled && !selected
        ? theme.textColorDisabled
        : selected
        ? theme.textColorPrimary
        : theme.textColorSecondary;
    final iconWidget = PunkIcon(
      icon,
      size: 15,
      color: selected && enabled ? tint : foreground,
    );
    final button = Material(
      color: selected
          ? tint.withValues(alpha: enabled ? 0.16 : 0.08)
          : Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        hoverColor: tint.withValues(alpha: 0.10),
        focusColor: tint.withValues(alpha: 0.22),
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 30),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 9 : (dense ? 2 : 5),
                vertical: 4,
              ),
              child: compact
                  ? Center(heightFactor: 1, child: iconWidget)
                  : Flex(
                      direction: iconAboveLabel
                          ? Axis.vertical
                          : Axis.horizontal,
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        iconWidget,
                        Gap(dense || iconAboveLabel ? 4 : 6),
                        Flexible(
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: foreground,
                              fontSize: 12,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    // The InkWell supplies the tap and focus semantics. The label replaces
    // the visible content, which compact options show only as an icon.
    final tooltip = this.tooltip;
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: label,
      tooltip: tooltip,
      child: tooltip == null
          ? button
          : Tooltip(
              message: tooltip,
              excludeFromSemantics: true,
              child: button,
            ),
    );
  }
}
