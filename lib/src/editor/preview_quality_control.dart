import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/preview_quality.dart';
import '../app/ui/menu.dart';
import 'preview_resolution.dart';
import 'preview_speed_control.dart';

/// The selected setting stays on Auto when playback changes resolution.
class PreviewQualityControl extends StatelessWidget {
  const PreviewQualityControl({
    super.key,
    required this.quality,
    required this.onChanged,
    required this.background,
    required this.foreground,
    this.activeHeight,
    this.source,
    this.compact = false,
  });

  final PreviewQuality quality;
  final ValueChanged<PreviewQuality>? onChanged;
  final Color background;
  final Color foreground;
  final int? activeHeight;
  final PreviewSize? source;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final automatic = quality == PreviewQuality.auto && activeHeight != null
        ? l10n.previewQualityAutoHeight(activeHeight!)
        : l10n.previewQualityAuto;
    final labels = {
      PreviewQuality.auto: automatic,
      PreviewQuality.performance: l10n.previewQualityPerformance,
      PreviewQuality.balanced: l10n.previewQualityBalanced,
      PreviewQuality.high: l10n.previewQualityHigh,
      PreviewQuality.ultra: l10n.previewQualityUltra,
      PreviewQuality.original: l10n.previewQualityOriginal,
    };
    final edge = quality.longEdge;
    final frame = source;
    final size = frame != null && edge != null
        ? previewSize(frame, edge)
        : null;
    final label = switch (quality) {
      PreviewQuality.auto => compact ? l10n.previewQualityAuto : automatic,
      PreviewQuality.original => l10n.previewQualityOriginal,
      _ =>
        size == null
            ? l10n.previewQualityEdge(edge!)
            : l10n.previewQualitySize(size.width, size.height),
    };
    final height = PreviewSpeedControl.heightFor(
      MediaQuery.textScalerOf(context),
    );
    final color = onChanged == null
        ? foreground.withValues(alpha: .45)
        : foreground;
    return PunkMenu<PreviewQuality>.choice(
      value: quality,
      title: l10n.previewQuality,
      tooltip: l10n.previewQuality,
      onSelected: onChanged,
      items: [
        for (final entry in labels.entries)
          PunkMenuItem(
            value: entry.key,
            label: switch (entry.key.longEdge) {
              final limit? => l10n.previewQualityLimit(entry.value, limit),
              null => entry.value,
            },
          ),
      ],
      triggerShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
      ),
      triggerColor: background,
      triggerBuilder: (context, selected, open, _) => Semantics(
        excludeSemantics: true,
        label: l10n.previewQuality,
        value: size == null ? selected?.label : '${selected?.label} · $label',
        child: Ink(
          height: height,
          color: open ? foreground.withValues(alpha: .24) : null,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
              RotatedBox(
                quarterTurns: open ? 2 : 0,
                child: PunkIcon(PunkGlyph.chevronDown, size: 14, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
