import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'encoding_plan.dart';
import 'export_plan_summary.dart';
import 'export_speed_toggle.dart';

/// Shows the planned encoding settings, the speed toggle, and the export
/// button in one row.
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
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Narrow panels show the speed options as icons so the summary
            // keeps enough room. The options keep their names in semantics.
            final compactToggle =
                constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(labelledToggleWidth);
            // Top alignment keeps the controls visible when the summary
            // wraps in a short, scrolled panel.
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (plan != null)
                        ExportPlanSummary(
                          plan: plan,
                          encoderLabel: encoderLabel,
                        )
                      else
                        Text(
                          l10n.errorSegmentTooLong,
                          style: TextStyle(
                            color: theme.colorScheme.error,
                            fontSize: 12,
                          ),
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
                  ),
                ),
                const SizedBox(width: 12),
                // The editor plays the clip on Space. Let Space activate the
                // focused option or button instead.
                Shortcuts(
                  shortcuts: const {
                    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExportSpeedToggle(
                        value: speed,
                        compact: compactToggle,
                        fastUnavailableReason: reason,
                        onChanged: onSpeedChanged,
                      ),
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: CustomButton(
                          style: CustomButtonStyle.primary,
                          onTap: plan != null && !starting ? onExport : null,
                          loading: starting,
                          tooltip: starting ? l10n.exportCheckingGpu : null,
                          prefixIcon: PunkGlyph.lightning,
                          text: l10n.exportClip,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
