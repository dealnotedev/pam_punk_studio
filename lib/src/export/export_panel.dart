import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'encoding_plan.dart';
import 'export_card.dart';
import 'export_plan_summary.dart';
import 'export_speed_toggle.dart';

/// The size-limited Discord export. The drawer stacks the same controls
/// that share a row in wider layouts.
class ExportPanel extends StatelessWidget {
  const ExportPanel({
    super.key,
    required this.plan,
    required this.speed,
    required this.onSpeedChanged,
    required this.onExport,
    this.encoderLabel,
    this.fastUnavailableReason,
    this.starting = false,
  });

  /// Panels narrower than this, scaled with the text size, show the speed
  /// options as icons.
  static const labelledToggleWidth = 560.0;

  /// Null when the selection cannot fit the size limit.
  final ExportPlan? plan;
  final ExportSpeed speed;
  final ValueChanged<ExportSpeed>? onSpeedChanged;
  final VoidCallback? onExport;

  /// Replaces the encoder name in the summary.
  final String? encoderLabel;

  /// Explains why GPU encoding is unavailable. It is shown below the summary
  /// so that the reason does not depend on hovering a disabled option.
  final String? fastUnavailableReason;

  /// Shows progress on the button while the export waits for GPU detection.
  final bool starting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final plan = this.plan;
    final reason = fastUnavailableReason;
    final secondary = TextStyle(color: theme.textColorSecondary, fontSize: 12);
    final exportButton = CustomButton(
      style: CustomButtonStyle.primary,
      onTap: plan != null && !starting ? onExport : null,
      loading: starting,
      tooltip: starting ? l10n.exportCheckingGpu : null,
      prefixIcon: PunkGlyph.lightning,
      text: l10n.exportClip,
    );
    Widget speedToggle(bool compact) => ExportSpeedToggle(
      value: speed,
      compact: compact,
      fastUnavailableReason: reason,
      onChanged: onSpeedChanged,
    );
    final summary = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (plan != null)
          ExportPlanSummary(plan: plan, encoderLabel: encoderLabel)
        else
          Text(
            l10n.errorSegmentTooLong,
            style: TextStyle(color: theme.colorScheme.error, fontSize: 12),
          ),
        if (reason != null) ...[
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: PunkIcon(
                  PunkGlyph.info,
                  size: 14,
                  color: theme.textColorSecondary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(child: Text(reason, style: secondary)),
            ],
          ),
        ],
      ],
    );
    const panelPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 10);
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scaler = MediaQuery.textScalerOf(context);
          final rowWidth = constraints.maxWidth - panelPadding.horizontal;
          if (rowWidth < 400) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExportCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      summary,
                      const Divider(height: 24),
                      Text(l10n.exportSpeed, style: theme.textTheme.labelLarge),
                      const SizedBox(height: 8),
                      LayoutBuilder(
                        builder: (context, space) =>
                            speedToggle(space.maxWidth < scaler.scale(165)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                exportButton,
              ],
            );
          }
          return DecoratedBox(
            decoration: theme.cardDecoration,
            child: Padding(
              padding: panelPadding,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: summary),
                  const SizedBox(width: 12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      speedToggle(rowWidth < scaler.scale(labelledToggleWidth)),
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: exportButton,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
