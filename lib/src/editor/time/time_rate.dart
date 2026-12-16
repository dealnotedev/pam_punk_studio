import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/units.dart';
import '../text/caption_controller.dart';
import 'time_edit.dart';

// Equal distances on both the graph and the slider double or halve the speed.
double _position(double speed) => (math.log(speed) / math.ln2 + 3) / 6;
double _speed(double position) =>
    (math.pow(2, position.clamp(0.0, 1.0) * 6 - 3) * 1000).round() / 1000;

class TimeRate extends StatelessWidget {
  const TimeRate({
    super.key,
    required this.controller,
    required this.value,
    required this.label,
    required this.onChanged,
  });
  final CaptionController controller;
  final double value;
  final String label;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    const stops = [.125, .25, .5, 1.0, 2.0, 4.0, 8.0];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(label, style: theme.textTheme.labelMedium),
            Text(
              formatRate(l10n, value),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.accentColor,
              ),
            ),
          ],
        ),
        Semantics(
          label: label,
          container: true,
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
              height: 26,
              child: Slider(
                value: _position(value).clamp(0.0, 1.0),
                divisions: 240,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onChangeStart: (_) => controller.beginGesture(),
                onChangeEnd: (_) => controller.endGesture(),
                onChanged: (position) {
                  if (controller.gestureActive) onChanged(_speed(position));
                },
                semanticFormatterCallback: (position) =>
                    formatRate(l10n, _speed(position)),
              ),
            ),
          ),
        ),
        TimeChoices(
          label: label,
          choices: [for (final rate in stops) formatRate(l10n, rate)],
          selected: stops.indexOf(value),
          onSelected: (index) => onChanged(stops[index]),
        ),
      ],
    );
  }
}

/// Presets for speeds, repeat counts, and freeze lengths.
class TimeChoices extends StatelessWidget {
  const TimeChoices({
    super.key,
    required this.label,
    required this.choices,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final List<String> choices;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context);
    final buttons = [
      for (final (index, text) in choices.indexed)
        Semantics(
          label: label,
          selected: index == selected,
          button: true,
          child: Material(
            color: index == selected
                ? theme.accentSubtle
                : theme.buttonColorSecondary,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
              side: BorderSide(
                color: index == selected ? theme.accentColor : theme.border,
                width: index == selected ? 1 : .5,
              ),
            ),
            child: InkWell(
              onTap: () => onSelected(index),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: index == selected
                        ? theme.accentColor
                        : theme.textColorPrimary,
                    fontWeight: index == selected
                        ? FontWeight.w800
                        : FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= scale.scale(286)
            ? choices.length
            : box.maxWidth >= scale.scale(124)
            ? 4
            : 3;
        return Column(
          spacing: 4,
          children: [
            for (var row = 0; row < choices.length; row += columns)
              Row(
                spacing: 4,
                children: [
                  for (
                    var i = row;
                    i < math.min(row + columns, choices.length);
                    i++
                  )
                    Expanded(
                      flex: math.max(6, choices[i].length + 3),
                      child: buttons[i],
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class RampGraph extends StatefulWidget {
  const RampGraph({
    super.key,
    required this.controller,
    required this.timing,
    required this.onChanged,
  });
  final CaptionController controller;
  final TimeEdit timing;
  final ValueChanged<TimeEdit> onChanged;

  @override
  State<RampGraph> createState() => _RampGraphState();
}

class _RampGraphState extends State<RampGraph> {
  static const _inset = 8.0;
  bool? _left;

  void _update(double y, double height) {
    if (!widget.controller.gestureActive) return;
    final rate = _speed(1 - (y - _inset) / (height - 2 * _inset));
    final edit = widget.timing;
    widget.onChanged(
      _left == true
          ? edit.copyWith(speed: rate)
          : edit.copyWith(endSpeed: rate),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final timing = widget.timing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(l10n.timeRamp, style: theme.textTheme.labelMedium),
            ),
            RippleIcon(
              tooltip: l10n.timeSwap,
              iconWidget: const PunkIcon(PunkGlyph.swap, size: 16),
              size: 16,
              padding: 6,
              background: theme.inputBackground,
              borderRadius: BorderRadius.circular(4),
              onTap: () => widget.onChanged(
                timing.copyWith(speed: timing.endSpeed, endSpeed: timing.speed),
              ),
            ),
          ],
        ),
        Container(
          height: math.max(82, MediaQuery.textScalerOf(context).scale(55)),
          decoration: BoxDecoration(
            color: theme.inputBackground,
            borderRadius: BorderRadius.circular(5),
          ),
          padding: const EdgeInsets.fromLTRB(6, 2, 2, 2),
          child: Row(
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final rate in [
                    TimeEdit.maxSpeed,
                    1.0,
                    TimeEdit.minSpeed,
                  ])
                    Text(
                      formatRate(l10n, rate),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.textColorSecondary,
                      ),
                    ),
                ],
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onVerticalDragStart: (event) {
                        _left = event.localPosition.dx < box.maxWidth / 2;
                        widget.controller.beginGesture();
                      },
                      onVerticalDragUpdate: (event) =>
                          _update(event.localPosition.dy, box.maxHeight),
                      onVerticalDragEnd: (_) => widget.controller.endGesture(),
                      onVerticalDragCancel: widget.controller.cancelGesture,
                      child: CustomPaint(
                        size: box.biggest,
                        painter: _Graph(
                          timing,
                          theme.accentColor,
                          theme.colorScheme.secondary,
                          _inset,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Graph extends CustomPainter {
  const _Graph(this.timing, this.tint, this.line, this.inset);
  final TimeEdit timing;
  final Color tint, line;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(inset);
    if (rect.isEmpty) return;
    Offset point(double t) => Offset(
      rect.left + rect.width * t,
      rect.bottom - rect.height * _position(timing.speedAt(t)),
    );
    final grid = Paint()..color = tint.withValues(alpha: .24);
    for (var i = 0; i <= 6; i++) {
      final y = rect.top + rect.height * i / 6;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), grid);
      final x = rect.left + rect.width * i / 6;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), grid);
    }
    canvas.drawLine(
      rect.centerLeft,
      rect.centerRight,
      Paint()..color = tint.withValues(alpha: .6),
    );
    final curve = Path()
      ..addPolygon([for (var i = 0; i <= 80; i++) point(i / 80)], false);
    final area = Path.from(curve)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..close();
    canvas.drawPath(area, Paint()..color = tint.withValues(alpha: .2));
    canvas.drawPath(
      curve,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    for (final edge in [point(0), point(1)]) {
      canvas.drawCircle(edge, 5, Paint()..color = tint);
      canvas.drawCircle(edge, 2, Paint()..color = line);
    }
  }

  @override
  bool shouldRepaint(_Graph old) =>
      timing != old.timing || tint != old.tint || line != old.line;
}
