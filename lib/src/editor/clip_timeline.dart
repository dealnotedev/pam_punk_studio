import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../app/ui/units.dart';
import '../media/source_waveform.dart';
import 'filmstrip_layout.dart';
import 'time/time_edit.dart';
import 'time/time_map.dart';
import 'time/time_tile.dart';
import 'timeline_position.dart';
import 'timeline_waveform.dart';
import 'timeline_window.dart';

/// The layer editor supplies one window for the filmstrip and all its tracks.
/// A standalone filmstrip always shows the whole source.
class TimelineViewport extends InheritedWidget {
  const TimelineViewport({
    super.key,
    required this.window,
    this.origin = Duration.zero,
    this.onReveal,
    required super.child,
  });
  final TimelineWindow window;

  /// Ruler ticks count from here. The layer editor uses the start of the cut.
  final Duration origin;

  /// Pans the window, keeping its scale, until the time is in view.
  final ValueChanged<Duration>? onReveal;

  static TimelineWindow of(BuildContext context, Duration duration) =>
      context.dependOnInheritedWidgetOfExactType<TimelineViewport>()?.window ??
      fullTimeline(duration);

  static Duration originOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TimelineViewport>()?.origin ??
      Duration.zero;

  /// Only the layer editor counts video time. Elsewhere a filmstrip shows
  /// recording time.
  static bool countsVideo(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TimelineViewport>() != null;

  /// Dragging past the edge of a zoomed view scrolls it along.
  static void reveal(BuildContext context, Duration time) => context
      .getInheritedWidgetOfExactType<TimelineViewport>()
      ?.onReveal
      ?.call(time);

  @override
  bool updateShouldNotify(TimelineViewport oldWidget) =>
      window != oldWidget.window || origin != oldWidget.origin;
}

/// Only the timeline clock and the two marker tracks need every playback tick.
class TimelinePlayhead extends InheritedWidget {
  const TimelinePlayhead({
    super.key,
    required this.position,
    required super.child,
  });
  final Duration position;

  static Duration of(BuildContext context, Duration fallback) =>
      context
          .dependOnInheritedWidgetOfExactType<TimelinePlayhead>()
          ?.position ??
      fallback;

  @override
  bool updateShouldNotify(TimelinePlayhead oldWidget) =>
      position != oldWidget.position;
}

const _trackTop = 12.0;
const _trackBottom = 3.0;
const _filmstripHeight = 51.0;

class ClipTimeline extends StatefulWidget {
  /// Shared origin for the filmstrip, playhead and text timing row.
  static const trackInset = 9.0;
  static const waveformHeight = 22.0;
  static const baseHeight = _trackTop + _filmstripHeight + _trackBottom;

  const ClipTimeline({
    super.key,
    required this.duration,
    required this.start,
    required this.end,
    required this.position,
    required this.thumbnails,
    this.hasAudio = false,
    this.waveform,
    this.sourceMuted = false,
    required this.enabled,
    required this.onStart,
    required this.onEnd,
    required this.onSeek,
    required this.onStep,
    required this.onPreviewStart,
    required this.onPreviewEnd,
    this.onTrimBegin,
    this.onTrimEnd,
    this.onTrimCancel,
    this.onThumbnailsRequested,
    this.onEditedThumbnailsRequested,
    this.timeMap,
    this.framePositions,
    this.frameWindow,
    this.frameSize,
    this.frameRate,
    this.minimumRange = Duration.zero,
    this.stepPreview,
    this.clockOrigin,
  });

  final Duration duration;
  final Duration start;
  final Duration end;
  final Duration position;
  final List<Uint8List?> thumbnails;
  final bool hasAudio, sourceMuted;
  final SourceWaveform? waveform;
  final bool enabled;

  // Reserve space before the peaks arrive so the editor stays still.
  double get height => baseHeight + (hasAudio ? waveformHeight : 0);

  /// The recording edges already resolved on the ruler frozen at drag start.
  final ValueChanged<Duration> onStart;
  final ValueChanged<Duration> onEnd;
  final ValueChanged<Duration> onSeek;
  final void Function(TimelineTarget target, int direction) onStep;
  final VoidCallback onPreviewStart;
  final VoidCallback onPreviewEnd;
  final VoidCallback? onTrimBegin;
  final VoidCallback? onTrimEnd;
  final VoidCallback? onTrimCancel;
  final void Function(int count, TimelineWindow window)? onThumbnailsRequested;
  final void Function(List<Duration> positions, TimelineWindow window)?
  onEditedThumbnailsRequested;
  final TimeMap? timeMap;
  final List<Duration>? framePositions;
  final TimelineWindow? frameWindow;
  final ({int width, int height})? frameSize;
  final double? frameRate;
  final Duration minimumRange;

