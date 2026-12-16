import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';
import '../export/encoding_plan.dart';

/// Place over the original, centered video. The same rounded source rectangle
/// drives both the visible guide and its hit target.
class CropOverlay extends StatefulWidget {
  const CropOverlay({
    super.key,
    required this.source,
    required this.crop,
    required this.onChanged,
    required this.label,
    this.onApply,
    this.onCancel,
  });

  final ({int width, int height}) source;
  final VideoCrop crop;
  final ValueChanged<VideoCrop> onChanged;
  final String label;
  final VoidCallback? onApply;
  final VoidCallback? onCancel;

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

class _CropOverlayState extends State<CropOverlay> {
  // The format button already owns focus when opened from the keyboard.
  // Request the frame explicitly once, without stealing focus on each move.
  final _focus = FocusNode(debugLabel: 'Crop frame')..requestFocus();
  ({int pointer, Offset start, VideoCrop crop})? _drag;
  VideoCrop? _last;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(CropOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.crop != widget.crop && widget.crop != _last) {
      _drag = null;
    }
  }

  void _start(PointerDownEvent event, FocusNode focus) {
    if (event.buttons != kPrimaryButton || _drag != null) return;
    focus.requestFocus();
    _last = widget.crop;
    _drag = (pointer: event.pointer, start: event.position, crop: widget.crop);
  }

  void _move(PointerMoveEvent event, Size travel) {
    final drag = _drag;
    if (drag == null || drag.pointer != event.pointer) return;
    final delta = event.position - drag.start;
    final next = drag.crop.positioned(
      _shift(drag.crop.x, delta.dx, travel.width),
      _shift(drag.crop.y, delta.dy, travel.height),
    );
    if (next == _last) return;
    _last = next;
    widget.onChanged(next);
  }

  // Always measure from pointer down so snapping never accumulates an offset.
  // Keep both edges reachable even when there is very little room to pan.
  double _shift(double initial, double delta, double travel) {
    if (travel == 0) return .5;
    if (delta == 0) return initial;
    final fromCenter = (initial - .5) * travel + delta;
    if (fromCenter.abs() <= math.min(6.0, travel / 4)) return .5;
    return .5 + fromCenter / travel;
  }

  void _cancel() {
    final drag = _drag;
    _drag = null;
    if (drag != null && _last != drag.crop) widget.onChanged(drag.crop);
  }

