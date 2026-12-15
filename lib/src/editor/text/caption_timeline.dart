import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/menu.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/timecode.dart';
import '../clip_timeline.dart';
import '../timeline_position.dart';
import '../timeline_timecodes.dart';
import 'caption.dart';
import 'caption_controller.dart';

// Video edges keep one frame where possible. Sound edits are independent of
// video frame rate and may be shorter than one frame.
({Duration min, Duration max}) _bounds(
  Caption layer,
  bool start,
  Duration duration,
  double? frameRate,
  CaptionController controller,
) {
  final step = layer.isSound
      ? const Duration(milliseconds: 1)
      : stepTimelineFrame(Duration.zero, frameRate, 1);
  final span = layer.end - layer.start;
  final minimum = step > span ? span : step;
  var earliest = Duration.zero;
  var latest = duration;
  if (layer.isTime) {
    final gap = controller.timeBounds(layer);
    earliest = gap.min;
    latest = gap.max;
  } else if (layer.isSound) {
    final origin = layer.start - layer.soundOffset;
    if (origin > earliest) earliest = origin;
    if (layer.soundDuration < duration - origin) {
      latest = origin + layer.soundDuration;
    }
  }
  return start
      ? (min: earliest, max: layer.end - minimum)
      : (min: layer.start + minimum, max: latest);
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
  if (layer.isTime) {
    return (
      start: l10n.timeTimingStart,
      end: l10n.timeTimingEnd,
      move: l10n.timeTimingMove,
      hint: l10n.timeTimingHint,
    );
  }
  if (layer.isSound) {
    return (
      start: l10n.soundTimingStart,
      end: l10n.soundTimingEnd,
      move: l10n.soundTimingMove,
      hint: l10n.soundTimingHint,
    );
  }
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
                  bounds: _bounds(
                    layer,
                    start,
                    controller.duration,
                    controller.frameRate,
                    controller,
                  ),
                  onChanged: (time) {
                    final current = controller.selected;
                    if (current == null || current.id != layer.id) return;
                    final next = start
                        ? current.trimTo(time, current.end)
                        : current.trimTo(current.start, time);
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
    this.soundPeaks,
  });

  final CaptionController controller;
  final Duration duration;
  final Duration position;
  final double? frameRate;
  final bool enabled;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Caption>? onSelect;
  final List<double>? Function(String soundId)? soundPeaks;

  @override
  State<CaptionTimeline> createState() => _CaptionTimelineState();
}

class _CaptionTimelineState extends State<CaptionTimeline> {
  _Part? _focus;
  ({int pointer, _Part part, Caption layer, double x})? _drag;
  bool _moved = false;