  /// Where [onStep] would move a marker, or null if it cannot move: the
  /// recording time a trim marker gets, the playhead's position on the
  /// ruler. [playhead] is where the playhead is now, which can be ahead of
  /// [position] while the video plays. Screen readers announce the result.
  /// Without it a step is one frame.
  final Duration? Function(
    TimelineTarget target,
    int direction,
    Duration playhead,
  )?
  stepPreview;

  /// Where 0:00 of the video clock sits on the ruler. A trim drag keeps the
  /// clock of the cut it started with, like the ruler, until release.
  final Duration? clockOrigin;

  Duration get origin => clockOrigin ?? start;

  @override
  State<ClipTimeline> createState() => _ClipTimelineState();
}

class _ClipTimelineState extends State<ClipTimeline> {
  static const double _edge = ClipTimeline.trackInset;
  static const double _handleWidth = 14;
  static const _maxTileWidth = 64.0;
  static const _bandHeight = 13.0;
  static const double _handleDragSlop = 3;
  static const _previewDelay = Duration(milliseconds: 200);
  static const _resizeDelay = Duration(milliseconds: 200);
  final _focusOrder = OrderedTraversalPolicy();
  (int, TimelineWindow, TimeMap?, double?)? _layoutInputs;
  FilmstripLayout? _layout;
  (int, TimelineWindow, List<Duration>?)? _request;
  late TimelineWindow _window;
  // Resizing a time edit can leave some of the ruler past the recording.
  // Only the part with footage has tiles and draggable trim margins.
  late TimelineWindow _media;
  late Duration _position;
  (List<Uint8List?>, int, ThemeData, FilmstripLayout?, TimelineWindow)?
  _tileInputs;
  (List<Duration>, List<Uint8List?>)? _previousStrip;
  Widget? _tiles;
  Timer? _resizeTimer;
  int? _pointer;
  double _pointerDownX = 0;
  double _pointerOffset = 0;
  bool _draggingHandle = false;
  late TimelineWindow _trimWindow;
  // A trim drag draws the strip and both handles on the ruler it started
  // with, so the dragged handle stays under the pointer across time edits.
  TimeMap? _trimMap;
  late ({Duration duration, Duration start, Duration end, Duration minimum})
  _trimAxis;
  VoidCallback? _cancelTrim;
  final _handles = {
    for (final target in TimelineTarget.values) target: FocusNode(),
  };
  ({Duration position, Duration edge})? _landing;
  Timer? _previewTimer;
  // A trim handle held past the end of a zoomed view keeps scrolling it.
  Timer? _edgePan;
  double _edgeX = 0;
  double _edgeWidth = 1;
  var _target = TimelineTarget.playhead;
  TimelineTarget? _focusedMarker;
  ClipTimeline? _previewFor;
  final _stepPreviews = <(TimelineTarget, int), Duration?>{};

  TimeMap? get _map => _draggingHandle ? _trimMap : widget.timeMap;
  Duration get _duration =>
      _draggingHandle ? _trimAxis.duration : widget.duration;
  Duration get _start => !_draggingHandle
      ? widget.start
      : _target == TimelineTarget.start
      ? _landing?.position ?? _trimAxis.start
      : _trimAxis.start;
  Duration get _end => !_draggingHandle
      ? widget.end
      : _target == TimelineTarget.end
      ? _landing?.position ?? _trimAxis.end
      : _trimAxis.end;

  @override
  void didUpdateWidget(ClipTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _finishPointer(canceled: true, deferCancel: true);
  }

  @override
  void dispose() {
    _finishPointer(canceled: true, deferCancel: true);
    _stopEdgePan();
    for (final handle in _handles.values) {
      handle.dispose();
    }
    _previewTimer?.cancel();
    _resizeTimer?.cancel();
    super.dispose();
  }

  int _thumbnailCountFor(double trackWidth) {
    if (_media.span <= Duration.zero) return 0;
    final size = widget.frameSize;
    final tileWidth = size == null || size.width <= 0 || size.height <= 0
        ? _maxTileWidth
        : (_filmstripHeight * size.width / size.height).clamp(
            28.0,
            _maxTileWidth,
          );
    // Keep the 32-tile budget for widescreen clips while allowing denser strips.
    final width = trackWidth.clamp(0.0, 32 * _maxTileWidth);
    final count = (width / tileWidth).round().clamp(8, 64);
    final fps = widget.frameRate;
    if (fps == null || !fps.isFinite || fps <= 0) return count;
    final frames =
        _media.span.inMicroseconds * fps / Duration.microsecondsPerSecond;
    return frames.round().clamp(1, count);
  }

