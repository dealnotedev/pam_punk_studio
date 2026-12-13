import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import 'export_speed.dart';
import 'export_toggle.dart';

export 'export_speed.dart';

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
    final l10n = context.l10n;
    final onChanged = this.onChanged;
    return ExportToggle(
      label: l10n.exportSpeed,
      options: [
        ExportToggleOption(
          selected: value == ExportSpeed.fast,
          compact: compact,
          icon: PunkGlyph.speed,
          label: l10n.exportSpeedFast,
          tooltip: fastUnavailableReason ?? l10n.exportSpeedFastTooltip,
          onTap: onChanged != null && fastUnavailableReason == null
              ? () => onChanged(ExportSpeed.fast)
              : null,
        ),
        ExportToggleOption(
          selected: value == ExportSpeed.quality,
          compact: compact,
          icon: PunkGlyph.diamond,
          label: l10n.exportSpeedQuality,
          tooltip: l10n.exportSpeedQualityTooltip,
          onTap: onChanged == null
              ? null
              : () => onChanged(ExportSpeed.quality),
        ),
      ],
    );
  }
}
