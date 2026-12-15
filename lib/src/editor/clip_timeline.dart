import 'dart:async';

import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import 'timeline_position.dart';

class ClipTimeline extends StatefulWidget {
  /// Shared origin for the filmstrip, playhead and text timing row.
  static const trackInset = 9.0;

  const ClipTimeline({
    super.key,
    required this.duration,
    required this.start,
    required this.end,
    required this.position,
    required this.thumbnails,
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
    this.onThumbnailCountChanged,
    this.frameSize,
    this.frameRate,
    this.minimumRange = Duration.zero,
  });

  final Duration duration;
  final Duration start;
  final Duration end;
  final Duration position;
  final List<Uint8List?> thumbnails;
  final bool enabled;
  final ValueChanged<Duration> onStart;
  final ValueChanged<Duration> onEnd;
  final ValueChanged<Duration> onSeek;
  final void Function(TimelineTarget target, int direction) onStep;
  final VoidCallback onPreviewStart;
  final VoidCallback onPreviewEnd;
  final VoidCallback? onTrimBegin;
  final VoidCallback? onTrimEnd;
  final VoidCallback? onTrimCancel;
  final ValueChanged<int>? onThumbnailCountChanged;
  final ({int width, int height})? frameSize;
  final double? frameRate;
  final Duration minimumRange;

  @override
  State<ClipTimeline> createState() => _ClipTimelineState();
}

class _ClipTimelineState extends State<ClipTimeline> {
  static const double _edge = ClipTimeline.trackInset;
  static const double _handleWidth = 14;
  static const double _trackTop = 12;
  static const double _trackBottom = 3;
  static const _filmstripHeight = 51.0;
  static const _maxTileWidth = 64.0;
  static const double _handleDragSlop = 3;
  static const _previewDelay = Duration(milliseconds: 200);
  static const _resizeDelay = Duration(milliseconds: 200);
  final _focusOrder = OrderedTraversalPolicy();
  int? _thumbnailCount;
  Timer? _resizeTimer;
  int? _pointer;
  double _pointerDownX = 0;
  double _pointerOffset = 0;
  bool _draggingHandle = false;
  VoidCallback? _cancelTrim;
  final _handles = {
    TimelineTarget.start: FocusNode(),
    TimelineTarget.end: FocusNode(),
  };
  Duration? _lastDragPosition;
  Timer? _previewTimer;
  var _target = TimelineTarget.playhead;
  TimelineTarget? _focusedMarker;

  @override
  void didUpdateWidget(ClipTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _finishPointer(canceled: true, deferCancel: true);
  }

  @override
  void dispose() {
    _finishPointer(canceled: true, deferCancel: true);
    for (final handle in _handles.values) {
      handle.dispose();
    }
    _previewTimer?.cancel();
    _resizeTimer?.cancel();
    super.dispose();
  }

  int _thumbnailCountFor(double trackWidth) {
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
        widget.duration.inMicroseconds * fps / Duration.microsecondsPerSecond;
    return frames.round().clamp(1, count);
  }

  void _requestThumbnails(int count) {
    if (widget.onThumbnailCountChanged == null || count == _thumbnailCount) {
      return;
    }
    final firstLayout = _thumbnailCount == null;
    _thumbnailCount = count;
    void request() {
      if (mounted && _thumbnailCount == count) {
        widget.onThumbnailCountChanged?.call(count);
      }
    }

    // Opening the export drawer animates the track through several widths.
    _resizeTimer?.cancel();
    if (firstLayout) {
      WidgetsBinding.instance.addPostFrameCallback((_) => request());
    } else {
      _resizeTimer = Timer(_resizeDelay, request);
    }
  }

  double _fraction(Duration value) {
    final duration = widget.duration.inMicroseconds;
    return duration > 0 ? (value.inMicroseconds / duration).clamp(0.0, 1.0) : 0;
  }

  void _update(double x, double trackWidth) {
    if (!widget.enabled) return;
    final portion = ((x - _edge - _pointerOffset) / trackWidth).clamp(0.0, 1.0);
    final requestedPosition = Duration(
      milliseconds: (portion * widget.duration.inMilliseconds).round(),
    );

    if (_target == TimelineTarget.playhead) {
      widget.onSeek(requestedPosition);
      return;
    }
    if (!_draggingHandle && (x - _pointerDownX).abs() < _handleDragSlop) {
      return;
    }
    if (!_draggingHandle) {
      _handles[_target]?.requestFocus();
      _cancelTrim = widget.onTrimCancel;
      widget.onTrimBegin?.call();
    }
    _draggingHandle = true;
    final bounds = _bounds(_target);
    final position = clampTimelinePosition(
      requestedPosition,
      bounds.min,
      bounds.max,
    );
    if (_lastDragPosition == position) return;
    _lastDragPosition = position;

    if (_target == TimelineTarget.start) {
      widget.onStart(position);
    } else {
      widget.onEnd(position);
    }
    _previewTimer?.cancel();
    _previewTimer = Timer(_previewDelay, _previewHandle);
  }

  void _previewHandle() {
    if (_target == TimelineTarget.start) {
      widget.onPreviewStart();
    } else if (_target == TimelineTarget.end) {
      widget.onPreviewEnd();
    }
  }

