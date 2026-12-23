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
import '../../app/ui/units.dart';
import '../../media/frame_grid.dart';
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
import 'layer_timing.dart';

part 'layer_tracks.dart';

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
      hint: layer.timing!.kind.holdsFrame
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

  LayerTiming _timing(Caption source) => LayerTiming(
    controller,
    source,
    bar: controller.timelineSpan(source),
    duration: controller.timelineDuration,
    frameRate: controller.frameRate,
  );

  void _update(LayerHandle handle, Duration time) {
    // A field may blur after another row has taken the selection.
    final current = controller.selected;
    if (current == null || current.id != layer.id) return;
    final timing = _timing(current);
    final next = handle.moves ? timing.moveTo(time) : timing.trim(handle, time);
    Duration? apply() => timing.apply(controller, next, handle);
    if (onSeek == null) {
      apply();
      return;
    }
    if (controller.withTimelineSeek(apply) case final position?) {
      onSeek!(position);
    }
  }

  @override
  Widget build(BuildContext context) {
    final timing = _timing(layer);
    if (!layer.isTime) return _fields(context, timing);
    final result = timing.bar;
    final pause = timing.pause;
    final gap = timing.gap;
    final locked = timing.locked;
    final l10n = context.l10n;
    final between = gap.min > Duration.zero && gap.max < controller.duration;
    final previousInCut =
        gap.min > controller.framing.start && gap.min < controller.framing.end;
    final aligned = layer.start == gap.min;
    final theme = Theme.of(context);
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
                  bounds: timing.startBounds,
                  onChanged: (time) =>
                      _update(LayerHandle.span, timing.sourceAt(time)),
                ),
        ),
        if (!pause)
          TimeRecordingFrames(
            key: ValueKey(layer.id),
            child: _fields(context, timing),
          )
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
                  timing.roll != null && !locked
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
              onTap: controller.ready
                  ? () => _update(LayerHandle.span, gap.min)
                  : null,
            ),
          ),
      ],
    );
  }

  Widget _fields(BuildContext context, LayerTiming timing) {
    final interval = timing.original;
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
            for (final edge in [LayerHandle.start, LayerHandle.end])
              SizedBox(
                width: stack ? width : half,
                child: TimecodeField(
                  key: ValueKey((layer.id, edge, controller.selection.span)),
                  enabled: controller.ready,
                  clock: layer.isTime
                      ? VideoClock.recording
                      : VideoClock.of(controller),
                  label: layer.isTime
                      ? (edge == LayerHandle.start
                            ? context.l10n.timeSourceStart
                            : context.l10n.timeSourceEnd)
                      : (edge == LayerHandle.start ? labels.start : labels.end),
                  value: edge == LayerHandle.start
                      ? interval.start
                      : interval.end,
                  bounds: timing.bounds(edge),
                  onChanged: (time) => _update(edge, time),
                ),
              ),
          ],
        );
      },
    );
  }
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
    this.onSpeedResizeStart,
    this.onSpeedResizeEnd,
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

  /// Hold the shared view during a speed handle edit. Commit the final
  /// window only when the handle changed the edit.
  final VoidCallback? onSpeedResizeStart;
  final ValueChanged<bool>? onSpeedResizeEnd;

  /// Wheel events over a row arrive here before the list sees them, so a
  /// handler that claims one, such as Ctrl+wheel zoom, keeps the list still.
  final ValueChanged<PointerSignalEvent>? onPointerSignal;

  @override
  State<CaptionTimeline> createState() => _CaptionTimelineState();
}

typedef _FocusKey = ({int id, LayerHandle part, int span});

enum _LayerResizeLimit { recordingStart, recordingEnd, neighbor, minimum }

