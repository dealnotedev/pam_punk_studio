import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';

/// How exports trade encoding speed for detail.
enum ExportSpeed {
  /// Encode with a hardware HEVC encoder when one is available.
  fast,

  /// Encode with x265 on the CPU.
  quality,
}

/// Chooses between GPU encoding and x265 on the CPU.
class ExportSpeedToggle extends StatelessWidget {
  const ExportSpeedToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.fastUnavailableReason,
    this.compact = false,
  });

  final ExportSpeed value;

  /// Null disables both options, for example during an export.
  final ValueChanged<ExportSpeed>? onChanged;

  /// Explains why GPU encoding is unavailable and disables that option.
  final String? fastUnavailableReason;

  /// Shows only icons. The option names remain in tooltips and semantics.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final onChanged = this.onChanged;
    final fastAvailable = fastUnavailableReason == null;
    return Semantics(
      container: true,
      label: l10n.exportSpeed,
      // Both options take the width of the wider one.
      child: IntrinsicWidth(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.inputBackground,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: theme.border, width: 0.5),
          ),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Row(
              children: [
                Expanded(
                  child: _SpeedOption(
                    selected: value == ExportSpeed.fast,
                    compact: compact,
                    icon: PunkGlyph.speed,
                    label: l10n.exportSpeedFast,
                    tooltip:
                        fastUnavailableReason ?? l10n.exportSpeedFastTooltip,
                    onTap: onChanged != null && fastAvailable
                        ? () => onChanged(ExportSpeed.fast)
                        : null,
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: _SpeedOption(
                    selected: value == ExportSpeed.quality,
                    compact: compact,
                    icon: PunkGlyph.diamond,
                    label: l10n.exportSpeedQuality,
                    tooltip: l10n.exportSpeedQualityTooltip,
                    onTap: onChanged != null
                        ? () => onChanged(ExportSpeed.quality)
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedOption extends StatelessWidget {
  const _SpeedOption({
    required this.selected,
    required this.compact,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final bool selected;
  final bool compact;
  final PunkGlyph icon;
  final String label;
  final String tooltip;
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
    // The InkWell supplies the tap and focus semantics. The label replaces
    // the visible content, which compact options show only as an icon.
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: label,
      tooltip: tooltip,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Material(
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
                    horizontal: compact ? 9 : 10,
                    vertical: 4,
                  ),
                  child: compact
                      ? Center(heightFactor: 1, child: iconWidget)
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            iconWidget,
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
        ),
      ),
    );
  }
}