  void _finishPointer({required bool canceled, bool deferCancel = false}) {
    final dragged = _draggingHandle;
    final cancel = _cancelTrim;
    _cancelTrim = null;
    _previewTimer?.cancel();
    _previewTimer = null;
    _pointer = null;
    _draggingHandle = false;
    _lastDragPosition = null;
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

  Widget _focusMarker(TimelineTarget target, Widget child) {
    final l10n = context.l10n;
    final (label, position) = switch (target) {
      TimelineTarget.start => (l10n.timelineStartMarker, widget.start),
      TimelineTarget.playhead => (l10n.timelinePlayheadMarker, widget.position),
      TimelineTarget.end => (l10n.timelineEndMarker, widget.end),
    };
    final bounds = _bounds(target);
    Duration step(int direction) => clampTimelinePosition(
      stepTimelineFrame(position, widget.frameRate, direction),
      bounds.min,
      bounds.max,
    );
    final increased = step(1);
    final decreased = step(-1);
    final canIncrease = widget.enabled && increased > position;
    final canDecrease = widget.enabled && decreased < position;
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
            value: timecode(position),
            hint: widget.enabled ? l10n.timelineMarkerHint : null,
            onFocus: widget.enabled
                ? Focus.of(context, createDependency: false).requestFocus
                : null,
            increasedValue: canIncrease ? timecode(increased) : null,
            decreasedValue: canDecrease ? timecode(decreased) : null,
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
        final thumbnailCount = _thumbnailCountFor(trackWidth);
        _requestThumbnails(thumbnailCount);
        final left = _edge + _fraction(widget.start) * trackWidth;
        final right = _edge + _fraction(widget.end) * trackWidth;
        final playhead = _edge + _fraction(widget.position) * trackWidth;
        final focusedPosition = switch (_focusedMarker) {
          TimelineTarget.start => left,
          TimelineTarget.playhead => playhead,
          TimelineTarget.end => right,
          null => null,
        };
        return Semantics(
          container: true,
          explicitChildNodes: true,
          enabled: widget.enabled,
          label: l10n.timelineSelectionLabel(
            timecode(widget.start),
            timecode(widget.end),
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
                _pointer = event.pointer;
                final x = event.localPosition.dx;
                _pointerDownX = x;
                final distanceToStart = (x - left).abs();
                final distanceToEnd = (x - right).abs();
                if (distanceToStart <= 11 && distanceToStart <= distanceToEnd) {
                  _target = TimelineTarget.start;
                  _pointerOffset = x - left;
                } else if (distanceToEnd <= 11) {
                  _target = TimelineTarget.end;
                  _pointerOffset = x - right;
                } else {
                  _target = TimelineTarget.playhead;
                  _pointerOffset = 0;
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
                height: _trackTop + _filmstripHeight + _trackBottom,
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
                          ),
                        ),
                      ),
                      _filmstrip(left, right, theme, accent, thumbnailCount),
                      if (widget.duration > Duration.zero) ...[
                        _handle(
                          TimelineTarget.start,
                          left,
                          accent,
                          theme.textColorPrimaryInverted,
                        ),
                        _handle(
                          TimelineTarget.end,
                          right,
                          accent,
                          theme.textColorPrimaryInverted,
                        ),
                        _playhead(playhead, theme),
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
    double left,
    double right,
    ThemeData theme,
    Color accent,
    int thumbnailCount,
  ) {
    return Positioned.fill(
      left: _edge,
      right: _edge,
      top: _trackTop,
      bottom: _trackBottom,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(6)),
        foregroundDecoration: BoxDecoration(
          border: Border.all(color: theme.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: List.generate(
                widget.thumbnails.isEmpty
                    ? thumbnailCount
                    : widget.thumbnails.length,
                (index) => _frame(index, theme),
              ),
            ),
            if (widget.duration > Duration.zero) ...[
              Positioned(
                left: 0,
                width: left - _edge,
                top: 0,
                bottom: 0,
                child: const ColoredBox(color: Colors.black54),
              ),
              Positioned(
                left: right - _edge,
                right: 0,
                top: 0,
                bottom: 0,
                child: const ColoredBox(color: Colors.black54),
              ),
              Positioned(
                left: left - _edge,
                width: right - left,
                top: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.symmetric(
                      horizontal: BorderSide(color: accent, width: 3),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _frame(int index, ThemeData theme) {
    final thumbnail = widget.thumbnails.isEmpty
        ? null
        : widget.thumbnails[index];
    return Expanded(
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

  Widget _handle(TimelineTarget target, double x, Color accent, Color grip) {
    return Positioned(
      left: x - _handleWidth / 2,
      width: _handleWidth,
      top: _trackTop,
      bottom: _trackBottom,
      child: _focusMarker(
        target,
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
                  const SizedBox(width: 2),
                  Container(width: 1, height: 15, color: grip),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _playhead(double x, ThemeData theme) {
    const color = Color(0xFFF5F4FF);
    return Positioned(
      left: x - _handleWidth / 2,
      width: _handleWidth,
      top: 0,
      bottom: _trackBottom,
      child: _focusMarker(
        TimelineTarget.playhead,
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

class _TimelineRuler extends CustomPainter {
  const _TimelineRuler(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final divisions = (size.width / 80).ceil() * 4;
    final paint = Paint()..color = color;
    for (var tick = 0; tick <= divisions; tick++) {
      final x = tick * size.width / divisions;
      final height = tick % 4 == 0 ? 7.0 : 4.0;
      canvas.drawLine(
        Offset(x, size.height - height - 1),
        Offset(x, size.height - 1),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TimelineRuler oldDelegate) => oldDelegate.color != color;
}