  void _requestThumbnails(int count) {
    final map = _map;
    final inputs = (count, _media, map, widget.frameRate);
    if (inputs == _layoutInputs) return;
    _layoutInputs = inputs;
    if (count == 0) {
      _layout = null;
      _request = null;
      _previousStrip = null;
      _resizeTimer?.cancel();
      return;
    }
    _layout = map == null || map.plan == null
        ? null
        : FilmstripLayout(
            map,
            _media,
            count,
            widget.frameRate,
            timelineDuration: _duration,
          );
    final positions = _layout?.positions;
    if (positions == null
        ? widget.onThumbnailsRequested == null
        : widget.onEditedThumbnailsRequested == null) {
      return;
    }
    final previous = _request;
    if (previous != null &&
        previous.$1 == count &&
        previous.$2 == _media &&
        listEquals(positions, previous.$3)) {
      return;
    }
    final next = _request = (count, _media, positions);
    void request() {
      if (mounted && _request == next) {
        if (positions == null) {
          widget.onThumbnailsRequested?.call(count, next.$2);
        } else {
          widget.onEditedThumbnailsRequested?.call(positions, next.$2);
        }
      }
    }

    // Opening the export drawer animates the track through several widths.
    _resizeTimer?.cancel();
    if (previous == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => request());
    } else {
      _resizeTimer = Timer(_resizeDelay, request);
    }
  }