  Widget _target(Size room, double scale) {
    final horizontal = room.width > 0;
    final vertical = room.height > 0;
    final movable = horizontal || vertical;
    final interactive =
        movable || widget.onApply != null || widget.onCancel != null;
    final origin = widget.crop.origin(widget.source);
    void nudge(int dx, int dy) {
      if (_drag != null) return;
      final next = widget.crop.positioned(
        dx == 0 || room.width == 0
            ? widget.crop.x
            : (origin.x + dx) / room.width,
        dy == 0 || room.height == 0
            ? widget.crop.y
            : (origin.y + dy) / room.height,
      );
      if (next.origin(widget.source) != origin) widget.onChanged(next);
    }

    return Focus(
      focusNode: _focus,
      canRequestFocus: interactive,
      includeSemantics: false,
      onKeyEvent: (_, event) {
        final keyboard = HardwareKeyboard.instance;
        if (event is KeyUpEvent ||
            keyboard.isControlPressed ||
            keyboard.isAltPressed ||
            keyboard.isMetaPressed) {
          return KeyEventResult.ignored;
        }
        final step = keyboard.isShiftPressed ? 10 : 1;
        switch (event.logicalKey) {
          case LogicalKeyboardKey.escape:
            if (event is KeyDownEvent) {
              if (_drag != null) {
                _cancel();
              } else if (widget.onCancel != null) {
                widget.onCancel!();
              } else {
                return KeyEventResult.ignored;
              }
            }
          case LogicalKeyboardKey.enter:
          case LogicalKeyboardKey.numpadEnter:
            if (widget.onApply == null) return KeyEventResult.ignored;
            if (event is KeyDownEvent && _drag == null) widget.onApply!();
          case LogicalKeyboardKey.home when _drag == null:
            widget.onChanged(widget.crop.positioned(.5, .5));
          case LogicalKeyboardKey.arrowLeft:
            nudge(-step, 0);
          case LogicalKeyboardKey.arrowRight:
            nudge(step, 0);
          case LogicalKeyboardKey.arrowUp:
            nudge(0, -step);
          case LogicalKeyboardKey.arrowDown:
            nudge(0, step);
          default:
            return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Builder(
        builder: (context) {
          final focus = Focus.of(context);
          return Semantics(
            container: true,
            label: widget.label,
            value: 'X ${origin.x}, Y ${origin.y}',
            enabled: interactive,
            focusable: interactive,
            focused: focus.hasFocus,
            onFocus: interactive ? focus.requestFocus : null,
            onScrollLeft: horizontal && origin.x > 0
                ? () => nudge(-1, 0)
                : null,
            onScrollRight: origin.x < room.width ? () => nudge(1, 0) : null,
            onScrollUp: vertical && origin.y > 0 ? () => nudge(0, -1) : null,
            onScrollDown: origin.y < room.height ? () => nudge(0, 1) : null,
            child: movable
                ? MouseRegion(
                    cursor: horizontal
                        ? SystemMouseCursors.resizeLeftRight
                        : SystemMouseCursors.resizeUpDown,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) => _start(event, focus),
                      onPointerMove: (event) => _move(event, room * scale),
                      onPointerUp: (event) {
                        if (_drag?.pointer == event.pointer) _drag = null;
                      },
                      onPointerCancel: (event) {
                        if (_drag?.pointer == event.pointer) _cancel();
                      },
                    ),
                  )
                : const SizedBox.expand(),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final region = widget.crop.sourceSize(source);
    if (region.width <= 0 || region.height <= 0) return const SizedBox.shrink();
    final origin = widget.crop.origin(source);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final scale = math.min(
          box.maxWidth / source.width,
          box.maxHeight / source.height,
        );
        if (scale <= 0 || !scale.isFinite) return const SizedBox.shrink();
        final frame = Rect.fromLTWH(
          origin.x * scale,
          origin.y * scale,
          region.width * scale,
          region.height * scale,
        );
        final room = switch (widget.crop.panAxis(source)) {
          CropPanAxis.horizontal => Size(
            (source.width - region.width).toDouble(),
            0,
          ),
          CropPanAxis.vertical => Size(
            0,
            (source.height - region.height).toDouble(),
          ),
          CropPanAxis.none => Size.zero,
        };
        return Center(
          child: SizedBox(
            width: source.width * scale,
            height: source.height * scale,
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: ListenableBuilder(
                    listenable: _focus,
                    builder: (context, _) => CustomPaint(
                      painter: _CropGuide(
                        frame,
                        theme.buttonColorPrimary,
                        focused: _focus.hasFocus,
                        vertical: room.width > 0 && widget.crop.x == .5,
                        horizontal: room.height > 0 && widget.crop.y == .5,
                      ),
                    ),
                  ),
                ),
                Positioned.fromRect(rect: frame, child: _target(room, scale)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CropGuide extends CustomPainter {
  const _CropGuide(
    this.frame,
    this.color, {
    required this.focused,
    required this.vertical,
    required this.horizontal,
  });

  final Rect frame;
  final Color color;
  final bool focused;
  final bool vertical;
  final bool horizontal;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(frame);
    canvas.drawPath(
      shade,
      Paint()..color = Colors.black.withValues(alpha: .58),
    );
    final stroke = Paint()..style = PaintingStyle.stroke;
    final grid = Path();
    for (final fraction in [1 / 3, 2 / 3]) {
      final x = frame.left + frame.width * fraction;
      final y = frame.top + frame.height * fraction;
      grid
        ..moveTo(x, frame.top)
        ..lineTo(x, frame.bottom)
        ..moveTo(frame.left, y)
        ..lineTo(frame.right, y);
    }
    canvas.drawPath(grid, stroke..color = Colors.white.withValues(alpha: .36));
    void guide(Offset start, Offset end) {
      canvas.drawLine(
        start,
        end,
        stroke
          ..strokeWidth = 3
          ..color = Colors.black.withValues(alpha: .44),
      );
      canvas.drawLine(
        start,
        end,
        stroke
          ..strokeWidth = 1.25
          ..color = color,
      );
    }

    if (vertical) {
      guide(size.topCenter(Offset.zero), size.bottomCenter(Offset.zero));
    }
    if (horizontal) {
      guide(size.centerLeft(Offset.zero), size.centerRight(Offset.zero));
    }
    stroke.strokeWidth = 1.5;
    if (frame.shortestSide < 4) return;
    canvas.drawRect(frame.deflate(.75), stroke..color = color);
    // Keep focus visible against both bright and dark video content.
    if (focused && frame.shortestSide >= 10) {
      canvas.drawRect(frame.deflate(2.25), stroke..color = Colors.black);
      canvas.drawRect(frame.deflate(3.75), stroke..color = Colors.white);
      stroke.color = color;
    }
    final corners = Path();
    final inset = frame.deflate(1.5);
    final arm = math.min(18.0, inset.shortestSide / 5);
    for (final x in [inset.left, inset.right]) {
      for (final y in [inset.top, inset.bottom]) {
        corners
          ..moveTo(x + (x == inset.left ? arm : -arm), y)
          ..lineTo(x, y)
          ..lineTo(x, y + (y == inset.top ? arm : -arm));
      }
    }
    canvas.drawPath(corners, stroke..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(_CropGuide oldDelegate) =>
      frame != oldDelegate.frame ||
      color != oldDelegate.color ||
      focused != oldDelegate.focused ||
      vertical != oldDelegate.vertical ||
      horizontal != oldDelegate.horizontal;
}
