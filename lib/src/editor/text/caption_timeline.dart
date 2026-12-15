import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/menu.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/timecode.dart';
import '../clip_timeline.dart';
import '../timeline_position.dart';
import '../timeline_timecodes.dart';
import 'caption.dart';
import 'caption_controller.dart';

// Keep a full source frame where possible, including clips shorter than one.
Duration _minimum(Caption layer, double? frameRate) {
  final frame = stepTimelineFrame(Duration.zero, frameRate, 1);
  final span = layer.end - layer.start;
  return frame > span ? span : frame;
}

// The end timestamp itself is exclusive. Preview the last frame inside it.
Duration _previewTime(Caption layer, bool start, double? frameRate) {
  if (start) return layer.start;
  final last = stepTimelineFrame(layer.end, frameRate, -1);
  return last < layer.start ? layer.start : last;
}

({String start, String end, String move, String hint}) _labels(
  BuildContext context,
  Caption layer,
) {
  final l10n = context.l10n;
  if (layer.isEffect) {
    return (
      start: l10n.effectTimingStart,
      end: l10n.effectTimingEnd,
      move: l10n.effectTimingMove,
      hint: l10n.effectTimingHint,
    );
  }
  if (layer.isSticker) {
    return (
      start: l10n.stickerTimingStart,
      end: l10n.stickerTimingEnd,
      move: l10n.stickerTimingMove,
      hint: l10n.stickerTimingHint,
    );
  }
  return (
    start: l10n.captionTimingStart,
    end: l10n.captionTimingEnd,
    move: l10n.captionTimingMove,
    hint: l10n.captionTimingHint,
  );
}

/// Exact source timestamps for the selected layer in the drawer.
class CaptionTimes extends StatelessWidget {
  const CaptionTimes({
    super.key,
    required this.controller,
    required this.layer,
    this.onSeek,
  });

  final CaptionController controller;
  final Caption layer;
  final ValueChanged<Duration>? onSeek;

