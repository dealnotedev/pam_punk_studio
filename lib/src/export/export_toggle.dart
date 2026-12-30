import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../app/ui/themes.dart';

/// Mutually exclusive choices for export, publishing and editing tools.
///
/// Individual keys press into a panel. In compact toolbars and dense palettes,
/// one raised key moves between positions in a shared recessed track.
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

  @override
  Widget build(BuildContext context) {
    final track = options.every((option) => option._onTrack);
    final gap = track
        ? 2.0
        : options.any((o) => o.iconAboveLabel)
        ? 16.0
        : 12.0;
    Widget row(Iterable<ExportToggleOption> choices) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [for (final option in choices) Expanded(child: option)],
      ),
    );
    final count = columns;
    final Widget choices;
    if (axis == Axis.vertical) {
      choices = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: options,
      );
    } else if (count != null) {
      choices = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [
          for (var i = 0; i < options.length; i += count)
            row(options.skip(i).take(count)),
        ],
      );
    } else {
      choices = row(options);
    }
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: Semantics(
        container: true,
        label: label,
        child: IntrinsicWidth(
          child: track
              ? PunkSurface(
                  depth: PunkDepth.inset,
                  radius: 13,
                  padding: const EdgeInsets.all(4),
                  child: choices,
                )
              : choices,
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

  bool get _onTrack => compact || dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onTap != null;
    final tile = iconAboveLabel && !_onTrack;
    final foreground = !enabled && !selected
        ? theme.textColorDisabled
        : selected
        ? theme.accentColor
        : _onTrack
        ? theme.textColorSecondary
        : theme.textColorPrimary;
    final glyph = PunkIcon(
      icon,
      size: tile
          ? 25
          : compact
          ? 18
          : dense
          ? 15
          : 19,
      color: selected || !enabled ? foreground : theme.textColorSecondary,
    );
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: tile
            ? 82
            : compact
            ? 30
            : dense
            ? 28
            : 44,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact
              ? 6
              : dense
              ? 2
              : 6,
          vertical: tile ? 10 : 4,
        ),
        child: compact
            ? Center(heightFactor: 1, child: glyph)
            : Flex(
                direction: iconAboveLabel ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  glyph,
                  Gap(dense ? 4 : 8),
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: foreground,
                        fontSize: dense ? 12 : 14,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
    final button = PunkAction(
      onTap: onTap,
      depth: _onTrack && !selected ? PunkDepth.flat : PunkDepth.raised,
      selected: selected && !_onTrack,
      radius: tile
          ? 17
          : _onTrack
          ? 9
          : 13,
      child: ExcludeSemantics(
        child: tile
            ? Stack(
                alignment: Alignment.center,
                fit: StackFit.passthrough,
                children: [
                  content,
                  PositionedDirectional(
                    top: 9,
                    end: 9,
                    child: AnimatedScale(
                      scale: selected ? 1 : 0,
                      curve: Curves.easeOutCubic,
                      duration: PunkMotion.duration(context),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.accentColor,
                        ),
                        child: SizedBox.square(
                          dimension: 18,
                          child: Center(
                            child: PunkIcon(
                              PunkGlyph.check,
                              size: 13,
                              color: theme.colorScheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : content,
      ),
    );
    // The action supplies the tap and focus semantics. The label replaces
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
