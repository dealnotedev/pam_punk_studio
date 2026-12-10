import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import 'themes.dart';
import 'timecode.dart';

class PreviewSeekBar extends StatefulWidget {
  const PreviewSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.label,
    required this.onSeek,
    this.onScrubChanged,
  });

  static const hitHeight = 24.0;

  final Duration position;
  final Duration duration;
  final String label;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<bool>? onScrubChanged;

  @override
  State<PreviewSeekBar> createState() => _PreviewSeekBarState();
}

class _PreviewSeekBarState extends State<PreviewSeekBar> {
  double? _dragValue;

  @override
  void dispose() {
    if (_dragValue != null) widget.onScrubChanged?.call(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).accentColor;
    final inactiveTrack = accent.withValues(alpha: 0.30);
    final duration = widget.duration;
    final maximum = duration.inMicroseconds.toDouble();
    if (maximum <= 0) {
      return IgnorePointer(
        child: Center(
          child: SizedBox(
            width: double.infinity,
            height: 2,
            child: ColoredBox(color: inactiveTrack),
          ),
        ),
      );
    }

    final l10n = context.l10n;
    final value = (_dragValue ?? widget.position.inMicroseconds.toDouble())
        .clamp(0.0, maximum);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 2,
        trackShape: const RectangularSliderTrackShape(),
        activeTrackColor: accent,
        inactiveTrackColor: inactiveTrack,
        thumbColor: accent,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
        overlayColor: accent.withValues(alpha: 0.23),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: Slider(
        padding: EdgeInsets.zero,
        value: value,
        max: maximum,
        label: widget.label,
        semanticFormatterCallback: (value) => l10n.playbackPosition(
          timecode(
            Duration(microseconds: value.round()),
            showMilliseconds: false,
          ),
          timecode(duration, showMilliseconds: false),
        ),
        onChangeStart: (value) {
          _dragValue = value;
          widget.onScrubChanged?.call(true);
        },
        onChanged: (value) => setState(() => _dragValue = value),
        onChangeEnd: (value) {
          widget.onScrubChanged?.call(false);
          setState(() => _dragValue = null);
          widget.onSeek(Duration(microseconds: value.round()));
        },
      ),
    );
  }
}
