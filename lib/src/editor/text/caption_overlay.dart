import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import '../../../l10n/l10n.dart';
import '../stickers/sticker_source.dart';
import 'caption.dart';
import 'caption_art.dart';

/// Fill the displayed video rectangle, excluding letterboxing and controls.
class CaptionOverlay extends StatefulWidget {
  const CaptionOverlay({
    super.key,
    required this.captions,
    required this.position,
    required this.canvasSize,
    required this.selectedId,
    required this.editing,
    required this.onSelect,
    required this.onChanged,
    this.stickers = const {},
    this.onEditStart,
    this.onEditEnd,
    this.onEditCancel,
    this.onDoubleTap,
    this.onPreviewSelect,
  });

  final List<Caption> captions;
  final Map<String, StickerSource> stickers;
  final Duration position;
  final Size canvasSize;
  final int? selectedId;
  final bool editing;
  final ValueChanged<int> onSelect;
  final ValueChanged<Caption> onChanged;
  final VoidCallback? onEditStart;
  final VoidCallback? onEditEnd;
  final VoidCallback? onEditCancel;
  final ValueChanged<int>? onDoubleTap;

  /// A paused result can select the original layer without changing its pose.
  final ValueChanged<int>? onPreviewSelect;

  @override
  State<CaptionOverlay> createState() => _CaptionOverlayState();
}

enum _Action { move, width, scale, rotate }

class _CaptionOverlayState extends State<CaptionOverlay> {
  final _pictures = <int, CaptionArt>{};
  _Drag? _drag;