  void _update(double x, double trackWidth) {
    if (!widget.enabled) return;
    final pointer = (x - _edge - _pointerOffset) / trackWidth;
    final portion = pointer.clamp(0.0, 1.0);
    if (_target == TimelineTarget.playhead) {
      widget.onSeek(
        clampTimelinePosition(
          _window.timeAt(portion),
          Duration.zero,
          _duration,
        ),
      );
      return;
    }
    if (!_draggingHandle && (x - _pointerDownX).abs() < _handleDragSlop) {
      return;
    }
    if (!_draggingHandle) {
      // Trimming through time edits can change the ruler while dragging.
      // Keep the original scale and limits until this gesture finishes.
      _trimWindow = _window;
      _trimMap = widget.timeMap;
      _trimAxis = (
        minimum: widget.minimumRange,
        duration: widget.duration,
        start: widget.start,
        end: widget.end,
      );
      _handles[_target]?.requestFocus();
      _cancelTrim = widget.onTrimCancel;
      widget.onTrimBegin?.call();
    }
    _draggingHandle = true;
    _edgeX = x;
    _edgeWidth = trackWidth;
    if (pointer < 0 && _trimWindow.start > Duration.zero ||
        pointer > 1 && _trimWindow.end < _trimAxis.duration) {
      _edgePan ??= Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _panPastEdge(),
      );
    } else {
      _stopEdgePan();
    }
    final pointed = clampTimelinePosition(
      _trimWindow.timeAt(portion),
      Duration.zero,
      _trimAxis.duration,
    );
    final map = _trimMap;
    final Duration edge;
    if (map == null) {
      final bounds = timelineBounds(
        _target,
        duration: _trimAxis.duration,
        start: _trimAxis.start,
        end: _trimAxis.end,
        minimumRange: _trimAxis.minimum,
      );
      edge = clampTimelinePosition(pointed, bounds.min, bounds.max);
    } else {
      edge = trimEdgeAt(
        _target,
        pointed,
        ruler: map,
        duration: map.timelineSource(_trimAxis.duration),
        minimumRange: _trimAxis.minimum,
      );
    }
    final landing = (position: map?.timelinePosition(edge) ?? edge, edge: edge);
    if (_landing == landing) return;
    setState(() => _landing = landing);
    if (_target == TimelineTarget.start) {
      widget.onStart(edge);
    } else {
      widget.onEnd(edge);
    }
    _previewTimer?.cancel();
    _previewTimer = Timer(_previewDelay, _previewHandle);
  }

  /// Scrolls the view a little on every tick while the handle is held past
  /// its edge, faster the further out the pointer is. The handle then
  /// follows the pointer onto the footage that scrolled in.
  void _panPastEdge() {
    if (!mounted || !_draggingHandle) return _stopEdgePan();
    final pointer = (_edgeX - _edge - _pointerOffset) / _edgeWidth;
    if (pointer >= 0 && pointer <= 1) return _stopEdgePan();
    final beyond = (pointer < 0 ? -pointer : pointer - 1).clamp(.02, .25);
    final window = _trimWindow;
    final step = window.span * (beyond / 5);
    TimelineViewport.reveal(
      context,
      pointer < 0 ? window.start - step : window.end + step,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _draggingHandle && _trimWindow != window) {
        _update(_edgeX, _edgeWidth);
      }
    });
  }

  void _stopEdgePan() {
    _edgePan?.cancel();
    _edgePan = null;
  }

  void _previewHandle() {
    if (_target == TimelineTarget.start) {
      widget.onPreviewStart();
    } else if (_target == TimelineTarget.end) {
      widget.onPreviewEnd();
    }
  }

  void _finishPointer({required bool canceled, bool deferCancel = false}) {
    _stopEdgePan();
    final dragged = _draggingHandle;
    final cancel = _cancelTrim;
    _cancelTrim = null;
    _previewTimer?.cancel();
    _previewTimer = null;
    _pointer = null;
    _draggingHandle = false;
    _landing = null;
    _trimMap = null;
    // Redraw on the ruler after the trim instead of the frozen one.
    if (dragged && !deferCancel && mounted) setState(() {});
    if (dragged) {
      if (!canceled) {
        widget.onTrimEnd?.call();
      } else if (cancel != null) {
        // The editor cannot notify listeners in the middle of a rebuild.
        if (deferCancel) {
          scheduleMicrotask(cancel);
        } else {
          cancel();
        }
      }
    }
    if (canceled || !widget.enabled || _target == TimelineTarget.playhead) {
      return;
    }
    if (dragged) {
      _previewHandle();
    } else {
      widget.onSeek(
        _target == TimelineTarget.start ? widget.start : widget.end,
      );
      // A click only moved the playhead, so Left and Right step it.
      _handles[TimelineTarget.playhead]!.requestFocus();
    }
  }

  ({Duration min, Duration max}) _bounds(TimelineTarget target) =>
      timelineBounds(
        target,
        duration: widget.duration,
        start: widget.start,
        end: widget.end,
        minimumRange: widget.minimumRange,
      );

  // Trim steps can skip over a hold. Ask the owner once per configuration.
  Duration? _stepPreview(TimelineTarget target, int direction) {
    final preview = widget.stepPreview!;
    if (target == TimelineTarget.playhead) {
      return preview(target, direction, _position);
    }
    if (!identical(_previewFor, widget)) {
      _previewFor = widget;
      _stepPreviews.clear();
    }
    return _stepPreviews.putIfAbsent((
      target,
      direction,
    ), () => preview(target, direction, _position));
  }

  Widget _focusMarker(TimelineTarget target, Widget child) {
    final l10n = context.l10n;
    final (label, position) = switch (target) {
      TimelineTarget.start => (l10n.timelineStartMarker, _start),
      TimelineTarget.playhead => (l10n.timelinePlayheadMarker, _position),
      TimelineTarget.end => (l10n.timelineEndMarker, _end),
    };
    final bounds = _bounds(target);
    // The trim markers read recording time, like Start and End in recording.
    // The playhead reads video time in the layer editor, like its readout,
    // and recording time in the simple trim view.
    final video =
        target == TimelineTarget.playhead &&
        TimelineViewport.countsVideo(context);
    final origin = TimelineViewport.originOf(context);
    final map = target == TimelineTarget.playhead ? widget.timeMap : _map;
    // A trim marker reads the recording time its cut keeps, like a drag
    // commits it. At a cut that starts on a Reverse that is the Reverse's
    // start, not the frame the video shows first.
    Duration recording(Duration time) => target == TimelineTarget.playhead
        ? map?.timelineSource(time) ?? time
        : map?.trimSource(time, end: target == TimelineTarget.end) ?? time;
    String read(Duration time) =>
        timecode(video ? time - origin : recording(time));
    // A dragged trim marker reads the recording time its owner sets there.
    final landing = _draggingHandle && target == _target
        ? _landing?.edge
        : null;
    final previewed = widget.stepPreview != null && !_draggingHandle;
    // A trim step can change the ruler. Its preview is already the recording
    // time the press sets, so it is never converted with this ruler.
    final recorded = previewed && target != TimelineTarget.playhead;
    final here = recorded ? recording(position) : position;
    Duration step(int direction) {
      if (previewed) return _stepPreview(target, direction) ?? here;
      return clampTimelinePosition(
        stepTimelineFrame(position, widget.frameRate, direction),
        bounds.min,
        bounds.max,
      );
    }

    String readStep(Duration time) => recorded ? timecode(time) : read(time);
    final increased = step(1);
    final decreased = step(-1);
    final canIncrease = widget.enabled && increased > here;
    final canDecrease = widget.enabled && decreased < here;
    final order = target.index.toDouble();
    return FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: Focus(
        focusNode: _handles[target],
        includeSemantics: false,
        canRequestFocus: widget.enabled,
        onFocusChange: (focused) {
          if (focused == (_focusedMarker == target)) return;
          setState(() => _focusedMarker = focused ? target : null);
        },
        onKeyEvent: (_, event) {
          if (!widget.enabled ||
              (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
            return KeyEventResult.ignored;
          }
          if (_draggingHandle &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _finishPointer(canceled: true);
            return KeyEventResult.handled;
          }
          final direction = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowLeft => -1,
            LogicalKeyboardKey.arrowRight => 1,
            _ => 0,
          };
          if (direction == 0) return KeyEventResult.ignored;
          widget.onStep(target, direction);
          return KeyEventResult.handled;
        },
        child: Builder(
          builder: (context) => Semantics(
            container: true,
            slider: true,
            sortKey: OrdinalSortKey(order),
            enabled: widget.enabled,
            focusable: widget.enabled,
            focused: widget.enabled ? _focusedMarker == target : null,
            label: label,
            value: landing == null ? read(position) : timecode(landing),
            hint: widget.enabled ? l10n.timelineMarkerHint : null,
            onFocus: widget.enabled
                ? Focus.of(context, createDependency: false).requestFocus
                : null,
            increasedValue: canIncrease ? readStep(increased) : null,
            decreasedValue: canDecrease ? readStep(decreased) : null,
            onIncrease: canIncrease ? () => widget.onStep(target, 1) : null,
            onDecrease: canDecrease ? () => widget.onStep(target, -1) : null,
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewport = TimelineViewport.of(context, widget.duration);
    // Follow a pan of the shared ruler. A rescale waits for the release.
    if (_draggingHandle && viewport.span == _trimWindow.span) {
      _trimWindow = viewport;
    }
    _window = _draggingHandle ? _trimWindow : viewport;
    _media = _window.media(_duration);
    _position = TimelinePlayhead.of(context, widget.position);
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final cyan = theme.colorScheme.secondary;
    final accent = widget.enabled
        ? cyan
        : Color.lerp(cyan, theme.textColorDisabled, 0.55)!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = (constraints.maxWidth - _edge * 2).clamp(
          1.0,
          double.infinity,
        );
        final padding = EdgeInsets.only(
          left: _window.fraction(_media.start) * trackWidth,
          right: (1 - _window.fraction(_media.end)) * trackWidth,
        );
        final mediaWidth = trackWidth - padding.horizontal;
        final thumbnailCount = _thumbnailCountFor(mediaWidth);
        _requestThumbnails(thumbnailCount);
        final left = _edge + _window.fraction(_start) * trackWidth;
        final right = _edge + _window.fraction(_end) * trackWidth;
        final playhead = _edge + _window.fraction(_position) * trackWidth;
        final showStart = _window.containsTime(_start);
        final showEnd = _window.containsTime(_end);
        final showPosition =
            _window.containsTime(_position) && _media.containsTime(_position);
        final focusedPosition = switch (_focusedMarker) {
          TimelineTarget.start when showStart => left,
          TimelineTarget.playhead when showPosition => playhead,
          TimelineTarget.end when showEnd => right,
          _ => null,
        };
        return Semantics(
          container: true,
          explicitChildNodes: true,
          enabled: widget.enabled,
          // The selection is the part of the recording in the cut.
          label: l10n.timelineSelectionLabel(
            timecode(widget.timeMap?.trimSource(widget.start) ?? widget.start),
            timecode(
              widget.timeMap?.trimSource(widget.end, end: true) ?? widget.end,
            ),
          ),
          child: MouseRegion(
            cursor: widget.enabled
                ? SystemMouseCursors.precise
                : MouseCursor.defer,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                if (!widget.enabled || _pointer != null || event.buttons != 1) {
                  return;
                }
                final x = event.localPosition.dx;
                // The ruler band above the strip always scrubs, even when
                // the playhead sits on a handle. A handle only takes a press
                // on its own grip.
                final strip = event.localPosition.dy >= _trackTop;
                const grip = _handleWidth / 2 + 1;
                final distanceToStart = showStart && strip
                    ? (x - left).abs()
                    : double.infinity;
                final distanceToEnd = showEnd && strip
                    ? (x - right).abs()
                    : double.infinity;
                // A grip extends a few pixels past its edge. The remaining
                // empty ruler never takes focus or starts a scrub or trim.
                if (distanceToStart > grip &&
                    distanceToEnd > grip &&
                    !_media.containsTime(
                      _window.timeAt((x - _edge) / trackWidth),
                    )) {
                  return;
                }
                _pointer = event.pointer;
                _pointerDownX = x;
                // Any press on the filmstrip takes the arrow keys from a
                // layer bar. A trim grip keeps them while it is dragged.
                if (distanceToStart <= grip &&
                    distanceToStart <= distanceToEnd) {
                  _target = TimelineTarget.start;
                  _pointerOffset = x - left;
                  _handles[_target]!.requestFocus();
                } else if (distanceToEnd <= grip) {
                  _target = TimelineTarget.end;
                  _pointerOffset = x - right;
                  _handles[_target]!.requestFocus();
                } else {
                  _target = TimelineTarget.playhead;
                  _pointerOffset = 0;
                  // Left and Right then step the playhead.
                  _handles[TimelineTarget.playhead]!.requestFocus();
                  _update(x, trackWidth);
                }
              },
              onPointerMove: (event) {
                if (_pointer == event.pointer) {
                  _update(event.localPosition.dx, trackWidth);
                }
              },
              onPointerUp: (event) {
                if (_pointer != event.pointer) return;
                if (_draggingHandle) {
                  _update(event.localPosition.dx, trackWidth);
                }
                _finishPointer(canceled: false);
              },
              onPointerCancel: (event) {
                if (_pointer == event.pointer) _finishPointer(canceled: true);
              },
              child: SizedBox(
                height: widget.height,
                child: FocusTraversalGroup(
                  policy: _focusOrder,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned(
                        left: _edge,
                        right: _edge,
                        height: _trackTop,
                        child: CustomPaint(
                          painter: _TimelineRuler(
                            theme.textColorSecondary.withValues(alpha: 0.55),
                            _window,
                            TimelineViewport.originOf(context),
                          ),
                        ),
                      ),
                      _filmstrip(
                        theme,
                        accent,
                        thumbnailCount,
                        padding,
                        mediaWidth,
                      ),
                      if (padding.right > 0)
                        Positioned.fill(
                          left: _edge + trackWidth - padding.right,
                          child: const MouseRegion(
                            cursor: SystemMouseCursors.basic,
                          ),
                        ),
                      // Markers outside a zoomed view stay mounted, so a
                      // focused one keeps focus while the view follows it.
                      if (_duration > Duration.zero) ...[
                        _handle(
                          TimelineTarget.start,
                          left,
                          accent,
                          theme.textColorPrimaryInverted,
                          visible: showStart,
                        ),
                        _handle(
                          TimelineTarget.end,
                          right,
                          accent,
                          theme.textColorPrimaryInverted,
                          visible: showEnd,
                        ),
                        _playhead(playhead, theme, visible: showPosition),
                        if (widget.enabled && focusedPosition != null)
                          _focusIndicator(focusedPosition),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _filmstrip(
    ThemeData theme,
    Color accent,
    int thumbnailCount,
    EdgeInsets padding,
    double mediaWidth,
  ) {
    final left = _media.fraction(_start) * mediaWidth;
    final right = _media.fraction(_end) * mediaWidth;
    final margin = context.l10n.timelineMargin;
    final waveform = widget.waveform;
    final audioHeight = waveform == null ? 0.0 : ClipTimeline.waveformHeight;
    return Positioned.fill(
      left: _edge,
      right: _edge,
      top: _trackTop,
      bottom: _trackBottom,
      child: Container(
        padding: padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: theme.surfaceSecondary,
          borderRadius: BorderRadius.circular(6),
        ),
        foregroundDecoration: BoxDecoration(
          border: Border.all(color: theme.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumbnailCount > 0)
              Positioned.fill(
                bottom: audioHeight,
                child: _frameRow(thumbnailCount, theme),
              ),
            if (_layout case final layout? when layout.holds.isNotEmpty)
              Positioned.fill(
                bottom: audioHeight,
                child: CustomPaint(
                  painter: _HeldFrames(
                    layout.holds,
                    layout.skips,
                    _media,
                    accent,
                  ),
                ),
              ),
            if (waveform != null && mediaWidth > 0)
              Positioned(
                left: 0,
                right: 0,
                height: audioHeight,
                bottom: 3,
                child: RepaintBoundary(
                  child: Tooltip(
                    message: widget.sourceMuted
                        ? context.l10n.timelineMutedWaveform
                        : context.l10n.timelineSourceWaveform,
                    child: ColoredBox(
                      color: theme.inputBackground,
                      child: CustomPaint(
                        painter: TimelineWaveform(
                          source: waveform,
                          window: _media,
                          map: _map,
                          color: widget.sourceMuted
                              ? theme.textColorDisabled
                              : theme.layerSoundColor,
                          mutedColor: theme.textColorDisabled,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_layout case final layout?)
              for (final band in layout.bands)
                _band(band, mediaWidth, theme, accent),
            if (left > 0)
              Positioned(
                left: 0,
                width: left,
                top: 0,
                bottom: 0,
                child: Tooltip(
                  message: margin,
                  excludeFromSemantics: true,
                  child: const ColoredBox(color: Colors.black54),
                ),
              ),
            if (right < mediaWidth)
              Positioned(
                left: right,
                right: 0,
                top: 0,
                bottom: 0,
                child: Tooltip(
                  message: margin,
                  excludeFromSemantics: true,
                  child: const ColoredBox(color: Colors.black54),
                ),
              ),
            if (right > left)
              Positioned(
                left: left,
                width: right - left,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.symmetric(
                        horizontal: BorderSide(color: accent, width: 3),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Uint8List?> _frames(int count) {
    final loaded = widget.framePositions;
    final requested = _layout?.positions;
    final frames = widget.thumbnails;
    if (loaded != null && frames.isNotEmpty && frames.length != loaded.length) {
      return const [];
    }
    final window = widget.frameWindow ?? fullTimeline(widget.duration);
    final current = window == _media && listEquals(loaded, requested);
    if (current && frames.isNotEmpty && !frames.contains(null)) {
      _previousStrip = null;
      return frames;
    }

    // Reposition the previous images during the debounce and while exact
    // samples arrive. These placeholders never enter the source cache.
    List<Duration> centers(TimelineWindow view, int n) =>
        List.generate(n, (i) => view.timeAt((i + .5) / n));
    if (!window.intersects(_media.start, _media.end)) {
      _previousStrip = null;
    } else if (!current &&
        (loaded != null || requested != null) &&
        frames.isNotEmpty &&
        !frames.contains(null)) {
      _previousStrip = (loaded ?? centers(window, frames.length), frames);
    }
    final previous = _previousStrip;
    if (previous == null) return current ? frames : const [];
    final targets = requested ?? centers(_media, count);
    return [
      for (final (i, position) in targets.indexed)
        (current ? frames.elementAtOrNull(i) : null) ??
            previous.$2[_nearest(previous.$1, position)],
    ];
  }

  int _nearest(List<Duration> positions, Duration target) {
    var best = 0;
    var distance = (positions.first.inMicroseconds - target.inMicroseconds)
        .abs();
    for (var i = 1; i < positions.length; i++) {
      final delta = (positions[i].inMicroseconds - target.inMicroseconds).abs();
      if (delta < distance) {
        best = i;
        distance = delta;
      }
    }
    return best;
  }

  Widget _frameRow(int count, ThemeData theme) {
    // A playhead tick leaves the immutable snapshot, layout and colors intact.
    final inputs = (widget.thumbnails, count, theme, _layout, _media);
    if (_tileInputs != inputs) {
      _tileInputs = inputs;
      final frames = _frames(count);
      _tiles = RepaintBoundary(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List.generate(
            frames.isEmpty ? count : frames.length,
            (index) =>
                _frame(index, frames.isEmpty ? null : frames[index], theme),
          ),
        ),
      );
    }
    return _tiles!;
  }

  Widget _frame(int index, Uint8List? thumbnail, ThemeData theme) {
    return Expanded(
      flex: _layout?.widths[index] ?? 1,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: const BoxDecoration(
          border: Border(right: BorderSide(color: Colors.black26)),
        ),
        child: thumbnail == null
            ? ColoredBox(
                color: index.isEven
                    ? theme.buttonColorAlternative
                    : theme.surfaceTertiary,
              )
            : Image.memory(
                thumbnail,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
              ),
      ),
    );
  }

  String _bandLabel(TimeBand band) {
    final l10n = context.l10n;
    final edit = band.edit;
    return switch (edit.kind) {
      TimeKind.slowMotion when edit.hasVariableSpeed && edit.speed < 1 => [
        if (edit.slowCurve.enter) formatRate(l10n, 1),
        formatRate(l10n, edit.speed),
        if (edit.slowCurve.exit) formatRate(l10n, 1),
      ].reduce(l10n.timelineBandRamp),
      TimeKind.slowMotion || TimeKind.speedUp => formatRate(l10n, edit.speed),
      TimeKind.speedRamp => l10n.timelineBandRamp(
        formatRate(l10n, edit.speed),
        formatRate(l10n, edit.endSpeed),
      ),
      TimeKind.pause => l10n.timelineBandPause(formatSeconds(l10n, edit.hold)),
      TimeKind.freezeFrame => l10n.timelineBandFreeze(
        formatSeconds(l10n, edit.hold),
      ),
      TimeKind.reverse => l10n.timelineBandReverse,
      TimeKind.replay => l10n.timelineBandReplay(band.pass, band.count),
      TimeKind.boomerang => l10n.timelineBandBoomerang(band.pass, band.count),
      TimeKind.stutter => l10n.timelineBandStutter(band.pass, band.count),
    };
  }

  /// Speed and time edits are labelled above the frames they change.
  Widget _band(TimeBand band, double width, ThemeData theme, Color color) {
    final l10n = context.l10n;
    final kind = band.edit.kind;
    final left = _media.fraction(band.start) * width;
    final right = _media.fraction(band.end) * width;
    // In a zoomed view a band can start before the view. Keep its label on
    // the part that is in view.
    final hidden = left < 0 ? -left : 0.0;
    final shown = (right < width ? right : width) - left - hidden;
    final label = _bandLabel(band);
    final hold = kind.holdsFrame;
    final message = [
      l10n.timelineBandTooltip(label, timeEditHint(context, kind)),
      if (!kind.isSpeedChange) l10n.timelineBandSnap,
    ].join('\n');
    final strip = Container(
      height: _bandHeight,
      margin: const EdgeInsets.only(right: 1),
      padding: EdgeInsets.only(left: 3 + hidden, right: 3),
      alignment: Alignment.centerLeft,
      color: color.withValues(alpha: .88),
      child: shown < 20
          ? null
          : Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: TextStyle(
                color: theme.colorScheme.onSecondary,
                fontSize: 9.5,
                height: 1,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
    return Positioned(
      left: left,
      width: right - left,
      top: 3,
      // A hold explains its hatching over the whole height.
      bottom: hold ? 3 : null,
      height: hold ? null : _bandHeight,
      child: Semantics(
        container: true,
        label: message,
        child: Tooltip(
          message: message,
          excludeFromSemantics: true,
          child: ColoredBox(
            color: Colors.transparent,
            child: ExcludeSemantics(
              child: Align(alignment: Alignment.topLeft, child: strip),
            ),
          ),
        ),
      ),
    );
  }

  Widget _handle(
    TimelineTarget target,
    double x,
    Color accent,
    Color grip, {
    required bool visible,
  }) {
    return Positioned(
      key: ValueKey(target),
      left: x - _handleWidth / 2,
      width: _handleWidth,
      top: _trackTop,
      bottom: _trackBottom,
      child: _offstage(
        target,
        visible,
        MouseRegion(
          cursor: widget.enabled
              ? SystemMouseCursors.resizeLeftRight
              : MouseCursor.defer,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: accent,
              border: Border.all(color: Colors.black26),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 1, height: 15, color: grip),
                  const Gap(2),
                  Container(width: 1, height: 15, color: grip),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Hidden trim handles keep their focus but leave keyboard traversal. The
  // playhead stays reachable: a step brings it back into view.
  Widget _offstage(TimelineTarget target, bool visible, Widget child) =>
      Offstage(
        offstage: !visible,
        child: ExcludeFocus(
          excluding:
              !visible &&
              target != TimelineTarget.playhead &&
              _focusedMarker != target,
          child: _focusMarker(target, child),
        ),
      );

  Widget _playhead(double x, ThemeData theme, {required bool visible}) {
    const color = Color(0xFFF5F4FF);
    return Positioned(
      key: const ValueKey(TimelineTarget.playhead),
      left: x - _handleWidth / 2,
      width: _handleWidth,
      top: 0,
      bottom: _trackBottom,
      child: _offstage(
        TimelineTarget.playhead,
        visible,
        IgnorePointer(
          child: Stack(
            children: [
              const Positioned(
                left: (_handleWidth - 3) / 2,
                width: 3,
                top: 5,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    border: Border.symmetric(
                      vertical: BorderSide(color: Colors.black54, width: 0.75),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: (_handleWidth - 9) / 2,
                width: 9,
                height: 7,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.textColorPrimary,
                    border: Border.all(color: theme.inputBackground),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _focusIndicator(double x) => Positioned(
    key: const ValueKey('focus'),
    left: x - _handleWidth / 2 - 2,
    width: _handleWidth + 4,
    top: _focusedMarker == TimelineTarget.playhead ? 0 : _trackTop - 2,
    bottom: _trackBottom - 2,
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Colors.black),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      ),
    ),
  );
}

class _HeldFrames extends CustomPainter {
  const _HeldFrames(this.holds, this.skips, this.window, this.color);

  final List<TimelineWindow> holds;
  final List<Duration> skips;
  final TimelineWindow window;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final tint = Paint()..color = color.withValues(alpha: .15);
    final stripe = Paint()..color = color.withValues(alpha: .55);
    for (final hold in holds) {
      final left = window.fraction(hold.start) * size.width;
      final right = window.fraction(hold.end) * size.width;
      final box = Rect.fromLTRB(left, 0, right, size.height);
      canvas.save();
      canvas.clipRect(box);
      canvas.drawRect(box, tint);
      for (var x = left; x < right + size.height; x += 10) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x - size.height, size.height),
          stripe,
        );
      }
      canvas.restore();
    }
    // A Freeze & Skip resumes later footage. Mark the jump with a tick.
    final tick = Paint()..color = color;
    final outline = Paint()..color = Colors.black54;
    for (final skip in skips) {
      if (!window.containsTime(skip)) continue;
      final x = window.fraction(skip) * size.width;
      final mark = Path()
        ..moveTo(x - 1, 0)
        ..lineTo(x + 1, 0)
        ..lineTo(x + 1, size.height - 9)
        ..lineTo(x + 6, size.height - 5)
        ..lineTo(x + 1, size.height - 1)
        ..lineTo(x - 1, size.height - 1)
        ..close();
      canvas.drawPath(mark.shift(const Offset(.75, .75)), outline);
      canvas.drawPath(mark, tick);
    }
  }

  @override
  bool shouldRepaint(_HeldFrames old) =>
      old.window != window ||
      old.holds != holds ||
      old.skips != skips ||
      old.color != color;
}

class _TimelineRuler extends CustomPainter {
  const _TimelineRuler(this.color, this.window, this.origin);

  final Color color;
  final TimelineWindow window;
  final Duration origin;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final step = window.tickStep(size.width);
    final paint = Paint()..color = color;
    for (final time in window.ticks(step ~/ 4, origin: origin)) {
      final x = window.fraction(time) * size.width;
      final major = (time - origin).inMicroseconds % step.inMicroseconds == 0;
      final height = major ? 7.0 : 4.0;
      canvas.drawLine(
        Offset(x, size.height - height - 1),
        Offset(x, size.height - 1),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TimelineRuler oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.window != window ||
      oldDelegate.origin != origin;
}
