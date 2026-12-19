import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/rendering.dart' as rendering;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/punk_toggle.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/timecode.dart';
import '../../app/ui/units.dart';
import '../clip_timeline.dart';
import '../time/time_edit.dart';
import '../time/time_map.dart';
import '../time/time_result_range.dart';
import '../timeline_position.dart';
import '../timeline_timecodes.dart';
import '../timeline_window.dart';
import 'caption.dart';
import 'caption_controller.dart';
import 'layer_label.dart';

part 'layer_tracks.dart';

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
  } else if (layer.isSound && !layer.isCensor) {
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
      hint:
          layer.timing!.kind == TimeKind.pause ||
              layer.timing!.kind == TimeKind.freezeFrame
          ? l10n.timeHoldHint
          : l10n.timeTimingHint,
    );
  }
  if (layer.isSound) {
    return (
      start: l10n.soundTimingStart,
      end: l10n.soundTimingEnd,
      move: l10n.soundTimingMove,
      hint: layer.isCensor ? l10n.censorTimingHint : l10n.soundTimingHint,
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

Caption _storePosition(CaptionController controller, Caption layer) =>
    !layer.isTime && controller.timeMap.plan != null
    ? layer.copyWith(outputTime: true)
    : layer;

/// Overlays use result time. Speed edits retain their exact source cuts.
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

  void _update(Caption next) {
    if (onSeek == null) {
      controller.update(next);
    } else {
      controller.withTimelineSeek(() => controller.update(next));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!layer.isTime) return _fields(context);
    final result = controller.timelineSpan(layer);
    if (layer.timing!.kind == TimeKind.pause) return _pause(context, result);
    return Column(
      spacing: 8,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TimeResultRange(start: result.start, end: result.end),
        _fields(context),
      ],
    );
  }

  Widget _pause(BuildContext context, Caption result) {
    final gap = controller.timeBounds(layer);
    final offset = result.start - layer.start;
    final span = layer.end - layer.start;
    final locked = gap.min == gap.max - span;
    final l10n = context.l10n;
    final between = gap.min > Duration.zero && gap.max < controller.duration;
    final previousInCut =
        gap.min > controller.framing.start && gap.min < controller.framing.end;
    final aligned = layer.start == gap.min;
    final theme = Theme.of(context);
    void move(Duration from) {
      final current = controller.selected;
      if (current == null || current.id != layer.id) return;
      _update(current.copyWith(start: from, end: from + span));
      onSeek?.call(controller.timelineSpan(controller.selected!).start);
    }

    return Column(
      spacing: 6,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TimeResultRange(
          start: result.start,
          end: result.end,
          startField: locked
              ? null
              : TimecodeField(
                  key: ValueKey(layer.id),
                  enabled: controller.ready,
                  label: l10n.timePauseAt,
                  showFullPrecision: true,
                  value: result.start,
                  bounds: (min: gap.min + offset, max: gap.max - span + offset),
                  onChanged: (time) => move(time - offset),
                ),
        ),
        if (locked || previousInCut && aligned)
          Row(
            children: [
              PunkIcon(
                PunkGlyph.check,
                size: 15,
                color: theme.colorScheme.secondary,
              ),
              const Gap(6),
              Expanded(
                child: Text(
                  locked
                      ? (between ? l10n.timePauseBetween : l10n.timePauseFixed)
                      : l10n.timePauseAligned,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          )
        else if (previousInCut)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: CustomButton(
              style: CustomButtonStyle.secondary,
              prefixIcon: PunkGlyph.skipBack,
              text: l10n.timePauseAlign,
              onTap: controller.ready ? () => move(gap.min) : null,
            ),
          ),
      ],
    );
  }

  Widget _fields(BuildContext context) {
    final interval = layer.isTime ? layer : controller.timelineSpan(layer);
    final duration = layer.isTime
        ? controller.duration
        : controller.timelineDuration;
    final labels = _labels(context, layer);
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final half = (width - 8) / 2;
        final stack = half < (duration.inHours > 0 ? 130 : 110) * scale;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final start in [true, false])
              SizedBox(
                width: stack ? width : half,
                child: TimecodeField(
                  key: ValueKey((
                    layer.id,
                    start,
                    controller.selectedSpanIndex,
                  )),
                  enabled: controller.ready,
                  showFullPrecision: layer.isTime,
                  label: layer.isTime
                      ? (start
                            ? context.l10n.timeSourceStart
                            : context.l10n.timeSourceEnd)
                      : (start ? labels.start : labels.end),
                  value: start ? interval.start : interval.end,
                  bounds: _bounds(
                    interval,
                    start,
                    duration,
                    controller.frameRate,
                    controller,
                  ),
                  onChanged: (time) {
                    final current = controller.selected;
                    if (current == null || current.id != layer.id) return;
                    final target = current.isTime
                        ? current
                        : controller.timelineSpan(current);
                    final next = start
                        ? target.trimTo(time, target.end)
                        : target.trimTo(target.start, time);
                    _update(_storePosition(controller, next));
                    onSeek?.call(
                      _previewTime(
                        controller.timelineSpan(controller.selected!),
                        start,
                        controller.frameRate,
                      ),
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

enum _Part { start, span, end, group }

/// Only the part inside the cut changes speed. The ruler keeps both
/// excluded margins at their original length, even during a resize.
Duration _sourceEnd(_TrackRow row, Duration delta, TimeMap map) {
  final layer = row.source;
  final from = layer.start < map.start ? map.start : layer.start;
  final input = map.end - from;
  final desired = row.duration + delta - (from - layer.start);
  if (input <= Duration.zero || desired <= Duration.zero) {
    return from + desired;
  }
  final output = layer.timing!.outputDuration(input);
  if (desired >= output) return map.end + (desired - output);
  return from + input * (desired.inMicroseconds / output.inMicroseconds);
}

/// A scrollable layer stack sharing the filmstrip's edited clock.
class CaptionTimeline extends StatefulWidget {
  /// The filmstrip must start at the same horizontal offset as the layer bars.
  static const labelWidth = 184.0;
  static const rowHeight = 36.0;

  const CaptionTimeline({
    super.key,
    required this.controller,
    required this.duration,
    required this.position,
    required this.frameRate,
    required this.enabled,
    required this.onSeek,
    this.padding = EdgeInsets.zero,
    this.selection,
    this.onSelect,
    this.soundPeaks,
    this.checked = const {},
    this.onCheck,
    this.onInspect,
  });

  final CaptionController controller;
  final Duration duration;
  final Duration position;
  final double? frameRate;
  final bool enabled;
  final ValueChanged<Duration> onSeek;
  final EdgeInsets padding;
  final TimelineWindow? selection;
  final ValueChanged<Caption>? onSelect;
  final List<double>? Function(String soundId)? soundPeaks;
  final Set<int> checked;
  final ValueChanged<int>? onCheck;
  final ValueChanged<Caption>? onInspect;

  @override
  State<CaptionTimeline> createState() => _CaptionTimelineState();
}

class _CaptionTimelineState extends State<CaptionTimeline> {
  late TimelineWindow _window;
  PointerDownEvent? _touch;
  ({
    int pointer,
    _Part part,
    _TrackRow row,
    double x,
    bool seekOnTap,
    TimelineWindow window,
  })?
  _drag;
  bool _moved = false;
  Offset _dragPoint = Offset.zero;
  Caption? _blockedBy;

  Caption _adjust(_TrackRow row, _Part part, Duration delta) {
    // The start and body of a time edit move through ordinary playback.
    // Only its right edge needs the inverse duration ratio.
    final layer = row.editable;
    final timing = row.isGroup ? null : layer.timing;
    final pause = timing?.kind == TimeKind.pause;
    if (part == _Part.span ||
        part == _Part.group ||
        (pause && part == _Part.start)) {
      final gap = timing != null
          ? widget.controller.timeBounds(layer)
          : (min: Duration.zero, max: widget.duration);
      final start = clampTimelinePosition(
        layer.start + delta,
        gap.min,
        gap.max - (layer.end - layer.start),
      );
      return layer.copyWith(
        start: start,
        end: layer.end + (start - layer.start),
      );
    }
    final start = part == _Part.start;
    var requested = (start ? layer.start : layer.end) + delta;
    if (!start && timing != null && (pause || !layer.bypassed)) {
      final map = widget.controller.timeMap;
      final freeze = timing.kind == TimeKind.freezeFrame;
      if (pause || (freeze && map.includes(layer))) {
        final hold = clampTimelinePosition(
          timing.hold + delta,
          TimeEdit.minHold,
          TimeEdit.maxHold,
        );
        return layer.copyWith(timing: timing.copyWith(hold: hold));
      }
      if (!freeze) requested = _sourceEnd(row, delta, map);
    }
    final bounds = _bounds(
      layer,
      start,
      widget.duration,
      widget.frameRate,
      widget.controller,
    );
    final edge = clampTimelinePosition(requested, bounds.min, bounds.max);
    return start
        ? layer.trimTo(edge, layer.end)
        : layer.trimTo(layer.start, edge);
  }

  void _seek(Caption layer, _Part part) =>
      widget.onSeek(_previewTime(layer, part != _Part.end, widget.frameRate));

  void _showConflict(Caption other) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(timeConflictLabel(context, widget.controller, other)),
        ),
      );
  }

  void _apply(Caption next, _Part part) =>
      widget.controller.withTimelineSeek(() {
        if (part == _Part.group) {
          final moved = widget.controller.moveGroup(
            next.start,
            timeline: true,
            onConflict: (other) {
              if (_drag == null) {
                _showConflict(other);
              } else {
                _blockedBy = other;
              }
            },
          );
          if (!moved) return;
        } else {
          widget.controller.update(
            _storePosition(widget.controller, next),
            coalesceKey: part,
          );
        }
        _seek(
          part == _Part.group
              ? next
              : widget.controller.timelineSpan(widget.controller.selected!),
          part,
        );
      });

  void _cancel() {
    final drag = _drag;
    _drag = null;
    if (drag == null ||
        !widget.controller.gestureActive ||
        widget.controller.selected?.id != drag.row.layer.id) {
      return;
    }
    if (!widget.enabled) return widget.controller.cancelGesture();
    widget.controller.withTimelineSeek(widget.controller.cancelGesture);
    _seek(drag.row.layer, drag.part);
  }

  void _move(PointerEvent event, double trackWidth) {
    final drag = _drag;
    if (drag == null || event.pointer != drag.pointer) return;
    // Undo can finish the gesture while the pointer is still down.
    if (!widget.controller.gestureActive) {
      _drag = null;
      return;
    }
    final current = widget.controller.selected;
    if (!widget.enabled || current?.id != drag.row.layer.id) {
      _cancel();
      return;
    }
    final dx = event.position.dx - drag.x;
    // On long videos even a one-pixel wobble can mean multiple seconds.
    if (!_moved && dx.abs() < 3) return;
    // Keep a grip on the bar while dragging outside a zoomed viewport.
    final origin = drag.row.layer.start;
    final window = drag.window;
    final requested = window.span * (dx / trackWidth);
    const us = Duration(microseconds: 1);
    final delta = drag.row.source.isTime && drag.part == _Part.end
        ? requested
        : clampTimelinePosition(
            requested,
            drag.part == _Part.start
                ? window.start - origin
                : window.start - drag.row.end + us,
            drag.part == _Part.end
                ? window.end - drag.row.end
                : window.end - origin - us,
          );
    final next = _adjust(drag.row, drag.part, delta);
    _blockedBy = null;
    if (!_moved && next == drag.row.editable) return;
    if (drag.part != _Part.group &&
        current == _storePosition(widget.controller, next)) {
      return;
    }
    _moved = true;
    _dragPoint = (context.findRenderObject() as RenderBox).globalToLocal(
      event.position,
    );
    _apply(next, drag.part);
  }

  @override
  Widget build(BuildContext context) {
    _window = TimelineViewport.of(context, widget.duration);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (widget.duration <= Duration.zero) return const SizedBox.shrink();
        final controller = widget.controller;
        final current =
            _drag != null &&
                _moved &&
                controller.gestureActive &&
                controller.selected != null
            ? controller.timelineSpan(controller.selected!)
            : null;
        final group = _drag?.part == _Part.group;
        return _LayerTracks(
          timeline: widget,
          onSelect: _selectLayer,
          track: _track,
          readout: current != null
              ? (
                  point: _dragPoint,
                  start: group
                      ? controller.timelineGroupStart ?? current.start
                      : current.start,
                  end: group
                      ? controller.timelineGroupEnd ?? current.end
                      : current.end,
                )
              : null,
        );
      },
    );
  }

  Widget _track(_TrackRow row, double Function(Duration) x, double width) {
    const inset = ClipTimeline.trackInset;
    final theme = Theme.of(context);
    final accent = row.color(theme, widget.enabled);
    final trim = widget.selection ?? fullTimeline(widget.duration);
    final before = x(trim.start) - inset;
    final after = width + inset - x(trim.end);
    return SizedBox(
      height: 30,
      child: Stack(
        children: [
          Positioned(
            left: inset,
            right: inset,
            top: 3,
            bottom: 3,
            child: _trackBackground(theme, width),
          ),
          for (final (i, span) in row.spans.indexed)
            if (_window.intersects(span.start, span.end))
              ..._controls(
                i == 0 ? row : _TrackRow(row.source, row.spans, i),
                x,
                width,
                accent,
              ),
          if (before > 0) _excluded(left: inset, width: before),
          if (after > 0) _excluded(right: inset, width: after),
        ],
      ),
    );
  }

  List<Widget> _controls(
    _TrackRow row,
    double Function(Duration) x,
    double width,
    Color accent,
  ) {
    const inset = ClipTimeline.trackInset;
    final layer = row.layer;
    final left = x(layer.start);
    final right = x(row.end);
    // Keep a grabbable center between the handles on hour-long recordings.
    final body = math.min(
      width,
      math.max(row.isGroup ? 18.0 : 8.0, right - left),
    );
    final start = ((left + right - body) / 2).clamp(
      inset,
      inset + (width - body),
    );
    final end = start + body;
    final grip = math.min(5.0, (body - 8).clamp(0.0, width) / 2);
    return [
      if (row.isGroup)
        _control(row, _Part.group, start, body, width, accent)
      else ...[
        if (_window.containsTime(layer.start))
          _control(
            row,
            _Part.start,
            start - inset,
            inset + grip,
            width,
            accent,
          ),
        _control(
          row,
          _Part.span,
          start + (_window.containsTime(layer.start) ? grip : 0),
          body -
              (_window.containsTime(layer.start) ? grip : 0) -
              (_window.containsTime(row.end) ? grip : 0),
          width,
          accent,
        ),
        if (_window.containsTime(row.end))
          _control(row, _Part.end, end - grip, inset + grip, width, accent),
      ],
    ];
  }

  Widget _excluded({double? left, double? right, required double width}) =>
      Positioned(
        left: left,
        right: right,
        width: width,
        top: 3,
        bottom: 3,
        child: const IgnorePointer(child: ColoredBox(color: Colors.black54)),
      );

  Widget _trackBackground(ThemeData theme, double width) {
    final background = DecoratedBox(
      decoration: BoxDecoration(
        color: theme.inputBackground,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: theme.border),
      ),
    );
    if (!widget.enabled) return background;
    void seek(Offset point) {
      if (!mounted || !widget.enabled || _drag != null) return;
      widget.onSeek(_window.timeAt(point.dx / width));
    }

    // Only the exposed track can start scrubbing. Dragging across the bar
    // after that keeps seeking, and vertical swipes go to the scroll view.
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (event) => seek(event.localPosition),
        onHorizontalDragStart: (event) => seek(event.localPosition),
        onHorizontalDragUpdate: (event) => seek(event.localPosition),
        child: background,
      ),
    );
  }

  void _selectLayer(Caption layer) {
    if (!widget.enabled || _drag != null) return;
    if (widget.onSelect case final select?) {
      select(layer);
    } else {
      widget.controller.select(layer.id);
      if (widget.controller.timelineSeekPending) return;
      widget.onSeek(
        widget.controller
            .timelineSpan(layer)
            .selectionPosition(widget.position),
      );
    }
  }

  bool _activate(_TrackRow row, _Part part) {
    final controller = widget.controller;
    if (controller.selected?.id == row.layer.id &&
        (row.isGroup || controller.selectedSpanIndex == row.index)) {
      return true;
    }
    if (row.spans.length > 1) {
      controller.select(row.source.id, spanIndex: row.index);
    }
    void select() => (row.selectGroup ?? _selectLayer)(row.source);
    if (part == _Part.end && row.source.isTime) {
      controller.withTimelineSeek(select);
    } else {
      select();
    }
    return widget.controller.selected?.id == row.layer.id;
  }

  Widget _control(
    _TrackRow row,
    _Part part,
    double left,
    double width,
    double trackWidth,
    Color accent,
  ) {
    final layer = row.layer;
    final l10n = context.l10n;
    final labels = _labels(context, layer);
    final enabled = widget.enabled;
    final span = part == _Part.span || part == _Part.group;
    String describe(String action) => '$action · ${layerName(context, layer)}';
    final label = switch (part) {
      _Part.start => describe(labels.start),
      _Part.end => describe(labels.end),
      _Part.span => describe(labels.move),
      _Part.group => l10n.layerGroupMove(layer.groupName!),
    };
    final position = part == _Part.end ? layer.end : layer.start;
    Caption step(int direction) {
      final target = stepTimelineFrame(position, widget.frameRate, direction);
      return _adjust(row, part, target - position);
    }

    final increased = step(1);
    final decreased = step(-1);
    final original = row.editable;
    void apply(Caption next) {
      if (_activate(row, part)) _apply(next, part);
    }

    String value(Caption change) {
      final left = layer.start + (change.start - original.start);
      if (span) {
        return l10n.timelineSelectionLabel(
          timecode(left),
          timecode(left + row.duration),
        );
      }
      if (part == _Part.start) return timecode(left);
      if (change == original) return timecode(row.end);
      final edit = change.timing;
      if (edit == null || change.bypassed) {
        return timecode(left + (change.end - change.start));
      }
      return timecode(
        left +
            (edit.kind == TimeKind.pause
                ? edit.hold
                : edit.outputDuration(change.end - change.start)),
      );
    }

    return Positioned(
      key: ValueKey((part, row.index)),
      left: left,
      width: width,
      top: 0,
      bottom: 0,
      child: Focus(
        canRequestFocus: enabled,
        includeSemantics: false,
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
            final focus = Focus.of(context);
            void begin(PointerDownEvent event) {
              if (!context.mounted || !widget.enabled) return;
              // Selecting a new bar already positions the playhead.
              final seekOnTap =
                  !span ||
                  (widget.controller.selected?.id == layer.id &&
                      widget.controller.selectedSpanIndex == row.index);
              if (!_activate(row, part)) return;
              focus.requestFocus();
              _moved = false;
              _blockedBy = null;
              _drag = (
                pointer: event.pointer,
                part: part,
                row: row,
                window: _window,
                x: event.position.dx,
                seekOnTap: seekOnTap,
              );
              widget.controller.beginGesture();
            }

            // Let a vertical swipe scroll across a bar without selecting it,
            // seeking the clip or creating an undo entry.
            void resolveTouch(PointerEvent event) {
              final down = _touch;
              if (down == null || down.pointer != event.pointer) return;
              final delta = event.position - down.position;
              if (event is PointerMoveEvent && delta.distance < 3) return;
              _touch = null;
              if (delta.dy.abs() < 3 || delta.dx.abs() >= delta.dy.abs()) {
                begin(down);
              }
            }

            return Semantics(
              container: true,
              slider: true,
              focusable: enabled,
              enabled: enabled,
              focused: focus.hasFocus,
              onFocus: enabled ? focus.requestFocus : null,
              label: label,
              value: value(original),
              hint: row.isGroup ? null : labels.hint,
              increasedValue: increased == original ? null : value(increased),
              decreasedValue: decreased == original ? null : value(decreased),
              onIncrease: enabled && increased != original
                  ? () => apply(increased)
                  : null,
              onDecrease: enabled && decreased != original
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
                    if (!enabled ||
                        event.buttons != 1 ||
                        _drag != null ||
                        _touch != null) {
                      return;
                    }
                    if (event.kind == PointerDeviceKind.touch) {
                      _touch = event;
                    } else {
                      begin(event);
                    }
                  },
                  onPointerMove: (event) {
                    resolveTouch(event);
                    _move(event, trackWidth);
                  },
                  onPointerCancel: (event) {
                    if (_touch?.pointer == event.pointer) _touch = null;
                    if (_drag?.pointer == event.pointer) _cancel();
                  },
                  onPointerUp: (event) {
                    resolveTouch(event);
                    if (_drag?.pointer != event.pointer) return;
                    _move(event, trackWidth);
                    final drag = _drag;
                    if (drag == null) return;
                    // A drag back to its origin commits no change and sends
                    // no controller notification. Hide the readout anyway.
                    setState(() => _drag = null);
                    widget.controller.endGesture();
                    if (_blockedBy case final other?) _showConflict(other);
                    if (!_moved && drag.seekOnTap) _seek(layer, part);
                  },
                  child: Tooltip(
                    message: '$label · ${value(original)}',
                    excludeFromSemantics: true,
                    child: _bar(row, part, width, accent, focus.hasFocus),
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
        painter: _SoundWaveform(layer, peaks, color, _window),
        child: child,
      ),
    );
  }

  Widget _bar(
    _TrackRow row,
    _Part part,
    double width,
    Color accent,
    bool focused,
  ) {
    final theme = Theme.of(context);
    final layer = row.layer;
    final span = part == _Part.span;
    final group = part == _Part.group;
    const radius = Radius.circular(4);
    final duration = row.duration;
    final selected = widget.controller.selected;
    final active = group
        ? layer.groupId == selected?.groupId
        : layer.id == selected?.id &&
              (row.spans.length == 1 ||
                  widget.controller.selectedSpanIndex == row.index);
    final minWidth = group ? 85 : 52;
    final label = Center(
      child: width <= minWidth
          ? null
          : ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (group) ...[
                    PunkIcon(
                      PunkGlyph.layers,
                      size: 14,
                      color: theme.textColorPrimary,
                    ),
                    const Gap(4),
                  ],
                  Flexible(
                    child: Text(
                      formatSeconds(context.l10n, duration),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                        color: theme.textColorPrimary,
                        decoration: !group && (layer.bypassed || layer.muted)
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: span || group
            ? accent.withValues(alpha: active ? .45 : .2)
            : accent,
        borderRadius: BorderRadius.horizontal(
          left: group || part == _Part.start ? radius : Radius.zero,
          right: group || part == _Part.end ? radius : Radius.zero,
        ),
        border: Border.all(
          color: focused || active ? theme.textColorPrimary : accent,
          width: active && (span || group) ? 2 : 1,
        ),
      ),
      child: group
          ? label
          : span
          ? _withWaveform(layer, accent, label)
          : Container(width: 2, height: 12, color: theme.colorScheme.onPrimary),
    );
  }
}

/// Sample just the audible slice of the shared source, including the current
/// gain and fades. Preserve short peaks when zoomed out on a long recording.
class _SoundWaveform extends CustomPainter {
  const _SoundWaveform(this.layer, this.peaks, this.color, this.window);

  final Caption layer;
  final List<double> peaks;
  final Color color;
  final TimelineWindow window;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 2 || size.height < 4) return;
    final width = math.max(1, (size.width / 3).floor());
    final binsPerUs = peaks.length / layer.soundDuration.inMicroseconds;
    final clipped =
        (window.start > layer.start
                ? window.start - layer.start
                : Duration.zero)
            .inMicroseconds;
    final offset = (layer.soundOffset.inMicroseconds + clipped) * binsPerUs;
    final length = (layer.end - layer.start).inMicroseconds;
    final tail =
        (layer.end > window.end ? layer.end - window.end : Duration.zero)
            .inMicroseconds;
    final usPerBar = (length - clipped - tail) / width;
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
      final time = clipped + (i + .5) * usPerBar;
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
      window != oldDelegate.window ||
      layer != oldDelegate.layer ||
      peaks != oldDelegate.peaks ||
      color != oldDelegate.color;
}
