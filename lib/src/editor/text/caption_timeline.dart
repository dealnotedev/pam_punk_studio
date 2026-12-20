import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show GestureBinding, PointerSignalEvent;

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
import '../video_clock.dart';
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

// The end timestamp itself is exclusive. Preview the last frame inside it,
// on the ruler's frames: with time edits they start at the cut, and the
// dimmed margins show the recording on its own frames.
Duration _previewTime(
  Caption layer,
  bool start,
  double? frameRate,
  TimeMap map,
) {
  if (start) return layer.start;
  final last = map.frameBefore(layer.end, frameRate);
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

/// The menu key or Shift+F10 opens a right-click menu from the keyboard.
bool isContextMenuKey(KeyEvent event) =>
    event is KeyDownEvent &&
    (event.logicalKey == LogicalKeyboardKey.contextMenu ||
        event.logicalKey == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed);

Caption _storePosition(CaptionController controller, Caption layer) =>
    !layer.isTime && controller.timeMap.plan != null
    ? layer.copyWith(outputTime: true)
    : layer;

/// Start and end fields on the video clock (see [VideoClock]). A time edit
/// moves on the video timeline and keeps the footage it uses. Its exact
/// recording frames stay behind a disclosure.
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
    void apply() {
      if (next.timing?.kind == TimeKind.pause) {
        controller.movePause(next.start);
      } else {
        controller.update(next);
      }
    }

    if (onSeek == null) {
      apply();
    } else {
      controller.withTimelineSeek(apply);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!layer.isTime) return _fields(context);
    return _time(context);
  }

  Widget _time(BuildContext context) {
    final result = controller.timelineSpan(layer);
    final pause = layer.timing!.kind == TimeKind.pause;
    final roll = pause ? controller.pauseRoll(layer.id) : null;
    final gap = controller.timeBounds(layer);
    final span = layer.end - layer.start;
    final latest = gap.max - span;
    final locked = roll == null ? gap.min >= latest : roll.min >= roll.max;
    final l10n = context.l10n;
    final between = gap.min > Duration.zero && gap.max < controller.duration;
    final previousInCut =
        gap.min > controller.framing.start && gap.min < controller.framing.end;
    final aligned = layer.start == gap.min;
    final theme = Theme.of(context);
    // Map a typed start through the other edits only. The edit's own speed
    // or hold must not distort where it lands.
    late final others = TimeMap(
      layers: [
        for (final other in controller.layers)
          if (other.isTime && other.id != layer.id) other,
      ],
      start: controller.framing.start,
      end: controller.framing.end,
      sourceFrame: controller.sourceFrame,
    );
    void move(Duration from) {
      final current = controller.selected;
      if (current == null || current.id != layer.id) return;
      _update(current.copyWith(start: from, end: from + span));
      onSeek?.call(controller.timelineSpan(controller.selected!).start);
    }

    return Column(
      spacing: pause ? 6 : 8,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TimeResultRange(
          start: result.start,
          end: result.end,
          clock: VideoClock.of(controller),
          startField: locked
              ? null
              : TimecodeField(
                  key: ValueKey(layer.id),
                  enabled: controller.ready,
                  label: pause ? l10n.timePauseAt : l10n.timeResultStart,
                  clock: VideoClock.of(controller),
                  value: result.start,
                  bounds: roll == null
                      ? (
                          min: others.timelinePosition(gap.min),
                          max: others.timelinePosition(latest),
                        )
                      : (
                          min: roll.position(roll.min),
                          max: roll.position(roll.max),
                        ),
                  onChanged: (time) => move(
                    roll?.sourceAt(time) ??
                        clampTimelinePosition(
                          others.timeEditSource(time),
                          gap.min,
                          latest,
                        ),
                  ),
                ),
        ),
        if (!pause)
          TimeRecordingFrames(key: ValueKey(layer.id), child: _fields(context))
        else if (locked || previousInCut && aligned)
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
                  roll != null && !locked
                      ? l10n.timePauseRoll
                      : locked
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
                  clock: layer.isTime
                      ? VideoClock.recording
                      : VideoClock.of(controller),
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
                        controller.timeMap,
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
  final timing = layer.timing!;
  final output = timing.outputDuration(input);
  if (desired >= output) return map.end + (desired - output);
  return from + timing.inputForOutput(desired, input);
}

/// A layer bar keeps the arrow keys only until the user clicks elsewhere,
/// for example on the preview. Moves focus out of the layer rows.
void releaseLayerFocus() {
  final focus = primaryFocus;
  final context = focus?.context;
  if (focus == null ||
      context == null ||
      context.findAncestorWidgetOfExactType<CaptionTimeline>() == null) {
    return;
  }
  focus.unfocus();
}

/// A scrollable layer stack sharing the filmstrip's edited clock.
class CaptionTimeline extends StatefulWidget {
  /// The filmstrip must start at the same horizontal offset as the layer bars.
  static const labelWidth = 184.0;
  static const rowHeight = 36.0;

  /// The layer list's scrollbar has this strip at the right edge, so it
  /// never covers a bar's end handle. The filmstrip leaves it empty too.
  static const scrollGutter = 12.0;

  const CaptionTimeline({
    super.key,
    required this.controller,
    required this.duration,
    required this.position,
    required this.frameRate,
    required this.enabled,
    required this.onSeek,
    this.onScrub,
    this.padding = EdgeInsets.zero,
    this.selection,
    this.onSelect,
    this.soundPeaks,
    this.checked = const {},
    this.onCheck,
    this.onInspect,
    this.onSelectGroup,
    this.onContextMenu,
    this.onPan,
    this.onPointerSignal,
  });

  final CaptionController controller;
  final Duration duration;
  final Duration position;
  final double? frameRate;
  final bool enabled;
  final ValueChanged<Duration> onSeek;

  /// A click or drag on the empty track. Defaults to [onSeek].
  final ValueChanged<Duration>? onScrub;
  final EdgeInsets padding;
  final TimelineWindow? selection;
  final ValueChanged<Caption>? onSelect;
  final List<double>? Function(String soundId)? soundPeaks;
  final Set<int> checked;
  final ValueChanged<int>? onCheck;
  final ValueChanged<Caption>? onInspect;

  /// Selects a whole group through its leading member. Defaults to
  /// [CaptionController.selectGroup].
  final ValueChanged<Caption>? onSelectGroup;

  /// A right-click or the menu key on a row or bar, after it was selected.
  final ValueChanged<Offset>? onContextMenu;

  /// Shows another part of the shared zoomed view at the same scale. A drag
  /// near the edge of the track and a keyboard step out of view use it.
  final ValueChanged<TimelineWindow>? onPan;

  /// Wheel events over a row arrive here before the list sees them, so a
  /// handler that claims one, such as Ctrl+wheel zoom, keeps the list still.
  final ValueChanged<PointerSignalEvent>? onPointerSignal;

  @override
  State<CaptionTimeline> createState() => _CaptionTimelineState();
}

typedef _FocusKey = ({int id, _Part part, int span});

/// A drag on a bar. [device] tells a lost mouse drag from a new one.
typedef _BarDrag = ({
  int pointer,
  int device,
  _Part part,
  _TrackRow row,
  PauseRoll? roll,
  double x,
  bool seekOnTap,
  TimelineWindow window,
});

/// A time a dragged edge can snap to, and what to call it.
typedef _SnapTarget = ({Duration time, String label, bool playhead});

class _CaptionTimelineState extends State<CaptionTimeline> {
  // Auto-pan starts this close to either end of the track while dragging.
  static const _panZone = 24.0;
  static const _panStep = 12.0;

  // Edges reach this far past a bar to be easy to grab. Short bars keep at
  // least a comfortable target for each edge and for the middle.
  static const _reach = 12.0;
  static const _minEdge = 12.0;
  static const _minBody = 16.0;

  /// The least a handle keeps beside a touching pass at low zoom.
  static const _minStrip = 5.0;

  // A dragged edge snaps to a target this close. Alt drags freely.
  static const _snapDistance = 8.0;

  late TimelineWindow _window;
  PointerDownEvent? _touch;
  _BarDrag? _drag;
  bool _moved = false;
  Offset _dragPoint = Offset.zero;
  Caption? _blockedBy;
  PointerEvent? _lastMove;
  double _trackWidth = 1;
  Timer? _autoPan;
  List<_SnapTarget> _targets = const [];

  /// The length of the ruler when the drag started.
  Duration _dragDuration = Duration.zero;
  _SnapTarget? _snapped;

  // Each handle keeps its own node, so keyboard focus survives zooming,
  // panning and a replay pass that becomes a separate layer.
  final _focus = <_FocusKey, FocusNode>{};
  LayerSelection? _selection;
  List<Caption>? _layers;
  bool _nudging = false;

  @override
  void initState() {
    super.initState();
    _selection = _currentSelection();
    _layers = widget.controller.layers;
    widget.controller.addListener(_controllerChanged);
  }

  @override
  void didUpdateWidget(CaptionTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_controllerChanged);
      _finishDragLater(oldWidget.controller);
      widget.controller.addListener(_controllerChanged);
      _selection = _currentSelection();
      _controllerChanged();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    _finishDragLater(widget.controller);
    _stopAutoPan();
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  LayerSelection _currentSelection() => (
    id: widget.controller.selected?.id,
    span: widget.controller.selectedSpanIndex,
    group: widget.controller.groupSelected,
  );

  int _selectedSpan() {
    final controller = widget.controller;
    final selected = controller.selected;
    if (selected == null) return 0;
    final count = controller.timeMap.timelineSpans(selected).length;
    final index = controller.selectedSpanIndex;
    return index < count ? index : 0;
  }

  FocusNode _node(_FocusKey key) =>
      _focus[key] ??= FocusNode(debugLabel: 'Layer bar $key');

  bool _focused(_TrackRow row, _Part part) =>
      _focus[(id: row.layer.id, part: part, span: row.index)]?.hasFocus ??
      false;

  /// Arrow keys edit only the layer the user is working on. Release a
  /// handle once another layer or pass is selected.
  void _controllerChanged() {
    final selection = _currentSelection();
    if (selection != _selection) {
      _selection = selection;
      if (!_nudging) {
        for (final MapEntry(:key, value: node) in _focus.entries) {
          if (node.hasFocus && !_owns(key)) node.unfocus();
        }
      }
    }
    final layers = widget.controller.layers;
    if (!identical(_layers, layers)) {
      _layers = layers;
      _pruneFocus();
    }
  }

  bool _owns(_FocusKey key) {
    final controller = widget.controller;
    final selected = controller.selected;
    if (selected == null) return false;
    // The leader's own bar and its group bar share an id. Only the one that
    // matches the group or member selection takes the arrow keys. A group is
    // selected through any of its members.
    if (controller.groupSelected != (key.part == _Part.group)) return false;
    if (key.part == _Part.group) {
      final group = controller.layers
          .where((layer) => layer.id == key.id)
          .firstOrNull
          ?.groupId;
      return group != null && group == selected.groupId;
    }
    return selected.id == key.id && key.span == _selectedSpan();
  }

  void _releaseBars() {
    for (final node in _focus.values) {
      if (node.hasFocus) node.unfocus();
    }
  }

  void _pruneFocus() {
    final ids = {for (final layer in widget.controller.layers) layer.id};
    final stale = [
      for (final key in _focus.keys)
        if (!ids.contains(key.id)) key,
    ];
    if (stale.isEmpty) return;
    final nodes = [for (final key in stale) _focus.remove(key)!];
    // Release a deleted layer's handle now. Once it leaves the tree, focus
    // would otherwise return to a handle focused earlier.
    for (final node in nodes) {
      if (node.hasFocus) node.unfocus();
    }
    // Their handles leave the tree in the next build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in nodes) {
        node.dispose();
      }
    });
  }

  // Holds show their length on the ruler, not their source interval. Only
  // the right edge changes that length, so the left edge moves the hold.
  bool _holds(Caption layer) {
    final timing = layer.timing;
    return timing != null &&
        (timing.kind == TimeKind.pause ||
            timing.kind == TimeKind.freezeFrame &&
                !layer.bypassed &&
                widget.controller.timeMap.includes(layer));
  }

  Caption _adjust(_TrackRow row, _Part part, Duration delta, PauseRoll? roll) {
    final layer = row.editable;
    final timing = row.isGroup ? null : layer.timing;
    final pause = timing?.kind == TimeKind.pause;
    if (roll != null) {
      final start = roll.sourceAt(row.layer.start + delta);
      return layer.copyWith(start: start, end: start + TimeKind.pause.duration);
    }
    if (part == _Part.span || part == _Part.group) {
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

  // Edges show their boundary frame. A moved bar shows the layer after its
  // entrance motion, where a fade or pop is fully visible.
  void _seek(Caption layer, _Part part) => widget.onSeek(
    part == _Part.span
        ? layer.restPosition
        : _previewTime(
            layer,
            part != _Part.end,
            widget.frameRate,
            widget.controller.timeMap,
          ),
  );

  // A click inside the selected bar moves the playhead to that point. [x]
  // is measured from the start of the track.
  void _seekAt(Caption layer, double x, double trackWidth) => widget.onSeek(
    clampTimelinePosition(
      _window.timeAt(x / trackWidth),
      layer.start,
      _previewTime(layer, false, widget.frameRate, widget.controller.timeMap),
    ),
  );

  /// A keyboard step edits the selected layer, then keeps its handle in
  /// view and focused, even when a replay pass becomes its own layer.
  void _nudge(_TrackRow row, _Part part, Caption next, int direction) {
    _nudging = true;
    try {
      if (!_activate(row, part)) return;
      _apply(next, part);
    } finally {
      _nudging = false;
    }
    final selected = widget.controller.selected;
    if (selected == null) return;
    final group = part == _Part.group;
    final key = (
      id: selected.id,
      part: part,
      span: group ? 0 : _selectedSpan(),
    );
    // Measure against the rebuilt ruler: a hold step changes its length.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.controller.selected?.id != key.id) return;
      _revealStep(part, direction);
      _refocus(key, retry: true);
    });
  }

  void _revealStep(_Part part, int direction) {
    final controller = widget.controller;
    final group = part == _Part.group;
    final span = controller.timelineSpan(controller.selected!);
    final start = (group ? controller.timelineGroupStart : null) ?? span.start;
    final end = (group ? controller.timelineGroupEnd : null) ?? span.end;
    if (part == _Part.start) {
      _reveal(start);
    } else if (part == _Part.end) {
      _reveal(end);
    } else if (end - start <= _window.span) {
      _reveal(direction > 0 ? end : start);
    } else if (!_window.intersects(start, end)) {
      _reveal(start);
    }
  }

  // A handle that was out of view is mounted again after the view pans.
  void _refocus(_FocusKey key, {bool retry = false}) {
    if (!mounted) return;
    final node = _focus[key];
    if (node == null || node.hasFocus) return;
    if (node.context != null) return node.requestFocus();
    if (!retry) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _refocus(key));
  }

  void _reveal(Duration time) {
    final pan = widget.onPan;
    final window = _window;
    if (pan == null || window.containsTime(time)) return;
    final margin = window.span ~/ 10;
    pan(
      window.pan(
        time < window.start
            ? time - margin - window.start
            : time + margin - window.end,
        widget.controller.timelineDuration,
      ),
    );
  }

  // Pixels per tick. The view follows the drag direction and moves faster
  // the closer the pointer gets to the end of the track.
  double _panSpeed(PointerEvent event, double dx) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return 0;
    final x =
        box.globalToLocal(event.position).dx -
        CaptionTimeline.labelWidth -
        ClipTimeline.trackInset;
    final right = _trackWidth - _panZone;
    if (dx > 0 && x > right) {
      return _panStep * ((x - right) / _panZone).clamp(.1, 1.0);
    }
    if (dx < 0 && x < _panZone) {
      return -_panStep * ((_panZone - x) / _panZone).clamp(.1, 1.0);
    }
    return 0;
  }

  void _followPointer(PointerEvent event, double dx) {
    if (widget.onPan == null || _panSpeed(event, dx) == 0) {
      _stopAutoPan();
    } else {
      _autoPan ??= Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _autoPanTick(),
      );
    }
  }

  void _autoPanTick() {
    final drag = _drag;
    final event = _lastMove;
    final pan = widget.onPan;
    if (!mounted ||
        drag == null ||
        event == null ||
        pan == null ||
        !widget.controller.gestureActive) {
      return _stopAutoPan();
    }
    final speed = _panSpeed(event, event.position.dx - drag.x);
    if (speed == 0) return _stopAutoPan();
    final window = drag.window;
    final next = window.pan(
      window.span * (speed / _trackWidth),
      widget.controller.timelineDuration,
    );
    // At either end of the recording. The next pointer move tries again.
    if (next == window) return _stopAutoPan();
    _followView(next);
    pan(next);
    _move(event, _trackWidth);
  }

  /// The view panned during a drag. Keep pixels per second and keep the
  /// grabbed bar under the pointer, which now rests on other footage.
  void _followView(TimelineWindow next) {
    final drag = _drag;
    if (drag == null ||
        next == drag.window ||
        next.span != drag.window.span ||
        drag.window.span <= Duration.zero) {
      return;
    }
    final shift = next.start - drag.window.start;
    _drag = (
      pointer: drag.pointer,
      device: drag.device,
      part: drag.part,
      row: drag.row,
      roll: drag.roll,
      x:
          drag.x -
          _trackWidth * shift.inMicroseconds / drag.window.span.inMicroseconds,
      seekOnTap: drag.seekOnTap,
      window: next,
    );
  }

  void _stopAutoPan() {
    _autoPan?.cancel();
    _autoPan = null;
  }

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
          // Like a single time edit, a group stops at the next time edit.
          final moved = widget.controller.moveGroup(
            next.start,
            timeline: true,
            stopAtEdits: true,
            onConflict: (other) {
              if (_drag == null) {
                _showConflict(other);
              } else {
                _blockedBy = other;
              }
            },
            // Holding an arrow key on a group bar is one undo step.
            coalesceKey: (_Part.group, next.groupId),
          );
          if (!moved) return;
        } else if (part == _Part.span && next.timing?.kind == TimeKind.pause) {
          widget.controller.movePause(next.start, coalesceKey: part);
        } else {
          widget.controller.update(
            _storePosition(widget.controller, next),
            coalesceKey: part,
          );
        }
        _seek(
          part == _Part.group
              ? next.copyWith(start: widget.controller.timelineGroupStart)
              : widget.controller.timelineSpan(widget.controller.selected!),
          part,
        );
      });

  /// Clears the drag of this timeline and returns it. Every way a drag ends
  /// comes through here: pointer up, pointer cancel, Esc, a lost pointer, a
  /// new controller and dispose. The callers then end the gesture the bar
  /// began, so it can never block autosave or the shortcuts.
  _BarDrag? _stopDrag() {
    _stopAutoPan();
    final drag = _drag;
    if (drag == null) return null;
    _drag = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_watchPointer);
    return drag;
  }

  /// Keeps what the drag changed, on pointer up or when its pointer went
  /// missing.
  void _finishDrag() {
    if (_stopDrag() == null) return;
    // A drag back to its origin commits no change and sends no controller
    // notification. Hide the readout anyway.
    setState(() {});
    widget.controller.endGesture();
  }

  /// A bar removed or handed a new controller during its drag still ends
  /// the gesture it began. Listeners rebuild then, so wait until the tree
  /// is unlocked. A disposed controller has no gesture left to end.
  void _finishDragLater(CaptionController controller) {
    if (_stopDrag() == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => controller.endGesture(),
    );
  }

  /// The window can lose the mouse during a drag, for example to Alt+Tab
  /// with the button held, and then no up or cancel arrives. The next hover
  /// or press of the same mouse shows the button was released.
  void _watchPointer(PointerEvent event) {
    final drag = _drag;
    if (drag == null ||
        event.kind != PointerDeviceKind.mouse ||
        event.device != drag.device) {
      return;
    }
    if (event is PointerHoverEvent ||
        event is PointerDownEvent && event.pointer != drag.pointer) {
      _finishDrag();
    }
  }

  /// Puts the layers back where the drag found them.
  void _cancel() {
    final drag = _stopDrag();
    final controller = widget.controller;
    if (drag == null || !controller.gestureActive) return;
    // The bar began this gesture. Release it even when the selection moved.
    if (!widget.enabled || !_selected(drag.row)) {
      return controller.cancelGesture();
    }
    controller.withTimelineSeek(controller.cancelGesture);
    _seek(drag.row.layer, drag.part);
  }

  /// The playhead, the video's start and end, and the edges of every other
  /// layer, including time edits. Measured when the drag starts, before the
  /// playhead follows the dragged edge.
  List<_SnapTarget> _snapTargets(_TrackRow row) {
    final l10n = context.l10n;
    final controller = widget.controller;
    final trim = widget.selection ?? fullTimeline(widget.duration);
    final group = row.isGroup ? row.layer.groupId : null;
    final targets = <_SnapTarget>[
      (time: widget.position, label: l10n.timelineSnapPlayhead, playhead: true),
      (time: trim.start, label: l10n.timelineSnapVideoStart, playhead: false),
      (time: trim.end, label: l10n.timelineSnapVideoEnd, playhead: false),
      for (final layer in controller.layers)
        if (layer.id != row.source.id &&
            (group == null || layer.groupId != group))
          for (final span in controller.timeMap.timelineSpans(layer))
            for (final time in [span.start, span.end])
              (
                time: time,
                label: l10n.timelineSnapLayer(layerFullName(context, layer)),
                playhead: false,
              ),
    ];
    if (!row.isGroup && row.source.timing?.kind == TimeKind.pause) {
      // Both shared cuts move with a pause. On narrow bars the opposite
      // edge can also be within snap range. The resumed edit may start
      // one recording tick past the hold.
      targets.removeWhere(
        (target) =>
            (target.time - row.layer.start).abs() <= TimeKind.pause.duration ||
            (target.time - row.end).abs() <= TimeKind.pause.duration,
      );
    }
    return targets;
  }

  /// Selecting, dragging or clicking an edge puts the playhead on that edge,
  /// or one frame before an end. Snapping an edge to it would hold the edge
  /// in place or pull it back by a frame.
  bool _onOwnEdge(_SnapTarget target, Duration edge) {
    if (!target.playhead) return false;
    final rate = widget.frameRate;
    final fps = rate != null && rate.isFinite && rate > 0 ? rate : 30.0;
    final frame = Duration(
      microseconds: (Duration.microsecondsPerSecond / fps).ceil(),
    );
    return (target.time - edge).abs() <= frame;
  }

  /// A snapped edge can still stop short of its target, for example at the
  /// end of a sound or at the next time edit. Then no guide is shown.
  void _keepReachedSnap(_Part part) {
    final target = _snapped;
    final controller = widget.controller;
    final selected = controller.selected;
    if (target == null || selected == null) return;
    final span = controller.timelineSpan(selected);
    final group = part == _Part.group;
    final start = (group ? controller.timelineGroupStart : null) ?? span.start;
    final end = (group ? controller.timelineGroupEnd : null) ?? span.end;
    const tolerance = Duration(milliseconds: 1);
    bool at(Duration edge) => (edge - target.time).abs() < tolerance;
    final reached = switch (part) {
      _Part.start => at(start),
      _Part.end => at(end),
      _Part.span || _Part.group => at(start) || at(end),
    };
    if (!reached) _snapped = null;
  }

  /// Moves a pointer delta onto the nearest snap target within reach, or
  /// otherwise onto a video frame. Sounds may start between frames.
  Duration _snap(
    _TrackRow row,
    _Part part,
    Duration requested,
    TimelineWindow window,
    double trackWidth,
  ) {
    _snapped = null;
    final pause = !row.isGroup && row.source.timing?.kind == TimeKind.pause;
    if (pause && requested == Duration.zero) return Duration.zero;
    final edges = switch (part) {
      _Part.start => [row.layer.start],
      _Part.end => [row.end],
      _Part.span || _Part.group => [row.layer.start, row.end],
    };
    if (!HardwareKeyboard.instance.isAltPressed && trackWidth > 0) {
      final reach = window.span * (_snapDistance / trackWidth);
      Duration? best;
      for (final edge in edges) {
        for (final target in _targets) {
          if (_onOwnEdge(target, edge)) continue;
          final delta = target.time - edge;
          final distance = (delta - requested).abs();
          if (distance > reach ||
              best != null && distance >= (best - requested).abs()) {
            continue;
          }
          best = delta;
          _snapped = target;
        }
      }
      if (best != null) return best;
    }
    if (!row.isGroup && row.source.isSound) return requested;
    final edge = edges.first;
    return widget.controller.timeMap.nearestFrame(
          edge + requested,
          widget.frameRate,
        ) -
        edge;
  }

  void _move(PointerEvent event, double trackWidth) {
    final drag = _drag;
    if (drag == null || event.pointer != drag.pointer) return;
    // Undo can finish the gesture while the pointer is still down.
    if (!widget.controller.gestureActive) {
      _stopDrag();
      return;
    }
    // A group drag keeps going whichever member stands for the group, the
    // same identity the bar was selected with.
    final current = widget.controller.selected;
    if (!widget.enabled || !_selected(drag.row)) {
      _cancel();
      return;
    }
    _lastMove = event;
    _trackWidth = trackWidth;
    final dx = event.position.dx - drag.x;
    // On long videos even a one-pixel wobble can mean multiple seconds.
    if (!_moved && dx.abs() < 3) return;
    // Near the end of the track the view pans at the same scale.
    _followPointer(event, dx);
    // Keep a grip on the bar while dragging outside a zoomed viewport. The
    // view pans instead, also for the right edge of a time edit.
    final origin = drag.row.layer.start;
    final window = drag.window;
    final snapped = _snapped;
    final requested = _snap(
      drag.row,
      drag.part,
      window.span * (dx / trackWidth),
      window,
      trackWidth,
    );
    const us = Duration(microseconds: 1);
    final upper = drag.part == _Part.end
        ? window.end - drag.row.end
        : window.end - origin - us;
    // A longer hold makes the ruler longer, so the view cannot pan to it.
    // When the view already shows the end of the ruler, a hold's right edge
    // may follow the pointer past it.
    final grows =
        drag.part == _Part.end &&
        !drag.row.isGroup &&
        _holds(drag.row.editable) &&
        window.end >= _dragDuration &&
        requested > upper;
    final delta = grows
        ? requested
        : clampTimelinePosition(
            requested,
            drag.part == _Part.start
                ? window.start - origin
                : window.start - drag.row.end + us,
            upper,
          );
    final next = _adjust(drag.row, drag.part, delta, drag.roll);
    final blocked = _blockedBy;
    _blockedBy = null;
    // The guide follows Alt and the snap target even when nothing moves.
    void unchanged() {
      _keepReachedSnap(drag.part);
      if (_moved && _snapped != snapped) setState(() {});
    }

    // A drag that cannot move the layer, such as the end of a cut sound
    // against the end of the video, changes nothing.
    if (!_moved && next.unmoved(drag.row.editable) == drag.row.editable) {
      return unchanged();
    }
    if (drag.part != _Part.group &&
        current != null &&
        current == _storePosition(widget.controller, next).unmoved(current)) {
      return unchanged();
    }
    _moved = true;
    _dragPoint = (context.findRenderObject() as RenderBox).globalToLocal(
      event.position,
    );
    _apply(next, drag.part);
    _keepReachedSnap(drag.part);
    // Say which edit stops the group as soon as it is blocked.
    if (_blockedBy case final other? when other.id != blocked?.id) {
      _showConflict(other);
    }
  }

  @override
  Widget build(BuildContext context) {
    _window = TimelineViewport.of(context, widget.duration);
    // Shift+wheel can pan the view during a drag. The bar follows the
    // pointer onto the footage it now rests on.
    if (_drag case final drag?
        when drag.window != _window && drag.window.span == _window.span) {
      _followView(_window);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _drag == null) return;
        if (_lastMove case final event?) _move(event, _trackWidth);
      });
    }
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
          onSelectGroup: _selectGroup,
          track: _track,
          snap: current == null ? null : _snapped,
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
    // Handles of touching passes meet at the shared boundary. Others may
    // reach as far as the ends of the track.
    final total = width + 2 * inset;
    double boundary(int i) => i < 0
        ? 0
        : i + 1 >= row.spans.length
        ? total
        : ((x(row.spans[i].end) + x(row.spans[i + 1].start)) / 2).clamp(
            0.0,
            total,
          );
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
            if (_window.intersects(span.start, span.end) ||
                _Part.values.any(
                  (part) => _focused(_TrackRow(row.source, row.spans, i), part),
                ))
              ..._controls(
                i == 0 ? row : _TrackRow(row.source, row.spans, i),
                x,
                width,
                accent,
                low: boundary(i - 1),
                high: boundary(i),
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
    Color accent, {
    double low = 0,
    double high = double.infinity,
  }) {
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
    // Pause has one grip. Keep it visible and grabbable even on the
    // shortest bars, with the left side and center available to move.
    final grip = layer.timing?.kind == TimeKind.pause
        ? math.min(5.0, body * .4)
        : math.min(5.0, (body - 8).clamp(0.0, width) / 2);
    final visible = _window.intersects(layer.start, row.end);
    if (row.isGroup) {
      return [
        _control(
          row,
          _Part.group,
          start,
          body,
          width,
          accent,
          hidden: !visible,
        ),
      ];
    }
    final startVisible = _window.containsTime(layer.start);
    final endVisible = _window.containsTime(row.end);
    final hold = _holds(row.source);
    // Handles reach past the bar to be easy to grab. Next to a touching
    // pass or the end of the track, they reach further inside instead.
    final before = (start - math.max(0.0, low)).clamp(0.0, _reach);
    final after = (math.min(high, width + 2 * inset) - end).clamp(0.0, _reach);
    double inner(double outer) =>
        grip +
        math.min(
          math.min(4.0, _reach - outer),
          math.max(0.0, (body - 2 * grip) / 3),
        );
    final startInner = inner(before);
    final endInner = inner(after);
    var spanLeft = !startVisible
        ? start
        : hold
        ? start - before
        : start + startInner;
    var spanRight = endVisible ? end - endInner : end;
    // A short bar keeps a comfortable middle, and its edges move outward
    // to stay easy to grab.
    final short = _minBody - (spanRight - spanLeft);
    if (short > 0) {
      spanLeft = math.max(start - before, spanLeft - short / 2);
      spanRight = math.min(end + after, spanRight + short / 2);
    }
    // A touching pass leaves no room outside this edge, and the middle must
    // not take all of what is inside. Keep a strip for the edge handle. A
    // pass between two touching passes shares its room in three.
    final first = math.max(0.0, low);
    final last = math.min(high, width + 2 * inset);
    final strip = math.min(_minStrip, (last - first) / 3);
    if (low > 0 && !hold && startVisible) {
      spanLeft = math.max(spanLeft, first + strip);
    }
    if (high < width + 2 * inset && endVisible) {
      spanRight = math.min(spanRight, last - strip);
    }
    final startLeft = math.max(
      first,
      math.min(start - before, spanLeft - _minEdge),
    );
    final endRight = math.min(
      last,
      math.max(end + after, spanRight + _minEdge),
    );
    // A focused handle stays mounted out of view to keep keyboard focus.
    return [
      if (visible) _paint(row, start, body, grip, accent),
      if (!hold && (startVisible || _focused(row, _Part.start)))
        _control(
          row,
          _Part.start,
          startLeft,
          math.max(0.0, spanLeft - startLeft),
          width,
          accent,
          hidden: !startVisible,
        ),
      if (visible || _focused(row, _Part.span))
        _control(
          row,
          _Part.span,
          spanLeft,
          math.max(0.0, spanRight - spanLeft),
          width,
          accent,
          hidden: !visible,
        ),
      if (endVisible || _focused(row, _Part.end))
        _control(
          row,
          _Part.end,
          spanRight,
          math.max(0.0, endRight - spanRight),
          width,
          accent,
          hidden: !endVisible,
        ),
    ];
  }

  /// Paint with the ruler's mapping. Handles may reach past the bar to be
  /// easy to grab, but the bar, its grips and its waveform stay inside the
  /// interval.
  Widget _paint(
    _TrackRow row,
    double left,
    double width,
    double grip,
    Color accent,
  ) {
    final layer = row.layer;
    final startVisible = _window.containsTime(layer.start);
    final endVisible = _window.containsTime(row.end);
    FocusNode node(_Part part) =>
        _node((id: layer.id, part: part, span: row.index));
    final start = node(_Part.start);
    final span = node(_Part.span);
    final end = node(_Part.end);
    return Positioned(
      key: ValueKey(('bar', row.index)),
      left: left,
      width: width,
      top: 3,
      bottom: 3,
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([start, span, end]),
          builder: (context, _) {
            final theme = Theme.of(context);
            // Every play of a repeated layer is selected, because editing one
            // changes them all. The clicked play keeps the stronger outline.
            final related = _selected(row);
            final roll = _moved ? _drag?.roll : null;
            final movingStart = roll?.right.id == layer.id;
            final movingEnd = roll?.left.id == layer.id;
            final highlighted = related || movingStart || movingEnd;
            final active =
                related &&
                (row.spans.length == 1 ||
                    widget.controller.selectedSpanIndex == row.index);
            // Muted, hidden and bypassed layers keep their color and edges
            // but lose most of the fill under a hatch.
            final off = row.off(context) != null;
            const radius = Radius.circular(4);
            final shape = BorderRadius.horizontal(
              left: startVisible ? radius : Radius.zero,
              right: endVisible ? radius : Radius.zero,
            );
            Widget handle(bool left, bool focused) => Positioned(
              left: left ? 0 : null,
              right: left ? null : 0,
              width: focused ? math.max(grip, 2.0) : grip,
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: focused ? theme.textColorPrimary : accent,
                  borderRadius: BorderRadius.horizontal(
                    left: left ? radius : Radius.zero,
                    right: left ? Radius.zero : radius,
                  ),
                ),
                child: Center(
                  child: Container(
                    width: math.min(2.0, grip),
                    height: 12,
                    color: focused ? accent : theme.colorScheme.onPrimary,
                  ),
                ),
              ),
            );

            return Stack(
              key: ValueKey(('layer-bar', layer.id, row.index)),
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: accent.withValues(
                      alpha: off
                          ? (related ? .2 : .08)
                          : (highlighted ? .45 : .2),
                    ),
                    borderRadius: shape,
                  ),
                ),
                if (off)
                  ClipRRect(
                    key: const ValueKey('layer-off'),
                    borderRadius: shape,
                    child: CustomPaint(painter: _OffHatch(accent)),
                  ),
                ?_waveform(layer, accent),
                if (row.source.timing?.kind != TimeKind.pause &&
                    startVisible &&
                    (grip > 0 || start.hasFocus || movingStart))
                  handle(true, start.hasFocus || movingStart),
                if (endVisible && (grip > 0 || end.hasFocus || movingEnd))
                  handle(false, end.hasFocus || movingEnd),
                _barLabel(row, width - 2 * grip),
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: shape,
                    border: Border.all(
                      color: related ? theme.textColorPrimary : accent,
                      width: active ? 2 : 1,
                    ),
                  ),
                ),
                if (span.hasFocus)
                  Positioned.fill(
                    left: -2,
                    right: -2,
                    top: -2,
                    bottom: -2,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: theme.textColorPrimary,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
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
      (widget.onScrub ?? widget.onSeek)(_window.timeAt(point.dx / width));
    }

    // Only the exposed track can start scrubbing. Dragging across the bar
    // after that keeps seeking, and vertical swipes go to the scroll view.
    // A bar handle no longer takes the arrow keys after a click here.
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: Listener(
        onPointerDown: (_) => _releaseBars(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: (event) => seek(event.localPosition),
          onHorizontalDragStart: (event) => seek(event.localPosition),
          onHorizontalDragUpdate: (event) => seek(event.localPosition),
          child: background,
        ),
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

  void _selectGroup(Caption leader) {
    if (!widget.enabled || _drag != null) return;
    if (widget.onSelectGroup case final select?) return select(leader);
    final controller = widget.controller;
    controller.selectGroup(leader.id);
    final start = controller.timelineGroupStart;
    final end = controller.timelineGroupEnd;
    if (start == null || end == null || controller.timelineSeekPending) return;
    final position = widget.position;
    widget.onSeek(position >= start && position < end ? position : start);
  }

  bool _selected(_TrackRow row) {
    final controller = widget.controller;
    final selected = controller.selected;
    if (selected == null || controller.groupSelected != row.isGroup) {
      return false;
    }
    // Any member can stand for a selected group, for example the one the
    // Fun panel picks.
    return row.isGroup
        ? selected.groupId != null && selected.groupId == row.layer.groupId
        : selected.id == row.layer.id;
  }

  bool _activate(_TrackRow row, _Part part) {
    final controller = widget.controller;
    if (_selected(row) &&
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
    return _selected(row);
  }

  void _menu(_TrackRow row, _Part part, Offset globalPosition) {
    final open = widget.onContextMenu;
    if (open != null && widget.enabled && _drag == null) {
      if (_activate(row, part)) open(globalPosition);
    }
  }

  Widget _control(
    _TrackRow row,
    _Part part,
    double left,
    double width,
    double trackWidth,
    Color accent, {
    bool hidden = false,
  }) {
    final layer = row.layer;
    final key = (id: layer.id, part: part, span: row.index);
    final l10n = context.l10n;
    final labels = _labels(context, layer);
    final enabled = widget.enabled;
    final span = part == _Part.span || part == _Part.group;
    String describe(String action) =>
        '$action · ${layerFullName(context, layer)}';
    final label = switch (part) {
      _Part.start => describe(labels.start),
      _Part.end => describe(labels.end),
      _Part.span => describe(labels.move),
      _Part.group => l10n.layerGroupMove(layer.groupName!),
    };
    final position = part == _Part.end ? layer.end : layer.start;
    final original = row.editable;
    final roll = part == _Part.span && original.timing?.kind == TimeKind.pause
        ? widget.controller.pauseRoll(original.id)
        : null;
    // Every bar shows on the ruler, time edits included, so every bar
    // steps on the ruler's frames, like its drag and the playhead. An edge
    // can lie between two frames, such as a Pause added at a playhead
    // between them, or a few microseconds off its frame, like a speed
    // edit's end, see _sourceEnd. It steps from the frame where it switches
    // the picture, so each press adds or removes one frame.
    Caption step(int direction) {
      final map = widget.controller.timeMap;
      final from = map.edgeFrame(position, widget.frameRate);
      final target = map.stepVideoFrame(from, widget.frameRate, direction);
      return _adjust(row, part, target - position, roll);
    }

    final increased = step(1);
    final decreased = step(-1);
    // A step that cannot move the layer, such as Right on a cut sound at the
    // end of the video, is not offered.
    final increases = increased.unmoved(original) != original;
    final decreases = decreased.unmoved(original) != original;
    void apply(Caption next) {
      if (_activate(row, part)) _apply(next, part);
    }

    String value(Caption change) {
      final clock = VideoClock.of(widget.controller);
      final left = clock.show(
        roll?.position(change.start) ??
            layer.start + (change.start - original.start),
      );
      if (span) {
        return l10n.layerInterval(
          timecode(left),
          timecode(left + row.duration),
          formatSeconds(l10n, row.duration),
        );
      }
      if (part == _Part.start) return timecode(left);
      if (change == original) return clock.format(row.end);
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

    // Screen readers hear which play of a repeated layer this bar is, and
    // whether the layer is switched off.
    final states = [
      if (!row.isGroup && row.spans.length > 1)
        l10n.layerPlay(row.index + 1, row.spans.length),
      ?row.off(context)?.label,
    ];
    String spoken(Caption change) => [value(change), ...states].join(', ');

    return Positioned(
      key: ValueKey((part, row.index)),
      left: left,
      // A hidden handle keeps keyboard focus but takes no room or clicks.
      width: hidden ? 0 : width,
      top: 0,
      bottom: 0,
      child: Focus(
        focusNode: _node(key),
        canRequestFocus: enabled,
        skipTraversal: hidden,
        includeSemantics: false,
        onKeyEvent: (node, event) {
          if (!enabled || event is KeyUpEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.escape && _drag != null) {
            _cancel();
            return KeyEventResult.handled;
          }
          if (isContextMenuKey(event) && widget.onContextMenu != null) {
            final box = node.context?.findRenderObject();
            if (box is RenderBox && box.hasSize) {
              _menu(row, part, box.localToGlobal(box.size.center(Offset.zero)));
            }
            return KeyEventResult.handled;
          }
          final direction = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowLeft => -1,
            LogicalKeyboardKey.arrowRight => 1,
            _ => 0,
          };
          if (direction == 0 || _drag != null) return KeyEventResult.ignored;
          if (_owns(key)) {
            _nudge(row, part, direction > 0 ? increased : decreased, direction);
          } else {
            // Tab can focus a bar that is not selected. The first press
            // selects it, so a key never edits a layer the user left.
            _activate(row, part);
          }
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
                  (_selected(row) &&
                      widget.controller.selectedSpanIndex == row.index);
              if (!_activate(row, part)) return;
              focus.requestFocus();
              _moved = false;
              _blockedBy = null;
              _lastMove = null;
              _snapped = null;
              _targets = _snapTargets(row);
              _dragDuration = widget.duration;
              _trackWidth = trackWidth;
              _drag = (
                pointer: event.pointer,
                device: event.device,
                part: part,
                row: row,
                roll: roll,
                window: _window,
                x: event.position.dx,
                seekOnTap: seekOnTap,
              );
              GestureBinding.instance.pointerRouter.addGlobalRoute(
                _watchPointer,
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
              value: spoken(original),
              hint: row.isGroup ? null : labels.hint,
              increasedValue: increases ? spoken(increased) : null,
              decreasedValue: decreases ? spoken(decreased) : null,
              onIncrease: enabled && increases ? () => apply(increased) : null,
              onDecrease: enabled && decreases ? () => apply(decreased) : null,
              child: MouseRegion(
                cursor: !enabled
                    ? MouseCursor.defer
                    : span
                    ? SystemMouseCursors.move
                    : SystemMouseCursors.resizeLeftRight,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    // A new press of the mouse that began a drag means that
                    // drag lost its pointer. Keep its change and start over.
                    _watchPointer(event);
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
                    _finishDrag();
                    if (!_moved && drag.seekOnTap) {
                      if (part == _Part.span) {
                        _seekAt(
                          layer,
                          left +
                              event.localPosition.dx -
                              ClipTimeline.trackInset,
                          trackWidth,
                        );
                      } else {
                        _seek(layer, part);
                      }
                    }
                  },
                  child: GestureDetector(
                    excludeFromSemantics: true,
                    onSecondaryTapUp: widget.onContextMenu == null
                        ? null
                        : (event) => _menu(row, part, event.globalPosition),
                    child: Tooltip(
                      message: '$label · ${spoken(original)}',
                      excludeFromSemantics: true,
                      child: row.isGroup && !hidden
                          ? _bar(row, part, width, accent, focus.hasFocus)
                          : const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget? _waveform(Caption layer, Color color) {
    final id = layer.soundId;
    if (id == null) return null;
    final peaks = widget.soundPeaks?.call(id);
    if (peaks == null ||
        peaks.isEmpty ||
        layer.soundDuration <= Duration.zero) {
      return null;
    }
    return CustomPaint(
      key: ValueKey(('sound-waveform', layer.id)),
      painter: _SoundWaveform(layer, peaks, color, _window),
    );
  }

  /// Layer bars are painted under their handles by [_paint]. A group bar is
  /// a single control and paints itself.
  Widget _bar(
    _TrackRow row,
    _Part part,
    double width,
    Color accent,
    bool focused,
  ) {
    final theme = Theme.of(context);
    final active = _selected(row);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: active ? .45 : .2),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: focused || active ? theme.textColorPrimary : accent,
          width: active ? 2 : 1,
        ),
      ),
      child: _barLabel(row, width),
    );
  }

  /// A type glyph, or the glyph of an off state, and the name when there is
  /// room. The length is in the tooltip and the drag readout.
  Widget _barLabel(_TrackRow row, double width) {
    final theme = Theme.of(context);
    final layer = row.layer;
    final group = row.isGroup;
    final off = row.off(context);
    final color = off == null
        ? theme.textColorPrimary
        : theme.textColorSecondary;
    return Center(
      child: width < 22
          ? null
          : ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PunkIcon(
                      group
                          ? PunkGlyph.layers
                          : off?.glyph ?? layerGlyph(layer),
                      size: 14,
                      color: color,
                    ),
                    if (width >= 56) ...[
                      const Gap(4),
                      Flexible(
                        child: Text(
                          group
                              ? layer.groupName!
                              : layerFullName(context, layer),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.1,
                            fontWeight: FontWeight.w700,
                            color: color,
                            decoration: off == null
                                ? null
                                : TextDecoration.lineThrough,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}

/// Diagonal stripes for a muted, hidden or bypassed bar. They lean the other
/// way from the held frames on the filmstrip.
class _OffHatch extends CustomPainter {
  const _OffHatch(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stripe = Paint()
      ..color = color.withValues(alpha: .5)
      ..strokeWidth = 1.5;
    for (var x = -size.height; x < size.width; x += 7) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height, size.height),
        stripe,
      );
    }
  }

  @override
  bool shouldRepaint(_OffHatch old) => old.color != color;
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
