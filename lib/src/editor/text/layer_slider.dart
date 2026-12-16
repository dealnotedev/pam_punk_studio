import 'package:material_ui/material_ui.dart';

import '../../app/ui/themes.dart';
import 'caption_controller.dart';

/// A single slider drag produces one entry in the layer edit history.
class LayerSlider extends StatelessWidget {
  const LayerSlider({
    super.key,
    required this.controller,
    required this.label,
    required this.value,
    required this.onChanged,
    this.focusNode,
    this.min = 0,
    this.max = 100,
    this.suffix = '',
  });

  final CaptionController controller;
  final String label;
  final double value;
  final double min;
  final double max;
  final String suffix;
  final ValueChanged<double> onChanged;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String format(double n) => '${n.round()}$suffix';
    final title = Text(label, style: theme.textTheme.labelMedium);
    final valueStyle = theme.textTheme.labelMedium?.copyWith(
      color: theme.accentColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final number = Text(
      format(value),
      textAlign: TextAlign.end,
      style: valueStyle,
    );
    final track = Semantics(
      container: true,
      label: label,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 3,
          activeTrackColor: theme.accentColor,
          inactiveTrackColor: theme.accentColor.withValues(alpha: .18),
          thumbColor: theme.accentColor,
          overlayColor: theme.accentColor.withValues(alpha: .16),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
          tickMarkShape: SliderTickMarkShape.noTickMark,
        ),
        child: SizedBox(
          height: 28,
          child: Slider(
            focusNode: focusNode,
            min: min,
            max: max,
            divisions: (max - min).round(),
            value: value.clamp(min, max),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            semanticFormatterCallback: format,
            onChangeStart: (_) => controller.beginGesture(),
            onChangeEnd: (_) => controller.endGesture(),
            onChanged: (v) {
              // Escape can end the edit while the pointer is still down.
              if (controller.gestureActive) onChanged(v.roundToDouble());
            },
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context);
        final titleWidth = scale.scale(76);
        // Reserve space for both signed endpoints. The track stays in place
        // while the displayed value changes its number of digits.
        final valueWidth = TextPainter.computeWidth(
          text: TextSpan(
            text: '${format(min)}\n${format(max)}',
            style: valueStyle,
          ),
          textDirection: Directionality.of(context),
          textScaler: scale,
        ).ceilToDouble();
        if (constraints.maxWidth < scale.scale(245) ||
            constraints.maxWidth < titleWidth + valueWidth + 100) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [title, number],
              ),
              track,
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: titleWidth, child: title),
            Expanded(child: track),
            SizedBox(width: valueWidth, child: number),
          ],
        );
      },
    );
  }
}
