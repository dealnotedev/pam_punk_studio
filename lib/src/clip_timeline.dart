import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'listener_ui/themes.dart';

String timecode(Duration value, {bool showMilliseconds = true}) {
  String two(int part) => part.toString().padLeft(2, '0');
  final hours = value.inHours;
  final minutes = two(value.inMinutes.remainder(60));
  final seconds = two(value.inSeconds.remainder(60));
  final clock = '${hours > 0 ? '${two(hours)}:' : ''}$minutes:$seconds';
  if (!showMilliseconds) return clock;
  final milliseconds = value.inMilliseconds
      .remainder(1000)
      .toString()
      .padLeft(3, '0');
  return '$clock.$milliseconds';
}

enum _TimelineTarget { start, end, playhead }

class ClipTimeline extends StatefulWidget {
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
    required this.onPreviewStart,
    required this.onPreviewEnd,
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
  final VoidCallback onPreviewStart;
  final VoidCallback onPreviewEnd;
  final Duration minimumRange;

  @override
  State<ClipTimeline> createState() => _ClipTimelineState();
}

class _ClipTimelineState extends State<ClipTimeline> {
  static const double _edge = 9;
  static const double _handleWidth = 14;
  static const double _trackTop = 12;
  static const double _trackBottom = 3;
  static const double _handleDragSlop = 3;
  static const _previewDelay = Duration(milliseconds: 100);
  int? _pointer;
  double _pointerDownX = 0;
  double _pointerOffset = 0;
  bool _draggingHandle = false;
  Duration? _lastDragPosition;
  Timer? _previewTimer;
  _TimelineTarget _target = _TimelineTarget.playhead;

  @override
  void didUpdateWidget(ClipTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _finishPointer(canceled: true);
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    super.dispose();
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

    if (_target == _TimelineTarget.playhead) {
      widget.onSeek(requestedPosition);
      return;
    }
    if (!_draggingHandle && (x - _pointerDownX).abs() < _handleDragSlop) {
      return;
    }
    _draggingHandle = true;
    final isStart = _target == _TimelineTarget.start;
    final sourceLength = widget.duration.inMicroseconds;
    final min = isStart
        ? 0
        : (widget.start + widget.minimumRange).inMicroseconds.clamp(
            0,
            sourceLength,
          );
    final max = isStart
        ? (widget.end - widget.minimumRange).inMicroseconds.clamp(
            0,
            sourceLength,
          )
        : sourceLength;
    final position = Duration(
      microseconds: requestedPosition.inMicroseconds.clamp(min, max),
    );
    if (_lastDragPosition == position) return;
    _lastDragPosition = position;

    if (isStart) {
      widget.onStart(position);
    } else {
      widget.onEnd(position);
    }
    _previewTimer?.cancel();
    _previewTimer = Timer(_previewDelay, _previewHandle);
  }

  void _previewHandle() {
    if (_target == _TimelineTarget.start) {
      widget.onPreviewStart();
    } else if (_target == _TimelineTarget.end) {
      widget.onPreviewEnd();
    }
  }

  void _finishPointer({required bool canceled}) {
    final dragged = _draggingHandle;
    _previewTimer?.cancel();
    _previewTimer = null;
    _pointer = null;
    _draggingHandle = false;
    _lastDragPosition = null;
    if (canceled || !widget.enabled || _target == _TimelineTarget.playhead) {
      return;
    }
    if (dragged) {
      _previewHandle();
    } else {
      widget.onSeek(
        _target == _TimelineTarget.start ? widget.start : widget.end,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final cyan = theme.colorScheme.secondary;
    final accent = widget.enabled
        ? cyan
        : Color.lerp(cyan, theme.textColorDisabled, 0.55)!;
    const playheadColor = Color(0xFFF5F4FF);
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = (constraints.maxWidth - _edge * 2).clamp(
          1.0,
          double.infinity,
        );
        final left = _edge + _fraction(widget.start) * trackWidth;
        final right = _edge + _fraction(widget.end) * trackWidth;
        final playhead = _edge + _fraction(widget.position) * trackWidth;
        return Semantics(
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
                  _target = _TimelineTarget.start;
                  _pointerOffset = x - left;
                } else if (distanceToEnd <= 11) {
                  _target = _TimelineTarget.end;
                  _pointerOffset = x - right;
                } else {
                  _target = _TimelineTarget.playhead;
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
                height: 66,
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
                    _filmstrip(left, right, theme, accent),
                    if (widget.duration > Duration.zero) ...[
                      _handle(left, accent, theme.textColorPrimaryInverted),
                      _handle(right, accent, theme.textColorPrimaryInverted),
                      Positioned(
                        left: playhead - 1.5,
                        width: 3,
                        top: 5,
                        bottom: _trackBottom,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: playheadColor,
                              border: const Border.symmetric(
                                vertical: BorderSide(
                                  color: Colors.black54,
                                  width: 0.75,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: playhead - 4.5,
                        width: 9,
                        height: 7,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: playheadColor,
                              border: Border.all(color: theme.inputBackground),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _filmstrip(double left, double right, ThemeData theme, Color accent) {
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
                widget.thumbnails.isEmpty ? 8 : widget.thumbnails.length,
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

  Widget _handle(double x, Color accent, Color grip) {
    return Positioned(
      left: x - _handleWidth / 2,
      width: _handleWidth,
      top: _trackTop,
      bottom: _trackBottom,
      child: MouseRegion(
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
    );
  }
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
