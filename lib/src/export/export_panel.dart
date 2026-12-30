import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import '../app/ui/themes.dart';
import 'encoding_plan.dart';
import 'export_card.dart';
import 'export_plan_summary.dart';
import 'export_speed_toggle.dart';
import 'export_toggle.dart';
import 'frame_interpolation.dart';

/// Shared encoding controls followed by the selected profile's export action.
class ExportPanel extends StatelessWidget {
  const ExportPanel({
    super.key,
    required this.plan,
    required this.speed,
    required this.onSpeedChanged,
    required this.onExport,
    this.interpolation,
    this.onInterpolationChanged,
    this.postOptionsBuilder,
    this.encoderLabel,
    this.fastUnavailableReason,
    this.starting = false,
    this.withoutLayers = false,
    this.profile = ExportProfile.discord,
    this.audioFormat = AudioFormat.mp3,
    this.onAudioFormatChanged,
  }) : assert(!withoutLayers || postOptionsBuilder == null);

  /// Panels narrower than this, scaled with the text size, show the speed
  /// options as icons.
  static const labelledToggleWidth = 560.0;

  /// Null when the selection cannot be exported for the current profile.
  final ExportPlan? plan;
  final ExportSpeed speed;
  final ValueChanged<ExportSpeed>? onSpeedChanged;
  final VoidCallback? onExport;

  /// Null when the edit has no slow-motion frames to fill for this plan.
  final FrameInterpolation? interpolation;
  final ValueChanged<FrameInterpolation>? onInterpolationChanged;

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
  final AudioFormat audioFormat;
  final ValueChanged<AudioFormat>? onAudioFormatChanged;

  Widget _audioPanel(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final plan = this.plan;
    final change = starting ? null : onAudioFormatChanged;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExportCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.exportAudioFormat, style: theme.textTheme.labelLarge),
              const Gap(8),
              ExportToggle(
                label: l10n.exportAudioFormat,
                options: [
                  for (final format in AudioFormat.values)
                    ExportToggleOption(
                      selected: (plan?.audioFormat ?? audioFormat) == format,
                      icon: format == AudioFormat.mp3
                          ? PunkGlyph.musicNote
                          : PunkGlyph.soundFx,
                      label: format.name.toUpperCase(),
                      onTap: change == null ? null : () => change(format),
                    ),
                ],
              ),
              const Gap(12),
              if (plan != null)
                ExportPlanSummary(plan: plan)
              else
                Text(
                  l10n.exportAudioMissing,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
        const Gap(12),
        CustomButton(
          style: CustomButtonStyle.primary,
          onTap: plan == null || starting ? null : onExport,
          loading: starting,
          prefixIcon: PunkGlyph.download,
          text: l10n.exportAudio,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: (plan?.destination ?? profile) == ExportProfile.audio
          ? _audioPanel(context)
          : _videoPanel(context),
    );
  }

  Widget _videoPanel(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final plan = this.plan;
    final smoothing = withoutLayers || plan == null ? null : interpolation;
    final smoothingHint = switch (smoothing) {
      null || FrameInterpolation.repeat => null,
      FrameInterpolation.rifeBalanced => l10n.exportRifeBalancedHint,
      FrameInterpolation.rifeMaxQuality => l10n.exportRifeMaxQualityHint,
    };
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
    Widget slowMotionChoice(FrameInterpolation selected) => Wrap(
      spacing: 12,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(l10n.exportSlowMotion, style: theme.textTheme.labelLarge),
        PunkMenu<FrameInterpolation>.choice(
          value: selected,
          tooltip: l10n.exportSlowMotionTooltip,
          onSelected: starting ? null : onInterpolationChanged,
          items: [
            for (final mode in FrameInterpolation.values)
              PunkMenuItem(
                value: mode,
                label: switch (mode) {
                  FrameInterpolation.repeat => l10n.exportNoFrameGeneration,
                  FrameInterpolation.rifeBalanced => l10n.exportRifeBalanced,
                  FrameInterpolation.rifeMaxQuality =>
                    l10n.exportRifeMaxQuality,
                },
              ),
          ],
        ),
      ],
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
            ExportProfile.tiktok => l10n.tiktokExportFrameSize,
            ExportProfile.audio => l10n.exportAudioMissing,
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final rowWidth = constraints.maxWidth - panelPadding.horizontal;
        if (withoutLayers ||
            smoothing != null ||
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
                    if (smoothing != null) ...[
                      const Gap(12),
                      slowMotionChoice(smoothing),
                      if (smoothingHint != null) ...[
                        const Gap(6),
                        Text(smoothingHint, style: secondary),
                      ],
                    ],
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
    );
  }
}
