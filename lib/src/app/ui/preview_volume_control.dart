import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import 'ripple_icon.dart';

class PreviewVolumeControl extends StatelessWidget {
  const PreviewVolumeControl({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onToggleMute,
    required this.background,
    required this.foreground,
    this.onChangeStart,
    this.onChangeEnd,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final VoidCallback? onToggleMute;
  final Color background;
  final Color foreground;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final muted = value == 0;
    final muteLabel = muted ? l10n.unmutePreview : l10n.mutePreview;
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
            onTap: onToggleMute,
            iconWidget: PunkIcon(
              muted ? PunkGlyph.volumeOff : PunkGlyph.volumeOn,
              color: foreground,
              size: 16,
              semanticLabel: muteLabel,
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
                container: true,
                label: l10n.previewVolume,
                child: Slider(
                  padding: const EdgeInsetsDirectional.only(start: 6, end: 12),
                  value: value,
                  max: 100,
                  divisions: 100,
                  semanticFormatterCallback: (value) =>
                      l10n.previewVolumePercent(value.round()),
                  onChanged: onChanged,
                  onChangeStart: onChangeStart,
                  onChangeEnd: onChangeEnd,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