  @override
  Widget build(BuildContext context) {
    final labels = _labels(context, layer);
    final min = _minimum(layer, controller.frameRate);
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final half = (width - 8) / 2;
        final stack =
            half < (controller.duration.inHours > 0 ? 130 : 110) * scale;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final start in [true, false])
              SizedBox(
                width: stack ? width : half,
                child: TimecodeField(
                  key: ValueKey((layer.id, start)),
                  enabled: controller.ready,
                  label: start ? labels.start : labels.end,
                  value: start ? layer.start : layer.end,
                  bounds: start
                      ? (min: Duration.zero, max: layer.end - min)
                      : (min: layer.start + min, max: controller.duration),
                  onChanged: (time) {
                    final current = controller.selected;
                    if (current == null || current.id != layer.id) return;
                    final next = start
                        ? current.copyWith(start: time)
                        : current.copyWith(end: time);
                    controller.update(next);
                    onSeek?.call(
                      _previewTime(next, start, controller.frameRate),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

enum _Part { start, span, end }

/// A second track sharing the filmstrip's source-time scale.
class CaptionTimeline extends StatefulWidget {
  const CaptionTimeline({
    super.key,
    required this.controller,
    required this.duration,
    required this.position,
    required this.frameRate,
    required this.enabled,
    required this.onSeek,
    this.onSelect,
  });

  final CaptionController controller;
  final Duration duration;
  final Duration position;
  final double? frameRate;
  final bool enabled;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Caption>? onSelect;

  @override
  State<CaptionTimeline> createState() => _CaptionTimelineState();
}

class _CaptionTimelineState extends State<CaptionTimeline> {
  _Part? _focus;
  ({int pointer, _Part part, Caption layer, double x})? _drag;
  bool _moved = false;

  Caption _adjust(Caption layer, _Part part, Duration delta) {
    final min = _minimum(layer, widget.frameRate);
    final span = layer.end - layer.start;
    switch (part) {
      case _Part.start:
        return layer.copyWith(
          start: clampTimelinePosition(
            layer.start + delta,
            Duration.zero,
            layer.end - min,
          ),
        );
      case _Part.end:
        return layer.copyWith(
          end: clampTimelinePosition(
            layer.end + delta,
            layer.start + min,
            widget.duration,
          ),
        );
      case _Part.span:
        final start = clampTimelinePosition(
          layer.start + delta,
          Duration.zero,
          widget.duration - span,
        );
        return layer.copyWith(start: start, end: start + span);
    }
  }

  void _seek(Caption layer, _Part part) =>
      widget.onSeek(_previewTime(layer, part != _Part.end, widget.frameRate));

  void _cancel() {
    final drag = _drag;
    _drag = null;
    if (drag == null || widget.controller.selected?.id != drag.layer.id) return;
    widget.controller.cancelGesture();
    if (widget.enabled) _seek(drag.layer, drag.part);
  }

  void _move(PointerEvent event, double trackWidth) {
    final drag = _drag;
    if (drag == null || event.pointer != drag.pointer) return;
    final current = widget.controller.selected;
    if (!widget.enabled || current?.id != drag.layer.id) {
      _cancel();
      return;
    }
    final dx = event.position.dx - drag.x;
    // On long videos even a one-pixel wobble can mean multiple seconds.
    if (!_moved && dx.abs() < 3) return;
    final fraction = dx / trackWidth;
    final next = _adjust(
      drag.layer,
      drag.part,
      Duration(
        microseconds: (fraction * widget.duration.inMicroseconds).round(),
      ),
    );
    if (current == next) return;
    _moved = true;
    widget.controller.update(next);
    _seek(next, drag.part);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final layer = widget.controller.selected;
      final effects = widget.controller.layers
          .where((item) => item.isEffect && item.id != layer?.id)
          .toList();
      if (layer == null && effects.isEmpty ||
          widget.duration <= Duration.zero) {
        return const SizedBox.shrink();
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          const inset = ClipTimeline.trackInset;
          final width = math.max(1.0, constraints.maxWidth - 2 * inset);
          double x(Duration t) =>
              inset +
              width *
                  (t.inMicroseconds / widget.duration.inMicroseconds).clamp(
                    0.0,
                    1.0,
                  );
          return Stack(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (layer != null) _track(layer, x, width),
                  if (effects.isNotEmpty) _markers(effects, x, width),
                ],
              ),
              Positioned(
                left: x(widget.position) - 1,
                width: 2,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: ColoredBox(color: Theme.of(context).textColorPrimary),
                ),
              ),
            ],
          );
        },
      );
    },
  );

  Widget _track(Caption layer, double Function(Duration) x, double width) {
    const inset = ClipTimeline.trackInset;
    final left = x(layer.start);
    final right = x(layer.end);
    final theme = Theme.of(context);
    final accent = !widget.enabled || layer.bypassed
        ? theme.textColorDisabled
        : layer.isEffect
        ? theme.positiveColor
        : theme.accentColor;
    // Keep a grabbable center between the handles on hour-long recordings.
    final body = math.min(width, math.max(8.0, right - left));
    final start = ((left + right - body) / 2).clamp(
      inset,
      inset + (width - body),
    );
    final end = start + body;
    final grip = math.min(5.0, (body - 8).clamp(0.0, width) / 2);
    return SizedBox(
      height: 30,
      child: Stack(
        children: [
          Positioned(
            left: inset,
            right: inset,
            top: 3,
            bottom: 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.inputBackground,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: theme.border),
              ),
            ),
          ),
          _control(
            layer,
            _Part.start,
            start - inset,
            inset + grip,
            width,
            accent,
          ),
          _control(
            layer,
            _Part.span,
            start + grip,
            body - 2 * grip,
            width,
            accent,
          ),
          _control(layer, _Part.end, end - grip, inset + grip, width, accent),
        ],
      ),
    );
  }

  void _selectEffect(Caption layer) {
    if (!widget.enabled || _drag != null) return;
    if (widget.onSelect case final select?) {
      select(layer);
    } else {
      widget.controller.select(layer.id);
      widget.onSeek(layer.start);
    }
  }

  // Group overlapping targets in a menu so even coincident flashes can be
  // reached. Expand tiny hit areas without changing their source timestamps.
  Widget _markers(
    List<Caption> effects,
    double Function(Duration) x,
    double width,
  ) {
    const inset = ClipTimeline.trackInset;
    effects.sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    final markers = <Widget>[];
    final group = <Caption>[];
    var left = inset;
    var right = inset;
    void finish() {
      if (group.isEmpty) return;
      markers.add(
        Positioned(
          left: left,
          width: right - left,
          top: 1,
          bottom: 1,
          child: _marker(List.of(group), right - left),
        ),
      );
      group.clear();
    }

    for (final effect in effects) {
      final start = x(effect.start);
      final end = x(effect.end);
      final size = math.min(width, math.max(16.0, end - start));
      final edge = ((start + end - size) / 2).clamp(
        inset,
        inset + (width - size),
      );
      if (edge >= right) finish();
      left = group.isEmpty ? edge : math.min(left, edge);
      group.add(effect);
      right = math.max(right, edge + size);
    }
    finish();
    return SizedBox(height: 20, child: Stack(children: markers));
  }

  Widget _marker(List<Caption> group, double width) {
    final theme = Theme.of(context);
    final muted = group.every((l) => l.bypassed);
    final color = widget.enabled && !muted
        ? theme.positiveColor
        : theme.textColorDisabled;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: color),
    );
    final fill = color.withValues(alpha: .15);
    final first = group.first;
    final name = first.effect!.label;
    final text = group.length == 1 ? name : '${group.length} · $name';
    final body = Center(
      child: width < 24 && group.length == 1
          ? null
          : ExcludeSemantics(
              child: Text(
                width < 40 && group.length > 1 ? '${group.length}' : text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  decoration: muted ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
    );
    String describe(Caption layer) =>
        '${layer.effect!.label} · ${timecode(layer.start)} – ${timecode(layer.end)}';
    if (group.length == 1) {
      return Semantics(
        label: describe(first),
        enabled: widget.enabled,
        button: true,
        child: Tooltip(
          message: describe(first),
          excludeFromSemantics: true,
          child: Material(
            shape: shape,
            color: fill,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.enabled ? () => _selectEffect(first) : null,
              child: body,
            ),
          ),
        ),
      );
    }
    return PunkMenu<Caption>(
      tooltip: '${context.l10n.effectChoose} · ${group.length}',
      triggerShape: shape,
      triggerColor: fill,
      triggerBuilder: (_, _, _, _) => body,
      onSelected: widget.enabled ? _selectEffect : null,
      items: [
        for (final (index, layer) in group.indexed)
          PunkMenuItem(value: layer, label: '${index + 1}. ${describe(layer)}'),
      ],
    );
  }

  Widget _control(
    Caption layer,
    _Part part,
    double left,
    double width,
    double trackWidth,
    Color accent,
  ) {
    final l10n = context.l10n;
    final labels = _labels(context, layer);
    final enabled = widget.enabled;
    final span = part == _Part.span;
    final label = switch (part) {
      _Part.start => labels.start,
      _Part.end => labels.end,
      _Part.span => labels.move,
    };
    final position = part == _Part.end ? layer.end : layer.start;
    Caption step(int direction) {
      final target = stepTimelineFrame(position, widget.frameRate, direction);
      return _adjust(layer, part, target - position);
    }

    final increased = step(1);
    final decreased = step(-1);
    void apply(Caption next) {
      widget.controller.update(next, coalesceKey: part);
      _seek(next, part);
    }

    String value(Caption layer) => span
        ? l10n.timelineSelectionLabel(
            timecode(layer.start),
            timecode(layer.end),
          )
        : timecode(part == _Part.end ? layer.end : layer.start);

    return Positioned(
      left: left,
      width: width,
      top: 0,
      bottom: 0,
      child: Focus(
        canRequestFocus: enabled,
        includeSemantics: false,
        onFocusChange: (focused) {
          if (focused || _focus == part) {
            setState(() => _focus = focused ? part : null);
          }
        },
        onKeyEvent: (_, event) {
          if (!enabled || event is KeyUpEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.escape && _drag != null) {
            _cancel();
            return KeyEventResult.handled;
          }
          final direction = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowLeft => -1,
            LogicalKeyboardKey.arrowRight => 1,
            _ => 0,
          };
          if (direction == 0 || _drag != null) return KeyEventResult.ignored;
          apply(direction > 0 ? increased : decreased);
          return KeyEventResult.handled;
        },
        child: Builder(
          builder: (context) {
            final requestFocus = Focus.of(
              context,
              createDependency: false,
            ).requestFocus;
            return Semantics(
              container: true,
              slider: true,
              focusable: enabled,
              enabled: enabled,
              focused: _focus == part,
              onFocus: enabled ? requestFocus : null,
              label: label,
              value: value(layer),
              hint: labels.hint,
              increasedValue: increased == layer ? null : value(increased),
              decreasedValue: decreased == layer ? null : value(decreased),
              onIncrease: enabled && increased != layer
                  ? () => apply(increased)
                  : null,
              onDecrease: enabled && decreased != layer
                  ? () => apply(decreased)
                  : null,
              child: MouseRegion(
                cursor: !enabled
                    ? MouseCursor.defer
                    : span
                    ? SystemMouseCursors.move
                    : SystemMouseCursors.resizeLeftRight,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    if (!enabled || event.buttons != 1 || _drag != null) return;
                    requestFocus();
                    _moved = false;
                    _drag = (
                      pointer: event.pointer,
                      part: part,
                      layer: layer,
                      x: event.position.dx,
                    );
                    widget.controller.beginGesture();
                  },
                  onPointerMove: (event) => _move(event, trackWidth),
                  onPointerCancel: (event) {
                    if (_drag?.pointer == event.pointer) _cancel();
                  },
                  onPointerUp: (event) {
                    if (_drag?.pointer != event.pointer) return;
                    _move(event, trackWidth);
                    if (_drag == null) return;
                    _drag = null;
                    widget.controller.endGesture();
                    if (!_moved) _seek(layer, part);
                  },
                  child: Tooltip(
                    message: '$label · ${value(layer)}',
                    excludeFromSemantics: true,
                    child: _bar(layer, part, width, accent),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _bar(Caption layer, _Part part, double width, Color accent) {
    final theme = Theme.of(context);
    final span = part == _Part.span;
    const radius = Radius.circular(4);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: span ? accent.withValues(alpha: .25) : accent,
        borderRadius: BorderRadius.horizontal(
          left: part == _Part.start ? radius : Radius.zero,
          right: part == _Part.end ? radius : Radius.zero,
        ),
        border: Border.all(
          color: _focus == part ? theme.textColorPrimary : accent,
        ),
      ),
      child: span
          ? width > 22
                ? ExcludeSemantics(
                    child: Text(
                      layer.effect?.label ?? layer.text.replaceAll('\n', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                        color: theme.textColorPrimary,
                        decoration: layer.bypassed
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  )
                : null
          : Container(width: 2, height: 12, color: theme.colorScheme.onPrimary),
    );
  }
}
