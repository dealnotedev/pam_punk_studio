import 'package:gap/gap.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
import 'encoding_plan.dart';
import 'export_card.dart';

class ExportPlanSummary extends StatelessWidget {
  const ExportPlanSummary({super.key, required this.plan, this.encoderLabel});

  final ExportPlan plan;

  /// Replaces the encoder name, for example while GPU detection runs.
  final String? encoderLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final numbers = NumberFormat('0.##', l10n.localeName);
    final style = theme.textTheme.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final primary = style?.copyWith(
      color: theme.textColorPrimary,
      fontWeight: FontWeight.w700,
    );
    if (plan.audioFormat case final format?) {
      return Text(switch (format) {
        AudioFormat.mp3 => l10n.exportMp3Profile,
        AudioFormat.wav => l10n.exportWavProfile,
      }, style: primary);
    }
    final encoder =
        encoderLabel ??
        switch (plan.encoder) {
          HevcEncoder.x265 => l10n.exportEncoderX265,
          HevcEncoder.nvenc => l10n.exportEncoderNvenc,
          HevcEncoder.qsv => l10n.exportEncoderQsv,
          HevcEncoder.amf => l10n.exportEncoderAmf,
        };
    final targetBitRate = plan.encoder.isHardware
        ? plan.hardwareRateControl.targetBitRate
        : plan.videoBitRate;
    final video = switch (plan.crf) {
      final int quality => l10n.exportVideoQuality(quality),
      null => l10n.exportTargetVideoRate(
        numbers.format(targetBitRate / 1000000),
      ),
    };
    final audio = plan.audioBitRate == 0
        ? l10n.exportNoAudio
        : l10n.exportAudioRate(numbers.format(plan.audioBitRate / 1000));
    final fps = numbers.format(plan.frameRate);
    final videoSettings = [
      encoder,
      video,
      if (plan.isTikTok && plan.crf != null)
        l10n.exportPeakVideoRate(numbers.format(plan.videoBitRate / 1000000)),
    ];
    final sizeLimit = switch (plan.destination) {
      ExportProfile.discord => l10n.exportSizeLimit(
        numbers.format(plan.sizeLimitBytes / 1000000),
      ),
      ExportProfile.phone => l10n.phoneExportMaxSize(
        numbers.format(plan.sizeLimitBytes / (1 << 20)),
      ),
      ExportProfile.tiktok || ExportProfile.audio => null,
    };

    if (ExportDrawerLayout.detailedDurationOf(context) != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          ExportDetailRow(l10n.exportFormat, l10n.exportVideoContainer),
          ExportDetailRow(
            l10n.videoResolution,
            l10n.sourceFrameSize(plan.width, plan.height),
          ),
          ExportDetailRow(l10n.videoFrameRate, l10n.sourceFrameRate(fps)),
          ExportDetailRow(l10n.exportEncoder, videoSettings.join(' · ')),
          ExportDetailRow(l10n.exportAudioTrack, audio),
          if (sizeLimit != null) ExportDetailRow(l10n.exportSizeCap, sizeLimit),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          children: [
            Text(
              l10n.exportFileProfile(plan.width, plan.height, fps),
              style: primary,
            ),
            if (sizeLimit != null)
              Text(
                sizeLimit,
                style: primary?.copyWith(color: theme.accentColor),
              ),
          ],
        ),
        const Gap(3),
        Text(
          [...videoSettings, audio].join(' · '),
          style: style?.copyWith(color: theme.textColorSecondary),
        ),
      ],
    );
  }
}