  @override
  void didUpdateWidget(CaptionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.editing) _interrupt();
  }

  void _interrupt() {
    if (_drag == null) return;
    _drag = null;
    // The owning editor may still be rebuilding or closing.
    final cancel = widget.onEditCancel;
    if (cancel != null) scheduleMicrotask(cancel);
  }

  @override
  void dispose() {
    _interrupt();
    for (final art in _pictures.values) {
      art.dispose();
    }
    super.dispose();
  }

  Offset _local(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global);

  void _start(_Pose pose, _Action action, DragStartDetails event) {
    _drag = _Drag(pose, action, _local(event.globalPosition));
    widget.onSelect(pose.caption.id);
    widget.onEditStart?.call();
  }

  void _update(DragUpdateDetails event) {
    final drag = _drag;
    if (drag != null && widget.editing) {
      widget.onChanged(drag.update(_local(event.globalPosition)));
    }
  }

  void _finish({bool cancel = false}) {
    if (_drag == null) return;
    _drag = null;
    if (cancel) {
      widget.onEditCancel?.call();
    } else {
      widget.onEditEnd?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = {
      for (final layer in widget.captions)
        if (layer.visibleAt(widget.position) &&
            (!layer.isSticker ||
                widget.stickers.containsKey(layer.stickerId)) &&
            (widget.editing && layer.id == widget.selectedId ||
                layer.opacity > 0 &&
                    layer.motionAt(widget.position).opacity > 0 &&
                    layer.hasContent))
          layer.id: layer,
    };
    _pictures.removeWhere((id, art) {
      if (art.canvasSize == widget.canvasSize &&
          art.artwork == visible[id]?.artwork &&
          art.source == widget.stickers[visible[id]?.stickerId]) {
        return false;
      }
      art.dispose();
      return true;
    });
    if (visible.isEmpty || widget.canvasSize.isEmpty) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      ignoring: !widget.editing && widget.onPreviewSelect == null,
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            if (size.isEmpty) return const SizedBox.shrink();
            final layers = <Widget>[];
            _Pose? selected;
            for (final caption in visible.values) {
              final art = _pictures.putIfAbsent(
                caption.id,
                () => CaptionArt(
                  caption,
                  widget.canvasSize,
                  source: widget.stickers[caption.stickerId],
                ),
              );
              final pose = _Pose(caption, art, size, widget.position);
              final active = widget.editing && caption.id == widget.selectedId;
              if (active) selected = pose;
              final allowDoubleTap =
                  widget.editing && widget.onDoubleTap != null;
              final image = CustomPaint(painter: _Layer(pose));
              void select() {
                if (widget.editing) {
                  widget.onSelect(caption.id);
                } else {
                  widget.onPreviewSelect?.call(caption.id);
                }
              }

              layers.add(
                MouseRegion(
                  key: ValueKey(caption.id),
                  cursor: widget.editing
                      ? SystemMouseCursors.move
                      : SystemMouseCursors.click,
                  hitTestBehavior: HitTestBehavior.deferToChild,
                  child: Semantics(
                    label: caption.text,
                    hint: !widget.editing && widget.onPreviewSelect != null
                        ? context.l10n.timeBack
                        : null,
                    selected: active,
                    onTap: select,
                    child: GestureDetector(
                      dragStartBehavior: DragStartBehavior.down,
                      excludeFromSemantics: true,
                      onTap: allowDoubleTap ? null : select,
                      onPanStart: (event) {
                        if (!widget.editing) return select();
                        // A click selects the top layer. A drag inside the
                        // current selection moves it even under other artwork.
                        final current = selected;
                        final target =
                            current != null &&
                                current.contains(_local(event.globalPosition))
                            ? current
                            : pose;
                        _start(target, _Action.move, event);
                      },
                      onPanUpdate: widget.editing ? _update : null,
                      onPanEnd: widget.editing ? (_) => _finish() : null,
                      onPanCancel: widget.editing
                          ? () => _finish(cancel: true)
                          : null,
                      child: allowDoubleTap
                          ? _serialTaps(caption.id, image)
                          : image,
                    ),
                  ),
                ),
              );
            }
            if (selected case final current?) {
              layers.add(CustomPaint(painter: _Selection(current)));
              for (final action in [
                if (!current.caption.isSticker) _Action.width,
                _Action.scale,
                _Action.rotate,
              ]) {
                layers.add(_handle(current, action));
              }
            }
            return ClipRect(
              // A pan that already won the gesture arena can receive an end
              // callback even when the operating system cancelled the pointer.
              child: Listener(
                onPointerCancel: (_) => _finish(cancel: true),
                child: Stack(fit: StackFit.expand, children: layers),
              ),
            );
          },
        ),
      ),
    );
  }

  // A separate double-tap recognizer holds the first selection for the
  // entire double-click timeout. Serial taps report each primary click.
  Widget _serialTaps(int id, Widget child) => RawGestureDetector(
    gestures: {
      SerialTapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<SerialTapGestureRecognizer>(
            () => SerialTapGestureRecognizer(
              allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
            ),
            (recognizer) => recognizer.onSerialTapUp = (tap) {
              widget.onSelect(id);
              if (tap.count == 2) widget.onDoubleTap?.call(id);
            },
          ),
    },
    child: child,
  );

  Widget _handle(_Pose pose, _Action action) {
    final at = pose.handle(action);
    final rotate = action == _Action.rotate;
    final colors = Themes.dark;
    return Positioned(
      left: at.dx - 13,
      top: at.dy - 13,
      width: 26,
      height: 26,
      child: MouseRegion(
        cursor: switch (action) {
          _Action.width => SystemMouseCursors.resizeLeftRight,
          _Action.scale => SystemMouseCursors.resizeUpLeftDownRight,
          _ => SystemMouseCursors.grab,
        },
        child: Tooltip(
          message: switch (action) {
            _Action.width => context.l10n.captionWidth,
            _Action.scale => context.l10n.captionSize,
            _ => context.l10n.captionAngle,
          },
          child: GestureDetector(
            key: ValueKey('caption-${action.name}'),
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: (event) => _start(pose, action, event),
            onPanUpdate: _update,
            onPanEnd: (_) => _finish(),
            onPanCancel: () => _finish(cancel: true),
            child: Center(
              child: Container(
                width: rotate ? 22 : 12,
                height: rotate ? 22 : 12,
                decoration: BoxDecoration(
                  shape: action == _Action.width
                      ? BoxShape.rectangle
                      : BoxShape.circle,
                  color: colors.positiveColor,
                  border: Border.all(color: colors.surfacePrimary, width: 1.5),
                ),
                child: rotate
                    ? PunkIcon(
                        PunkGlyph.rotate,
                        size: 14,
                        color: colors.surfacePrimary,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Converts between unrotated artwork pixels and the displayed video rectangle.
class _Pose {
  _Pose(this.caption, this.art, this.view, this.position)
    : motion = caption.motionAt(position);

  final Caption caption;
  final CaptionArt art;
  final Size view;
  final Duration position;
  final MotionTransform motion;
  double get angle => caption.angle + motion.angle;
  int get frame => art.frameAt(caption, position);
  double get sx => view.width / art.canvasSize.width;
  double get sy => view.height / art.canvasSize.height;
  Offset get center => Offset(
    (caption.x + motion.dx) * view.width,
    (caption.y + motion.dy) * view.height,
  );
  Rect get rect => Rect.fromCenter(
    center: Offset.zero,
    width: art.size.width,
    height: art.size.height,
  );

  Offset toView(Offset pixel) {
    final offset = _rotate(pixel, angle) * motion.scale;
    return center + Offset(offset.dx * sx, offset.dy * sy);
  }

  Offset fromView(Offset point) {
    final d = point - center;
    return _rotate(Offset(d.dx / sx, d.dy / sy), -angle) / motion.scale;
  }

  Offset handle(_Action action) {
    final point = switch (action) {
      _Action.width => toView(rect.centerLeft),
      _Action.scale => toView(rect.bottomRight),
      _Action.rotate =>
        toView(rect.topCenter) + _rotate(const Offset(0, -24), angle),
      _Action.move => center,
    };
    // Keep grab points reachable when a caption touches the crop edge.
    final x = math.min(13.0, view.width / 2);
    final y = math.min(13.0, view.height / 2);
    return Offset(
      point.dx.clamp(x, view.width - x),
      point.dy.clamp(y, view.height - y),
    );
  }

  bool contains(Offset position) => rect.contains(fromView(position));

  bool changedFrom(_Pose before) =>
      art != before.art ||
      caption != before.caption ||
      frame != before.frame ||
      motion != before.motion;

  static Offset _rotate(Offset v, double a) => Offset(
    math.cos(a) * v.dx - math.sin(a) * v.dy,
    math.sin(a) * v.dx + math.cos(a) * v.dy,
  );
}

class _Drag {
  const _Drag(this.pose, this.action, this.start);
  final _Pose pose;
  final _Action action;
  final Offset start;

  Caption update(Offset current) {
    final caption = pose.caption;
    final from = pose.fromView(start);
    final to = pose.fromView(current);
    switch (action) {
      case _Action.move:
        final delta = current - start;
        return caption.copyWith(
          x: (caption.x + delta.dx / pose.view.width).clamp(0, 1),
          y: (caption.y + delta.dy / pose.view.height).clamp(0, 1),
        );
      case _Action.width:
        final delta = 2 * (to.dx - from.dx) / pose.art.canvasSize.width;
        return caption.copyWith(width: (caption.width - delta).clamp(.1, 1));
      case _Action.scale:
        final factor = to.distance / math.max(.01, from.distance);
        if (caption.isSticker) {
          return caption.copyWith(
            width: (caption.width * factor).clamp(.05, 1),
          );
        }
        return caption.copyWith(
          width: (caption.width * factor).clamp(.1, 1),
          fontSize: (caption.fontSize * factor).clamp(14, 240),
        );
      case _Action.rotate:
        final a = caption.angle + to.direction - from.direction;
        return caption.copyWith(angle: math.atan2(math.sin(a), math.cos(a)));
    }
  }
}

class _Layer extends CustomPainter {
  const _Layer(this.pose);
  final _Pose pose;

  @override
  bool hitTest(Offset position) => pose.contains(position);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(pose.sx, pose.sy);
    pose.art.draw(canvas, pose.caption, pose.position);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Layer oldDelegate) => pose.changedFrom(oldDelegate.pose);
}

class _Selection extends CustomPainter {
  const _Selection(this.pose);
  final _Pose pose;

  @override
  bool hitTest(Offset position) => false;

  @override
  void paint(Canvas canvas, Size size) {
    final r = pose.rect;
    final path = Path()
      ..addPolygon([
        pose.toView(r.topLeft),
        pose.toView(r.topRight),
        pose.toView(r.bottomRight),
        pose.toView(r.bottomLeft),
      ], true);
    final anchor = pose.toView(r.topCenter);
    final knob = pose.handle(_Action.rotate);
    path
      ..moveTo(anchor.dx, anchor.dy)
      ..lineTo(knob.dx, knob.dy);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Themes.dark.surfacePrimary,
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Themes.dark.positiveColor,
    );
  }

  @override
  bool shouldRepaint(_Selection oldDelegate) =>
      pose.changedFrom(oldDelegate.pose);
}
