import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'encoding_plan.dart';
import 'export_card.dart';
import 'export_plan_summary.dart';
import 'export_speed_toggle.dart';

/// Shared encoding controls followed by the selected profile's export action.
class ExportPanel extends StatelessWidget {
  const ExportPanel({
    super.key,
    required this.plan,
    required this.speed,
    required this.onSpeedChanged,
    required this.onExport,
    this.postOptionsBuilder,
    this.encoderLabel,
    this.fastUnavailableReason,
    this.starting = false,
    this.withoutLayers = false,
    this.profile = ExportProfile.discord,
  }) : assert(!withoutLayers || postOptionsBuilder == null);

  /// Panels narrower than this, scaled with the text size, show the speed
  /// options as icons.
  static const labelledToggleWidth = 560.0;

  /// Null when the selection cannot be exported for the current profile.
  final ExportPlan? plan;
  final ExportSpeed speed;
  final ValueChanged<ExportSpeed>? onSpeedChanged;
  final VoidCallback? onExport;

  /// Publishing requires a valid plan and an idle encoder.
  final Widget Function(bool enabled)? postOptionsBuilder;

  /// Replaces the encoder name in the summary.
  final String? encoderLabel;

  /// Explains why GPU encoding is unavailable. It is shown below the summary
  /// so that the reason does not depend on hovering a disabled option.
  final String? fastUnavailableReason;

  /// Shows progress while the export waits for GPU detection.
  final bool starting;
  final bool withoutLayers;

  /// The selected destination when the current selection has no valid plan.
  final ExportProfile profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final plan = this.plan;
    final sendToPhone =
        !withoutLayers && (plan?.destination ?? profile) == ExportProfile.phone;
    final reason = fastUnavailableReason;
    final secondary = TextStyle(color: theme.textColorSecondary, fontSize: 12);
    final enabled = plan != null && !starting;
    final action =
        postOptionsBuilder?.call(enabled) ??
        CustomButton(
          style: CustomButtonStyle.primary,
          onTap: enabled ? onExport : null,
          loading: starting,
          tooltip: starting ? l10n.exportCheckingGpu : null,
          prefixIcon: sendToPhone ? PunkGlyph.phone : PunkGlyph.lightning,
          text: withoutLayers
              ? l10n.projectExportPlain
              : sendToPhone
              ? l10n.phoneExportAction
              : l10n.exportClip,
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
          Text(switch (profile) {
            ExportProfile.discord => l10n.errorSegmentTooLong,
            ExportProfile.phone => l10n.phoneExportSizeLimit,
            ExportProfile.tiktok => l10n.tiktokFrameSize,
          }, style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
        if (starting && postOptionsBuilder != null)
          Text(l10n.exportCheckingGpu, style: secondary),
        if (sendToPhone && plan != null) ...[
          const Gap(8),
          Text(l10n.phoneExportHint, style: secondary),
        ],
        if (reason != null) ...[
          const Gap(4),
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
              const Gap(6),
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
          if (withoutLayers ||
              sendToPhone ||
              postOptionsBuilder != null ||
              rowWidth < 400) {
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
                      const Gap(8),
                      LayoutBuilder(
                        builder: (context, space) =>
                            speedToggle(space.maxWidth < scaler.scale(165)),
                      ),
                    ],
                  ),
                ),
                const Gap(12),
                action,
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
                  const Gap(12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      speedToggle(rowWidth < scaler.scale(labelledToggleWidth)),
                      const Gap(10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: action,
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
