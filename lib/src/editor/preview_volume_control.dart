import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../app/ui/ripple_icon.dart';

class PreviewVolumeControl extends StatelessWidget {
  const PreviewVolumeControl({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onToggleMute,
    required this.background,
    required this.foreground,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final VoidCallback? onToggleMute;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final muted = value == 0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RippleIcon(
            size: 16,
            padding: 6,
            borderRadius: BorderRadius.circular(6),
            hoverColor: foreground.withValues(alpha: 0.16),
            tooltip: muted ? l10n.unmutePreview : l10n.mutePreview,
            onTap: onToggleMute,
            iconWidget: Icon(
              muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              color: foreground,
              size: 16,
            ),
          ),
          SizedBox(
            width: 86,
            height: 28,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                activeTrackColor: foreground,
                inactiveTrackColor: foreground.withValues(alpha: 0.34),
                thumbColor: foreground,
                overlayColor: foreground.withValues(alpha: 0.16),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                tickMarkShape: SliderTickMarkShape.noTickMark,
              ),
              child: Semantics(
                label: l10n.previewVolume,
                child: Slider(
                  padding: const EdgeInsetsDirectional.only(start: 6, end: 12),
                  value: value,
                  max: 100,
                  divisions: 100,
                  label: l10n.previewVolumePercent(value.round()),
                  semanticFormatterCallback: (value) =>
                      l10n.previewVolumePercent(value.round()),
                  onChanged: onChanged,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
