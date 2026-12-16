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
    this.onScrubPosition,
    this.overlay = false,
  });

  static const hitHeight = 24.0;

  final Duration position;
  final Duration duration;
  final String label;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<bool>? onScrubChanged;

  /// Updates a nearby clock while dragging. A null value restores playback time.
  final ValueChanged<Duration?>? onScrubPosition;
  final bool overlay;

  @override
  State<PreviewSeekBar> createState() => _PreviewSeekBarState();
}

class _PreviewSeekBarState extends State<PreviewSeekBar> {
  // With default slider padding this radius also insets both ends of the track.
  static const _radius = 10.0;
  double? _dragValue;
  double? _hoverFraction;

  @override
  void dispose() {
    if (_dragValue != null) widget.onScrubChanged?.call(false);
    super.dispose();
  }

  void _drag(double value) {
    setState(() => _dragValue = value);
    widget.onScrubPosition?.call(Duration(microseconds: value.round()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.overlay ? Themes.dark : Theme.of(context);
    final accent = widget.overlay
        ? theme.buttonColorPrimary
        : theme.accentColor;
    final inactiveTrack = widget.overlay
        ? theme.textColorPrimary.withValues(alpha: .28)
        : accent.withValues(alpha: .30);
    final height = widget.overlay ? 5.0 : 2.0;
    final duration = widget.duration;
    final maximum = duration.inMicroseconds.toDouble();
    if (maximum <= 0) {
      return IgnorePointer(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widget.overlay ? _radius : 0,
          ),
          child: Center(
            child: SizedBox(
              width: double.infinity,
              height: height,
              child: ColoredBox(color: inactiveTrack),
            ),
          ),
        ),
      );
    }

    final l10n = context.l10n;
    final value = (_dragValue ?? widget.position.inMicroseconds.toDouble())
        .clamp(0.0, maximum);
    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: height,
        trackShape: const RectangularSliderTrackShape(),
        activeTrackColor: accent,
        inactiveTrackColor: inactiveTrack,
        thumbColor: accent,
        thumbShape: widget.overlay
            ? const _DiamondThumb()
            : const RoundSliderThumbShape(enabledThumbRadius: 4),
        overlayColor: accent.withValues(alpha: 0.23),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: _radius),
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: Slider(
        padding: widget.overlay ? null : EdgeInsets.zero,
        mouseCursor: widget.overlay ? SystemMouseCursors.resizeLeftRight : null,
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
          _drag(value);
          widget.onScrubChanged?.call(true);
        },
        onChanged: _drag,
        onChangeEnd: (value) {
          widget.onScrubChanged?.call(false);
          widget.onScrubPosition?.call(null);
          setState(() {
            _dragValue = null;
            _hoverFraction = null;
          });
          widget.onSeek(Duration(microseconds: value.round()));
        },
      ),
    );
    if (!widget.overlay) return slider;

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 2 * _radius;
        final rtl = Directionality.of(context) == TextDirection.rtl;
        void hover(PointerEvent event) {
          if (width <= 0) return;
          final x = (event.localPosition.dx - _radius) / width;
          setState(() => _hoverFraction = (rtl ? 1 - x : x).clamp(0.0, 1.0));
        }

        final fraction = _dragValue == null ? _hoverFraction : value / maximum;
        return MouseRegion(
          onEnter: hover,
          onHover: hover,
          onExit: (_) => setState(() => _hoverFraction = null),
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              Semantics(container: true, label: widget.label, child: slider),
              if (fraction != null)
                _hint(
                  context,
                  box,
                  _radius + fraction * width,
                  duration * fraction,
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _hint(
    BuildContext context,
    BoxConstraints box,
    double center,
    Duration at,
  ) {
    final theme = Themes.dark;
    final label = timecode(at);
    final width =
        (MediaQuery.textScalerOf(context).scale(label.length * 7.6) + 16).clamp(
          0.0,
          box.maxWidth,
        );
    return PositionedDirectional(
      start: (center - width / 2).clamp(0.0, box.maxWidth - width),
      width: width,
      bottom: box.maxHeight / 2 + 30,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: ShapeDecoration(
            color: theme.surfacePrimary,
            shape: BeveledRectangleBorder(
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(6),
                bottomLeft: Radius.circular(6),
              ),
              side: BorderSide(
                color: theme.textColorSecondary.withValues(alpha: .55),
              ),
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 12,
                height: 1.15,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DiamondThumb extends SliderComponentShape {
  const _DiamondThumb();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size.square(16);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final extent = 7 + activationAnimation.value;
    final rect = Rect.fromCircle(center: center, radius: extent);
    final path = Path()
      ..addPolygon([
        rect.topCenter,
        rect.centerRight,
        rect.bottomCenter,
        rect.centerLeft,
      ], true);
    context.canvas
      ..drawPath(
        path,
        Paint()
          ..color = Themes.dark.surfacePrimary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      )
      ..drawPath(path, Paint()..color = sliderTheme.thumbColor!)
      ..drawCircle(
        center,
        1.6,
        Paint()..color = Themes.dark.buttonTextColorPrimary,
      );
  }
}
