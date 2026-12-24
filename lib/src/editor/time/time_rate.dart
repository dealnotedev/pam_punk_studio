import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/units.dart';
import '../../export/export_toggle.dart';
import '../../media/speed_curve.dart';
import '../text/caption_controller.dart';
import 'time_edit.dart';
import 'time_rate_scale.dart';

const _trackPadding = EdgeInsets.symmetric(horizontal: 10);

class TimeRate extends StatefulWidget {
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
  State<TimeRate> createState() => _TimeRateState();
}

class _TimeRateState extends State<TimeRate> {
  final _pointers = <int>{};

  @override
  Widget build(BuildContext context) {
    final TimeRate(:controller, :label, :value, :onChanged) = widget;
    final theme = Theme.of(context);
    final l10n = context.l10n;
    const presets = TimeRateScale.presets;
    final position = TimeRateScale.position(value).clamp(0.0, 1.0);
    // Keyboard and screen reader actions advance exactly one stop.
    double step(double target) => target == position
        ? value
        : TimeRateScale.step(value, increase: target > position);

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
            child: Listener(
              onPointerDown: (event) => _pointers.add(event.pointer),
              onPointerCancel: (event) => _pointers.remove(event.pointer),
              // A tap may resolve at the end of the pointer-up event.
              onPointerUp: (event) =>
                  scheduleMicrotask(() => _pointers.remove(event.pointer)),
              child: CustomPaint(
                painter: _RateTicks(
                  theme.accentColor,
                  Directionality.of(context),
                ),
                child: SizedBox(
                  height: 26,
                  child: Slider(
                    value: position,
                    padding: _trackPadding,
                    onChangeStart: (_) => controller.beginGesture(),
                    onChangeEnd: (_) => controller.endGesture(),
                    onChanged: (target) {
                      if (!controller.gestureActive) return;
                      onChanged(
                        _pointers.isNotEmpty
                            ? TimeRateScale.nearest(target)
                            : step(target),
                      );
                    },
                    semanticFormatterCallback: (target) =>
                        formatRate(l10n, step(target)),
                  ),
                ),
              ),
            ),
          ),
        ),
        TimeChoices(
          label: label,
          choices: [for (final rate in presets) formatRate(l10n, rate)],
          selected: presets.indexOf(value),
          onSelected: (index) => onChanged(presets[index]),
        ),
      ],
    );
  }
}