/// One pointer owns the bar, its original scale and snap targets, the
/// current readout and any pending auto-pan. A different drag starts clean.
final class _BarDrag {
  _BarDrag({
    required PointerDownEvent down,
    required this.part,
    required this.row,
    required this.timing,
    required this.window,
    required this.trackWidth,
    required this.duration,
    required this.seekOnTap,
    required List<_SnapTarget> targets,
  }) : pointer = down.pointer,
       device = down.device,
       x = down.position.dx {
    // The playhead can be on the edge or one frame before an exclusive
    // end after a click. Never pull that edge back to its own preview.
    final frame = framePeriod(timelineFrameRate(timing.frameRate));
    // Both shared cuts move with Pause. Its resumed edit may start one
    // recording timestamp later. Even a short hold must release both.
    if (timing.pause) {
      targets.removeWhere(
        (target) =>
            (target.time - row.layer.start).abs() <= TimeKind.pause.duration ||
            (target.time - row.end).abs() <= TimeKind.pause.duration,
      );
    }
    // Start first, then end. Ties keep the earlier candidate.
    for (final edge in [
      if (part != LayerHandle.end) row.layer.start,
      if (part != LayerHandle.start) row.end,
    ]) {
      for (final pickup in targets) {
        final target = speedResize ? _contact(pickup) : pickup;
        if (target == null) continue;
        final delta = target.time - edge;
        if (target.playhead && delta.abs() <= frame) continue;
        // A second grab can immediately pull away from a shared cut.
        if (speedResize && delta == Duration.zero) continue;
        _candidates.add((delta: delta, target: target));
      }
    }
  }

  final int pointer, device;
  final LayerHandle part;
  final _TrackRow row;
  final LayerTiming timing;
  final bool seekOnTap;
  final Duration duration;
  final _candidates = <({Duration delta, _SnapTarget target})>[];
  TimelineWindow window;
  double x, trackWidth;
  PointerEvent? lastMove;
  bool? lastAlt;
  Timer? autoPan;
  Offset? point;
  bool get moved => point != null;
  int? blockedBy;
  _SnapTarget? snapped;
  bool get speedResize => timing.speedHandle(part);
  _LayerResizeLimit? _stop;
  _LayerResizeLimit? get limit => snapped == null ? _stop : null;

  late final _bounds = timing.bounds(part);
  late final _first = timing.speedEdgeAt(part, _bounds.min);
  late final _last = timing.speedEdgeAt(part, _bounds.max);
  late final originalEdge = part == LayerHandle.start
      ? row.layer.start
      : row.end;
  late Duration _position = originalEdge;

  /// A speed change moves the footage under every later target. A join is
  /// possible where the handle and that footage meet on the *new* ruler.
  /// Project the recording edge once, then verify its identity after ripple.
  _SnapTarget? _contact(_SnapTarget target) {
    final layer = target.layer;
    if (target.playhead) {
      return target.time >= _first && target.time <= _last ? target : null;
    }
    if (layer != null && layer.isCue && target.end) {
      // A recorded cue keeps its length as its start follows the footage.
      final length = layer.end - layer.start;
      final pickup = target.time - length;
      final anchor = layer.outputTime
          ? timing.map.timelineSource(pickup)
          : layer.start;
      final fullLength = layer.uncut?.length ?? length;
      final at = pickup <= row.layer.start
          ? pickup + fullLength
          : timing.speedCueEnd(part, anchor, fullLength);
      if (at < _first || at > _last) return null;
      return _SnapTarget(at, target.label, layer: layer, end: true);
    }
    final Duration source;
    if (layer != null && !layer.outputTime) {
      source = target.end ? layer.end : layer.start;
      // Only the facing edge of the immediately adjacent reservation can
      // touch this handle. Bypassed edits reserve their ranges too.
      if (layer.isTime && target.end != (part == LayerHandle.start)) {
        return null;
      }
    } else {
      source = timing.map.timelineSource(target.time);
    }
    if (source < _bounds.min || source > _bounds.max) return null;
    return _SnapTarget(
      timing.speedEdgeAt(part, source),
      target.label,
      layer: layer,
      end: target.end,
      source: source,
    );
  }

  /// Never scroll past the last reachable handle position, even when the
  /// pointer is outside the track and the viewport still has room to pan.
  Duration panBy(Duration by) => speedResize
      ? clampTimelinePosition(by, _first - _position, _last - _position)
      : by;

  void stopAutoPan() {
    autoPan?.cancel();
    autoPan = null;
  }

  /// Follow a pan at the original scale, keeping the grabbed bar under
  /// the pointer, which now rests on other footage.
  bool follow(TimelineWindow next) {
    if (next == window ||
        next.span != window.span ||
        window.span <= Duration.zero) {
      return false;
    }
    final shift = next.start - window.start;
    x -= trackWidth * shift.inMicroseconds / window.span.inMicroseconds;
    window = next;
    return true;
  }

