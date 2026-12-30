import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import 'ripple_icon.dart';
import 'themes.dart';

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
    this.inline = false,
  });

  /// The wider transport under the picture uses the workspace palette.
  final bool inline;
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
    final theme = inline ? Theme.of(context) : Themes.dark;
    final size = inline ? 21.0 : 16.0;
    final accent = inline ? theme.accentColor : foreground;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RippleIcon(
            size: size,
            padding: 6,
            borderRadius: BorderRadius.circular(10),
            hoverColor: foreground.withValues(alpha: 0.16),
            onTap: onToggleMute,
            iconWidget: PunkIcon(
              muted ? PunkGlyph.volumeOff : PunkGlyph.volumeOn,
              color: foreground,
              size: size,
              semanticLabel: muteLabel,
            ),
          ),
          SizedBox(
            width: inline ? 116 : 86,
            height: inline ? 34 : 28,
            child: SliderTheme(
              data: theme.sliderTheme.copyWith(
                trackHeight: inline ? 7 : 5,
                activeTrackColor: accent,
                inactiveTrackColor: inline
                    ? theme.inputBackground
                    : foreground.withValues(alpha: .34),
                overlayColor: accent.withValues(alpha: 0.16),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                tickMarkShape: SliderTickMarkShape.noTickMark,
              ),
              child: Semantics(
                container: true,
                label: l10n.previewVolume,
                child: Slider(
                  padding: EdgeInsetsDirectional.only(
                    start: inline ? 9 : 7,
                    end: 12,
                  ),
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