class _RateTicks extends CustomPainter {
  const _RateTicks(this.color, this.direction);
  final Color color;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    final track = _trackPadding.deflateRect(Offset.zero & size);
    if (track.isEmpty) return;
    final paint = Paint()..strokeCap = StrokeCap.round;
    const minGap = 5.0;
    final presetGap = track.width / (TimeRateScale.presets.length - 1);
    var nextPreset = 0.0;
    var last = -minGap;
    for (final (i, rate) in TimeRateScale.stops.indexed) {
      final dx = track.width * TimeRateScale.positions[i];
      final major = TimeRateScale.presets.contains(rate);
      if (major) {
        nextPreset = dx + presetGap;
      } else if (dx - last < minGap || nextPreset - dx < minGap) {
        continue;
      }
      last = dx;
      final x = direction == TextDirection.ltr
          ? track.left + dx
          : track.right - dx;
      final (halfHeight, width, opacity) = switch (rate) {
        1 => (8.0, 2.0, 1.0),
        _ when major => (5.75, 1.5, .65),
        _ => (4.0, 1.0, .42),
      };
      paint
        ..strokeWidth = width
        ..color = color.withValues(alpha: opacity);
      canvas.drawLine(
        Offset(x, track.center.dy - halfHeight),
        Offset(x, track.center.dy + halfHeight),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_RateTicks old) =>
      color != old.color || direction != old.direction;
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

class TimeCurvePicker extends StatelessWidget {
  const TimeCurvePicker({
    super.key,
    required this.timing,
    required this.onChanged,
  });
  final TimeEdit timing;
  final ValueChanged<TimeEdit> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (timing.kind == TimeKind.slowMotion) {
      return _picker(
        context,
        selected: timing.slowCurve,
        onSelected: (curve) => onChanged(timing.copyWith(slowCurve: curve)),
        choices: {
          SlowMotionCurve.constant: (
            label: l10n.timeCurveConstant,
            hint: l10n.timeSlowConstantHint,
            icon: PunkGlyph.curveSlowConstant,
          ),
          SlowMotionCurve.easeIn: (
            label: l10n.timeCurveEaseIn,
            hint: l10n.timeSlowInHint,
            icon: PunkGlyph.curveSlowIn,
          ),
          SlowMotionCurve.easeOut: (
            label: l10n.timeCurveEaseOut,
            hint: l10n.timeSlowOutHint,
            icon: PunkGlyph.curveSlowOut,
          ),
          SlowMotionCurve.easeInOut: (
            label: l10n.timeCurveEaseInOut,
            hint: l10n.timeSlowInOutHint,
            icon: PunkGlyph.curveSlowInOut,
          ),
        },
      );
    }
    return _picker(
      context,
      selected: timing.curve,
      onSelected: (curve) => onChanged(timing.copyWith(curve: curve)),
      onSwap: () => onChanged(
        timing.copyWith(speed: timing.endSpeed, endSpeed: timing.speed),
      ),
      choices: {
        SpeedCurve.linear: (
          label: l10n.timeCurveLinear,
          hint: l10n.timeCurveLinearHint,
          icon: PunkGlyph.curveLinear,
        ),
        SpeedCurve.easeIn: (
          label: l10n.timeCurveEaseIn,
          hint: l10n.timeCurveEaseInHint,
          icon: PunkGlyph.curveEaseIn,
        ),
        SpeedCurve.easeOut: (
          label: l10n.timeCurveEaseOut,
          hint: l10n.timeCurveEaseOutHint,
          icon: PunkGlyph.curveEaseOut,
        ),
        SpeedCurve.easeInOut: (
          label: l10n.timeCurveEaseInOut,
          hint: l10n.timeCurveEaseInOutHint,
          icon: PunkGlyph.curveEaseInOut,
        ),
      },
    );
  }

  Widget _picker<T extends Enum>(
    BuildContext context, {
    required T selected,
    required ValueChanged<T> onSelected,
    required Map<T, ({String label, String hint, PunkGlyph icon})> choices,
    VoidCallback? onSwap,
  }) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(286);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      Text(l10n.timeRamp, style: theme.textTheme.labelMedium),
                      if (compact)
                        Text(
                          choices[selected]!.label,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.accentColor,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                    ],
                  ),
                ),
                if (onSwap != null)
                  RippleIcon(
                    tooltip: l10n.timeSwap,
                    iconWidget: const PunkIcon(PunkGlyph.swap, size: 16),
                    size: 16,
                    padding: 6,
                    background: theme.inputBackground,
                    borderRadius: BorderRadius.circular(4),
                    onTap: onSwap,
                  ),
              ],
            ),
            ExportToggle(
              label: l10n.timeRamp,
              options: [
                for (final MapEntry(key: curve, value: option)
                    in choices.entries)
                  ExportToggleOption(
                    icon: option.icon,
                    iconAboveLabel: true,
                    dense: true,
                    compact: compact,
                    label: option.label,
                    tooltip: compact
                        ? '${option.label}\n${option.hint}'
                        : option.hint,
                    selected: curve == selected,
                    onTap: () => onSelected(curve),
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
    final rate = TimeRateScale.nearest(
      1 - (y - _inset) / (height - 2 * _inset),
    );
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
        TimeCurvePicker(timing: timing, onChanged: widget.onChanged),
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
      rect.bottom - rect.height * TimeRateScale.position(timing.speedAt(t)),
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