  /// Snap first, then keep a grip on the bar inside a zoomed viewport.
  /// The right edge of a hold can grow the ruler itself.
  Caption change(double dx, {required bool alt}) {
    final raw = window.span * (dx / trackWidth);
    final requested = _snap(raw, alt: alt);
    const us = Duration(microseconds: 1);
    final lower = part == LayerHandle.start
        ? window.start - row.layer.start
        : window.start - row.end + us;
    final upper = part == LayerHandle.end
        ? window.end - row.end
        : window.end - row.layer.start - us;
    final grows =
        part == LayerHandle.end &&
        timing.holds &&
        window.end >= duration &&
        requested > upper;
    final delta = grows
        ? requested
        : clampTimelinePosition(requested, lower, upper);
    if (speedResize) return _resize(raw, delta);
    return timing.adjust(part, delta);
  }

  Caption _resize(Duration raw, Duration delta) {
    _stop = null;
    if (raw == Duration.zero) {
      // The pickup may be between output frames, including after a ramp.
      _position = originalEdge;
      return timing.original;
    }
    final backward = raw.isNegative;
    final bound = backward ? _bounds.min : _bounds.max;
    final edge = backward ? _first : _last;
    final at = originalEdge + raw;
    final beyond = backward ? at < edge : at > edge;
    final Caption next;
    if (window.containsTime(edge) &&
        (beyond || at == edge && snapped == null)) {
      // A hard stop takes precedence over nearby magnets and frame rounding.
      snapped = null;
      next = timing.trim(part, bound);
    } else if (snapped?.source case final source?) {
      // Several source microseconds can land on one output timestamp.
      next = timing.trim(part, source);
    } else {
      next = timing.adjust(part, delta);
    }
    final left = part == LayerHandle.start;
    final source = left ? next.start : next.end;
    _position = timing.speedEdgeAt(part, source);
    if (source == bound) {
      _stop = switch (part) {
        _ when left != backward => _LayerResizeLimit.minimum,
        LayerHandle.start when source == Duration.zero =>
          _LayerResizeLimit.recordingStart,
        LayerHandle.end when source == timing.map.timelineSource(duration) =>
          _LayerResizeLimit.recordingEnd,
        _ => _LayerResizeLimit.neighbor,
      };
    }
    return next;
  }

  Duration _snap(Duration requested, {required bool alt}) {
    snapped = null;
    if ((timing.pause || speedResize) && requested == Duration.zero) {
      return Duration.zero;
    }
    if (!alt && trackWidth > 0) {
      const snapDistance = 8.0;
      final reach = window.span * (snapDistance / trackWidth);
      var closest = reach.inMicroseconds + 1;
      Duration? best;
      for (final (:target, :delta) in _candidates) {
        if (speedResize && !window.containsTime(target.time)) continue;
        final distance = (delta.inMicroseconds - requested.inMicroseconds)
            .abs();
        if (distance >= closest) continue;
        closest = distance;
        best = delta;
        snapped = target;
      }
      if (best != null) return best;
    }
    // Alt skips snap targets. Only sounds may land between frames.
    if (!row.isGroup && row.source.isSound) return requested;
    final edge = part == LayerHandle.end ? row.end : row.layer.start;
    return timing.map.nearestFrame(edge + requested, timing.frameRate) - edge;
  }

  /// A sound may run out or another edit may stop this one short.
  /// Draw a guide only for a target the bar actually reached.
  void keepReachedSnap(CaptionController controller) {
    final target = snapped;
    if (target == null) return;
    final bounds = controller.selectionBounds();
    if (bounds == null) return;
    const tolerance = Duration(milliseconds: 1);
    bool at(Duration edge) => (edge - target.time).abs() < tolerance;
    final reached = switch (part) {
      LayerHandle.start => at(bounds.start),
      LayerHandle.end => at(bounds.end),
      LayerHandle.span ||
      LayerHandle.group => at(bounds.start) || at(bounds.end),
    };
    if (!reached) {
      snapped = null;
    } else if (speedResize && target.layer != null) {
      final current = controller.layers
          .where((layer) => layer.id == target.layer!.id)
          .firstOrNull;
      if (current == null ||
          !controller.timeMap
              .timelineSpans(current)
              .any((span) => at(target.end ? span.end : span.start))) {
        snapped = null;
      }
    }
  }
}

/// A named snap position and, for a layer, the edge it refers to.
final class _SnapTarget {
  const _SnapTarget(
    this.time,
    this.label, {
    this.playhead = false,
    this.layer,
    this.end = false,
    this.source,
  });

