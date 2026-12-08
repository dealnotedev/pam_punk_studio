import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../app/ui/themes.dart';
import 'encoding_plan.dart';

class ExportPlanSummary extends StatelessWidget {
  const ExportPlanSummary({super.key, required this.plan});

  final ExportPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final numbers = NumberFormat('0.##', l10n.localeName);
    final style = theme.textTheme.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final video = switch (plan.crf) {
      final int quality => l10n.exportVideoQuality(quality),
      null => l10n.exportTargetVideoRate(
        numbers.format(plan.videoBitRate / 1000000),
      ),
    };
    final audio = plan.audioBitRate == 0
        ? l10n.exportNoAudio
        : l10n.exportAudioRate(numbers.format(plan.audioBitRate / 1000));
    final limit = l10n.exportSizeLimit(
      numbers.format(ExportPlan.maxOutputBytes / 1000000),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.exportFileProfile(
            plan.width,
            plan.height,
            numbers.format(plan.frameRate),
          ),
          style: style?.copyWith(
            color: theme.textColorPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '$video · $audio · $limit',
          style: style?.copyWith(color: theme.textColorSecondary),
        ),
      ],
    );
  }
}