  Caption _adjust(Caption layer, _Part part, Duration delta) {
    final span = layer.end - layer.start;
    if (part == _Part.span) {
      final gap = layer.isTime
          ? widget.controller.timeBounds(layer)
          : (min: Duration.zero, max: widget.duration);
      final start = clampTimelinePosition(
        layer.start + delta,
        gap.min,
        gap.max - span,
      );
      return layer.copyWith(start: start, end: start + span);
    }
    final start = part == _Part.start;
    final bounds = _bounds(
      layer,
      start,
      widget.duration,
      widget.frameRate,
      widget.controller,
    );
    final edge = clampTimelinePosition(
      (start ? layer.start : layer.end) + delta,
      bounds.min,
      bounds.max,
    );
    return start
        ? layer.trimTo(edge, layer.end)
        : layer.trimTo(layer.start, edge);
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
      final times = widget.controller.layers
          .where((item) => item.isTime && item.id != layer?.id)
          .toList();
      final effects = widget.controller.layers
          .where((item) => item.isEffect && item.id != layer?.id)
          .toList();
      final sounds = widget.controller.layers
          .where((item) => item.isSound && item.id != layer?.id)
          .toList();
      if (layer == null && times.isEmpty && effects.isEmpty && sounds.isEmpty ||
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
                  if (times.isNotEmpty) _markers(times, x, width),
                  if (layer != null && layer.isTime) _track(layer, x, width),
                  if (effects.isNotEmpty) _markers(effects, x, width),
                  if (layer != null && !layer.isTime) _track(layer, x, width),
                  if (sounds.isNotEmpty) _markers(sounds, x, width),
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
    final accent = !widget.enabled || layer.bypassed || layer.muted
        ? theme.textColorDisabled
        : layer.isTime
        ? theme.colorScheme.secondary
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

  void _selectMarker(Caption layer) {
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
    List<Caption> intervals,
    double Function(Duration) x,
    double width,
  ) {
    const inset = ClipTimeline.trackInset;
    intervals.sort((a, b) {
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

    for (final interval in intervals) {
      final start = x(interval.start);
      final end = x(interval.end);
      final size = math.min(width, math.max(16.0, end - start));
      final edge = ((start + end - size) / 2).clamp(
        inset,
        inset + (width - size),
      );
      if (edge >= right) finish();
      left = group.isEmpty ? edge : math.min(left, edge);
      group.add(interval);
      right = math.max(right, edge + size);
    }
    finish();
    return SizedBox(height: 20, child: Stack(children: markers));
  }

  Widget _marker(List<Caption> group, double width) {
    final theme = Theme.of(context);
    final first = group.first;
    final muted = group.every((l) => l.bypassed || l.muted);
    final color = !widget.enabled || muted
        ? theme.textColorDisabled
        : first.isTime
        ? theme.colorScheme.secondary
        : first.isSound
        ? theme.accentColor
        : theme.positiveColor;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: color),
    );
    final fill = color.withValues(alpha: .15);
    final name = _name(first);
    final text = group.length == 1 ? name : '${group.length} · $name';
    final body = Center(
      child: width < 24 && group.length == 1
          ? first.isTime && width >= 14
                ? PunkIcon(PunkGlyph.speedTime, size: 12, color: color)
                : null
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
        '${_name(layer)} · ${timecode(layer.start)} – ${timecode(layer.end)}';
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
              onTap: widget.enabled ? () => _selectMarker(first) : null,
              child: _withWaveform(first, color, body),
            ),
          ),
        ),
      );
    }
    final choose = first.isTime
        ? context.l10n.timeTimingChoose
        : first.isSound
        ? context.l10n.soundTimingChoose
        : context.l10n.effectChoose;
    return PunkMenu<Caption>(
      tooltip: '$choose · ${group.length}',
      triggerShape: shape,
      triggerColor: fill,
      triggerBuilder: (_, _, _, _) => body,
      onSelected: widget.enabled ? _selectMarker : null,
      items: [
        for (final (index, layer) in group.indexed)
          PunkMenuItem(value: layer, label: '${index + 1}. ${describe(layer)}'),
      ],
    );
  }

  String _name(Caption layer) =>
      layer.timing?.kind.label ??
      layer.effect?.label ??
      layer.text.replaceAll('\n', ' ');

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

  Widget _withWaveform(Caption layer, Color color, Widget child) {
    final id = layer.soundId;
    if (id == null) return child;
    final peaks = widget.soundPeaks?.call(id);
    if (peaks == null ||
        peaks.isEmpty ||
        layer.soundDuration <= Duration.zero) {
      return child;
    }
    return SizedBox.expand(
      child: CustomPaint(
        key: ValueKey(('sound-waveform', layer.id)),
        painter: _SoundWaveform(layer, peaks, color),
        child: child,
      ),
    );
  }

  Widget _bar(Caption layer, _Part part, double width, Color accent) {
    final theme = Theme.of(context);
    final span = part == _Part.span;
    const radius = Radius.circular(4);
    final label = Center(
      child: width <= 22
          ? null
          : ExcludeSemantics(
              child: Text(
                _name(layer),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  color: theme.textColorPrimary,
                  decoration: layer.bypassed || layer.muted
                      ? TextDecoration.lineThrough
                      : null,
                ),
              ),
            ),
    );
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
          ? _withWaveform(layer, accent, label)
          : Container(width: 2, height: 12, color: theme.colorScheme.onPrimary),
    );
  }
}

/// Sample just the audible slice of the shared source, including the current
/// gain and fades. Preserve short peaks when zoomed out on a long recording.
class _SoundWaveform extends CustomPainter {
  const _SoundWaveform(this.layer, this.peaks, this.color);

  final Caption layer;
  final List<double> peaks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 2 || size.height < 4) return;
    final width = math.max(1, (size.width / 3).floor());
    final binsPerUs = peaks.length / layer.soundDuration.inMicroseconds;
    final offset = layer.soundOffset.inMicroseconds * binsPerUs;
    final length = (layer.end - layer.start).inMicroseconds;
    final usPerBar = length / width;
    final binsPerBar = usPerBar * binsPerUs;
    final mid = size.height / 2;
    final bars = Path();
    for (var i = 0; i < width; i++) {
      final from = (offset + i * binsPerBar).floor().clamp(0, peaks.length - 1);
      final to = (offset + (i + 1) * binsPerBar).ceil().clamp(
        from + 1,
        peaks.length,
      );
      var peak = 0.0;
      for (var j = from; j < to; j++) {
        peak = math.max(peak, peaks[j]);
      }
      final time = (i + .5) * usPerBar;
      var level = peak * layer.gain;
      if (time < layer.fadeIn.inMicroseconds) {
        level *= time / layer.fadeIn.inMicroseconds;
      }
      if (length - time < layer.fadeOut.inMicroseconds) {
        level *= (length - time) / layer.fadeOut.inMicroseconds;
      }
      final height = math.max(.5, (mid - 1) * level.clamp(0.0, 1.0));
      final x = (i + .5) * size.width / width;
      bars.moveTo(x, mid - height);
      bars.lineTo(x, mid + height);
    }
    canvas.drawPath(
      bars,
      Paint()
        ..color = color.withValues(alpha: layer.muted ? .2 : .38)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_SoundWaveform oldDelegate) =>
      layer != oldDelegate.layer ||
      peaks != oldDelegate.peaks ||
      color != oldDelegate.color;
}