  final Duration time;
  final String label;
  final bool playhead, end;
  final Caption? layer;
  final Duration? source;
}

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

  late TimelineWindow _window;
  PointerDownEvent? _touch;
  _BarDrag? _drag;

  // Each handle keeps its own node, so keyboard focus survives zooming,
  // panning and a replay pass that becomes a separate layer.
  final _focus = <_FocusKey, FocusNode>{};
  LayerSelection? _selection;
  List<Caption>? _layers;
  bool _nudging = false;

  @override
  void initState() {
    super.initState();
    _selection = widget.controller.selection;
    _layers = widget.controller.layers;
    widget.controller.addListener(_controllerChanged);
  }

  @override
  void didUpdateWidget(CaptionTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _touch = null;
      oldWidget.controller.removeListener(_controllerChanged);
      _finishDragLater(oldWidget.controller);
      widget.controller.addListener(_controllerChanged);
      _selection = widget.controller.selection;
      _controllerChanged();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    _finishDragLater(widget.controller);
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _node(_FocusKey key) =>
      _focus[key] ??= FocusNode(debugLabel: 'Layer bar $key');

  bool _focused(_TrackRow row, LayerHandle part) =>
      _focus[(id: row.layer.id, part: part, span: row.index)]?.hasFocus ??
      false;

  /// Arrow keys edit only the layer the user is working on. Release a
  /// handle once another layer or pass is selected.
  void _controllerChanged() {
    final selection = widget.controller.selection;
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
    if (controller.groupSelected != (key.part == LayerHandle.group)) {
      return false;
    }
    if (key.part == LayerHandle.group) {
      final group = controller.layers
          .where((layer) => layer.id == key.id)
          .firstOrNull
          ?.groupId;
      return group != null && group == selected.groupId;
    }
    return selected.id == key.id &&
        key.span == widget.controller.selection.span;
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

  void _seek(Caption layer, LayerHandle part) => widget.onSeek(
    part.preview(layer, widget.controller.timeMap, widget.frameRate),
  );

  // A click inside the selected bar moves the playhead to that point. [x]
  // is measured from the start of the track.
  void _seekAt(Caption layer, double x, double trackWidth) => widget.onSeek(
    clampTimelinePosition(
      _window.timeAt(x / trackWidth),
      layer.start,
      LayerHandle.end.preview(
        layer,
        widget.controller.timeMap,
        widget.frameRate,
      ),
    ),
  );

  /// A keyboard step edits the selected layer, then keeps its handle in
  /// view and focused, even when a replay pass becomes its own layer.
  void _nudge(
    _TrackRow row,
    LayerTiming timing,
    LayerHandle part,
    Caption next,
    int direction,
  ) {
    _nudging = true;
    try {
      if (!_activate(row, part)) return;
      final speed = timing.speedHandle(part);
      if (speed) widget.onSpeedResizeStart?.call();
      _apply(timing, next, part);
      if (speed) {
        widget.onSpeedResizeEnd?.call(
          widget.controller.selected != timing.original,
        );
      }
    } finally {
      _nudging = false;
    }
    final selected = widget.controller.selected;
    if (selected == null) return;
    final group = part == LayerHandle.group;
    final key = (
      id: selected.id,
      part: part,
      span: group ? 0 : widget.controller.selection.span,
    );
    // Measure against the rebuilt ruler: a hold step changes its length.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.controller.selected?.id != key.id) return;
      _revealStep(part, direction);
      _refocus(key, retry: true);
    });
  }

  void _revealStep(LayerHandle part, int direction) {
    final (:start, :end) = widget.controller.selectionBounds()!;
    if (part == LayerHandle.start) {
      _reveal(start);
    } else if (part == LayerHandle.end) {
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
  double _panSpeed(_BarDrag drag, PointerEvent event) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return 0;
    final x =
        box.globalToLocal(event.position).dx -
        CaptionTimeline.labelWidth -
        ClipTimeline.trackInset;
    final dx = event.position.dx - drag.x;
    final right = drag.trackWidth - _panZone;
    if (dx > 0 && x > right) {
      return _panStep * ((x - right) / _panZone).clamp(.1, 1.0);
    }
    if (dx < 0 && x < _panZone) {
      return -_panStep * ((_panZone - x) / _panZone).clamp(.1, 1.0);
    }
    return 0;
  }

  void _followPointer(_BarDrag drag, PointerEvent event) {
    if (widget.onPan == null || _panSpeed(drag, event) == 0) {
      drag.stopAutoPan();
    } else {
      drag.autoPan ??= Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _autoPanTick(drag),
      );
    }
  }

  void _autoPanTick(_BarDrag drag) {
    final event = drag.lastMove;
    final pan = widget.onPan;
    if (!mounted ||
        drag != _drag ||
        event == null ||
        pan == null ||
        !widget.controller.gestureActive) {
      return drag.stopAutoPan();
    }
    final speed = _panSpeed(drag, event);
    if (speed == 0) return drag.stopAutoPan();
    // Briefly crossing the last 24 px while lining up a speed edge should
    // not move the ruler. Dragging beyond the track scrolls immediately.
    if (drag.speedResize && speed.abs() < _panStep && drag.autoPan!.tick < 6) {
      return;
    }
    final window = drag.window;
    final by = drag.panBy(window.span * (speed / drag.trackWidth));
    if (by == Duration.zero) return drag.stopAutoPan();
    final next = window.pan(by, widget.controller.timelineDuration);
    if (!drag.follow(next)) return drag.stopAutoPan();
    pan(next);
    _move(event, drag.trackWidth);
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

  void _apply(LayerTiming timing, Caption next, LayerHandle part) =>
      widget.controller.withTimelineSeek(() {
        Caption? conflict;
        final position = timing.apply(
          widget.controller,
          next,
          part,
          coalesceKey: part,
          onConflict: (other) => conflict = other,
        );
        // Report a blocked group once while it touches the same neighbor.
        if (conflict case final other? when other.id != _drag?.blockedBy) {
          _showConflict(other);
        }
        _drag?.blockedBy = conflict?.id;
        if (position != null) widget.onSeek(position);
      });

  /// Clears the drag of this timeline and returns it. Every way a drag ends
  /// comes through here: pointer up, pointer cancel, Esc, a lost pointer, a
  /// new controller and dispose. The callers then end the gesture the bar
  /// began, so it can never block autosave or the shortcuts.
  _BarDrag? _stopDrag() {
    final drag = _drag;
    if (drag == null) return null;
    drag.stopAutoPan();
    _drag = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_watchPointer);
    return drag;
  }

  /// Keeps what the drag changed, on pointer up or when its pointer went
  /// missing.
  void _finishDrag() {
    final drag = _stopDrag();
    if (drag == null) return;
    if (drag.speedResize) {
      widget.onSpeedResizeEnd?.call(
        drag.moved && widget.controller.selected != drag.timing.original,
      );
    }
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
    if (drag.speedResize) widget.onSpeedResizeEnd?.call(false);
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
    return <_SnapTarget>[
      _SnapTarget(widget.position, l10n.timelineSnapPlayhead, playhead: true),
      _SnapTarget(trim.start, l10n.timelineSnapVideoStart),
      _SnapTarget(trim.end, l10n.timelineSnapVideoEnd, end: true),
      for (final layer in controller.layers)
        if (layer.id != row.source.id &&
            (group == null || layer.groupId != group))
          for (final span in controller.timeMap.timelineSpans(layer))
            for (final end in [false, true])
              _SnapTarget(
                end ? span.end : span.start,
                l10n.timelineSnapLayer(layerFullName(context, layer)),
                layer: layer,
                end: end,
              ),
    ];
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
    if (!widget.enabled || current == null || !_selected(drag.row)) {
      _cancel();
      return;
    }
    final alt = HardwareKeyboard.instance.isAltPressed;
    if (drag.speedResize &&
        event is PointerUpEvent &&
        drag.lastMove?.position.dx == event.position.dx &&
        drag.lastAlt == alt) {
      return;
    }
    drag.lastMove = event;
    drag.lastAlt = alt;
    if (!drag.speedResize) drag.trackWidth = trackWidth;
    final dx = event.position.dx - drag.x;
    // On long videos even a one-pixel wobble can mean multiple seconds.
    if (!drag.moved && dx.abs() < 3) return;
    final snapped = drag.snapped;
    final limit = drag.limit;
    final next = drag.change(dx, alt: alt);
    _followPointer(drag, event);
    // An edge at a limit, such as the end of a cut sound, must keep the
    // original layer intact. Its guide can still change when Alt is pressed.
    final original = drag.timing.original;
    if (!drag.moved && next.unmoved(original) == original ||
        drag.timing.unchanged(next, current)) {
      drag.keepReachedSnap(widget.controller);
      if (drag.limit != null && !drag.moved) {
        drag.point = (context.findRenderObject() as RenderBox).globalToLocal(
          event.position,
        );
      }
      if (drag.moved && (drag.snapped != snapped || drag.limit != limit)) {
        setState(() {});
      }
      return;
    }
    drag.point = (context.findRenderObject() as RenderBox).globalToLocal(
      event.position,
    );
    _apply(drag.timing, next, drag.part);
    drag.keepReachedSnap(widget.controller);
  }

  @override
  Widget build(BuildContext context) {
    _window = TimelineViewport.of(context, widget.duration);
    // Shift+wheel can pan the view during a drag. The bar follows the
    // pointer onto the footage it now rests on.
    if (_drag case final drag? when drag.follow(_window)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _drag != drag) return;
        if (drag.lastMove case final event?) _move(event, drag.trackWidth);
      });
    }
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (widget.duration <= Duration.zero) return const SizedBox.shrink();
        final controller = widget.controller;
        final drag = _drag;
        final point = drag?.point;
        final current = point != null && controller.gestureActive
            ? controller.selectionBounds()
            : null;
        final resize = current != null && drag?.speedResize == true
            ? drag
            : null;
        return _LayerTracks(
          timeline: widget,
          onSelect: _selectLayer,
          onSelectGroup: _selectGroup,
          track: _track,
          snap: current == null ? null : drag?.snapped,
          originalEdge: resize?.originalEdge,
          videoDelta: resize == null
              ? null
              : controller.timelineDuration - resize.duration,
          limitLabel: switch (resize?.limit) {
            _LayerResizeLimit.recordingStart =>
              context.l10n.timelineLimitRecordingStart,
            _LayerResizeLimit.recordingEnd =>
              context.l10n.timelineLimitRecordingEnd,
            _LayerResizeLimit.neighbor => context.l10n.timelineLimitNeighbor,
            _LayerResizeLimit.minimum => context.l10n.timelineLimitMinimum,
            null => null,
          },
          readout: point != null && current != null
              ? (point: point, start: current.start, end: current.end)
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
    final mediaEnd = x(widget.duration);
    final after = mediaEnd - x(trim.end);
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
            width: mediaEnd - inset,
            top: 3,
            bottom: 3,
            child: _trackBackground(theme, width),
          ),
          for (final (i, span) in row.spans.indexed)
            if (_window.intersects(span.start, span.end) ||
                LayerHandle.values.any(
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
          if (after > 0) _excluded(left: x(trim.end), width: after),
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
    final timing = LayerTiming(
      widget.controller,
      row.source,
      bar: row.layer,
      frameRate: widget.frameRate,
      duration: widget.duration,
      group: row.isGroup,
    );
    if (row.isGroup) {
      return [
        _control(
          row,
          timing,
          LayerHandle.group,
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
    final hold = timing.holds;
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
      if (!hold && (startVisible || _focused(row, LayerHandle.start)))
        _control(
          row,
          timing,
          LayerHandle.start,
          startLeft,
          math.max(0.0, spanLeft - startLeft),
          width,
          accent,
          hidden: !startVisible,
        ),
      if (visible || _focused(row, LayerHandle.span))
        _control(
          row,
          timing,
          LayerHandle.span,
          spanLeft,
          math.max(0.0, spanRight - spanLeft),
          width,
          accent,
          hidden: !visible,
        ),
      if (endVisible || _focused(row, LayerHandle.end))
        _control(
          row,
          timing,
          LayerHandle.end,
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
    FocusNode node(LayerHandle part) =>
        _node((id: layer.id, part: part, span: row.index));
    final start = node(LayerHandle.start);
    final span = node(LayerHandle.span);
    final end = node(LayerHandle.end);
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
            final drag = _drag;
            final roll =
                drag != null && drag.moved && drag.part == LayerHandle.span
                ? drag.timing.roll
                : null;
            final movingStart = roll?.right.id == layer.id;
            final movingEnd = roll?.left.id == layer.id;
            final highlighted = related || movingStart || movingEnd;
            final active =
                related &&
                (row.spans.length == 1 ||
                    widget.controller.selection.span == row.index);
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
      final time = _window.timeAt(point.dx / width);
      if (time <= widget.duration) (widget.onScrub ?? widget.onSeek)(time);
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
      _seekSelection();
    }
  }

  void _selectGroup(Caption leader) {
    if (!widget.enabled || _drag != null) return;
    if (widget.onSelectGroup case final select?) return select(leader);
    widget.controller.selectGroup(leader.id);
    _seekSelection();
  }

  void _seekSelection() {
    if (widget.controller.selectionPosition(widget.position) case final at?) {
      widget.onSeek(at);
    }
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

  bool _activate(_TrackRow row, LayerHandle part) {
    final controller = widget.controller;
    if (_selected(row) &&
        (row.isGroup || controller.selection.span == row.index)) {
      return true;
    }
    if (row.spans.length > 1) {
      controller.select(row.source.id, spanIndex: row.index);
    }
    void select() => (row.selectGroup ?? _selectLayer)(row.source);
    if (part == LayerHandle.end && row.source.isTime) {
      controller.withTimelineSeek(select);
    } else {
      select();
    }
    return _selected(row);
  }

  void _menu(_TrackRow row, LayerHandle part, Offset globalPosition) {
    final open = widget.onContextMenu;
    if (open != null && widget.enabled && _drag == null) {
      if (_activate(row, part)) open(globalPosition);
    }
  }

  Widget _control(
    _TrackRow row,
    LayerTiming timing,
    LayerHandle part,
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
    final span = part.moves;
    String describe(String action) =>
        '$action · ${layerFullName(context, layer)}';
    final label = switch (part) {
      LayerHandle.start => describe(labels.start),
      LayerHandle.end => describe(labels.end),
      LayerHandle.span => describe(labels.move),
      LayerHandle.group => l10n.layerGroupMove(layer.groupName!),
    };
    final original = timing.original;
    final increased = timing.step(part, 1);
    final decreased = timing.step(part, -1);
    // A step that cannot move the layer, such as Right on a cut sound at the
    // end of the video, is not offered.
    final up = timing.stepInterval(widget.controller, increased);
    final down = timing.stepInterval(widget.controller, decreased);
    String value(TimelineWindow interval) {
      final clock = VideoClock.of(widget.controller);
      final (:start, :end) = interval;
      if (!span) return clock.format(part == LayerHandle.start ? start : end);
      return l10n.layerInterval(
        clock.format(start),
        clock.format(end),
        formatSeconds(l10n, end - start),
      );
    }

    // Screen readers hear which play of a repeated layer this bar is, and
    // whether the layer is switched off.
    final states = [
      if (!row.isGroup && row.spans.length > 1)
        l10n.layerPlay(row.index + 1, row.spans.length),
      ?row.off(context)?.label,
    ];
    String spoken(TimelineWindow interval) =>
        [value(interval), ...states].join(', ');
    final current = spoken((start: timing.bar.start, end: timing.bar.end));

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
            // A group reaching its neighbor still reports the conflict.
            final next = direction > 0 ? increased : decreased;
            if (next.unmoved(original) != original) {
              _nudge(row, timing, part, next, direction);
            }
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
                      widget.controller.selection.span == row.index);
              if (!_activate(row, part)) return;
              focus.requestFocus();
              _drag = _BarDrag(
                down: event,
                part: part,
                row: row,
                timing: timing,
                window: _window,
                trackWidth: trackWidth,
                duration: widget.duration,
                targets: _snapTargets(row),
                seekOnTap: seekOnTap,
              );
              GestureBinding.instance.pointerRouter.addGlobalRoute(
                _watchPointer,
              );
              widget.controller.beginGesture();
              if (_drag!.speedResize) widget.onSpeedResizeStart?.call();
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
              value: current,
              hint: row.isGroup ? null : labels.hint,
              increasedValue: up == null ? null : spoken(up),
              decreasedValue: down == null ? null : spoken(down),
              onIncrease: enabled && up != null
                  ? () => _nudge(row, timing, part, increased, 1)
                  : null,
              onDecrease: enabled && down != null
                  ? () => _nudge(row, timing, part, decreased, -1)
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
                    if (!drag.moved && drag.seekOnTap) {
                      if (part == LayerHandle.span) {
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
                      message: '$label · $current',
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
    LayerHandle part,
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
