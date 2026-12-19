import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import '../../../l10n/l10n.dart';

/// The zoom center of the selected effect, drawn on the video. Clicking the
/// video moves it there and dragging keeps moving it. The editor wraps a
/// click or a drag in one gesture, so either is a single undo step.
class EffectFocusOverlay extends StatefulWidget {
  const EffectFocusOverlay({
    super.key,
    required this.focus,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
    required this.onNudge,
    this.tracking,
  });

  /// The center as fractions of the visible video, from 0 to 1.
  final Offset focus;
  final VoidCallback onStart;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;
  final VoidCallback onCancel;

  /// Arrow keys move the center by a small step.
  final ValueChanged<Offset> onNudge;

  /// Whether the gesture begun by [onStart] is still running. Esc or Undo
  /// can end it while the pointer is down. The rest of that drag is then
  /// ignored, so it cannot write the cancelled change back.
  final bool Function()? tracking;

  static const markerSize = 36.0;

  @override
  State<EffectFocusOverlay> createState() => _EffectFocusOverlayState();
}

class _EffectFocusOverlayState extends State<EffectFocusOverlay> {
  final _focus = FocusNode(debugLabel: 'effect focus');
  bool _dragging = false;

  @override
  void dispose() {
    if (_dragging) widget.onCancel();
    _focus.dispose();
    super.dispose();
  }

  Offset _fraction(Offset local, Size size) => Offset(
    (local.dx / size.width).clamp(0.0, 1.0),
    (local.dy / size.height).clamp(0.0, 1.0),
  );

  static const _step = .01;

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final step = HardwareKeyboard.instance.isShiftPressed ? .05 : _step;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    widget.onNudge(delta);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Themes.dark;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        if (size.isEmpty) return const SizedBox.shrink();
        const half = EffectFocusOverlay.markerSize / 2;
        final center = Offset(
          widget.focus.dx * size.width,
          widget.focus.dy * size.height,
        );
        String percent(double value) => '${(value * 100).round()}%';
        return MouseRegion(
          cursor: SystemMouseCursors.precise,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (event) {
              _focus.requestFocus();
              widget.onStart();
              widget.onMove(_fraction(event.localPosition, size));
              widget.onEnd();
            },
            onPanStart: (event) {
              _focus.requestFocus();
              _dragging = true;
              widget.onStart();
              widget.onMove(_fraction(event.localPosition, size));
            },
            onPanUpdate: (event) {
              if (!_dragging) return;
              if (widget.tracking?.call() == false) {
                _dragging = false;
                return;
              }
              widget.onMove(_fraction(event.localPosition, size));
            },
            onPanEnd: (_) {
              if (!_dragging) return;
              _dragging = false;
              widget.onEnd();
            },
            onPanCancel: () {
              if (!_dragging) return;
              _dragging = false;
              widget.onCancel();
            },
            child: Stack(
              children: [
                Positioned(
                  left: center.dx - half,
                  top: center.dy - half,
                  width: EffectFocusOverlay.markerSize,
                  height: EffectFocusOverlay.markerSize,
                  // Screen readers move it like a slider from left to
                  // right, and up or down through two more actions.
                  child: Semantics(
                    slider: true,
                    label: l10n.effectFocusMarker,
                    value:
                        '${percent(widget.focus.dx)}, '
                        '${percent(widget.focus.dy)}',
                    increasedValue:
                        '${percent((widget.focus.dx + _step).clamp(0, 1))}, '
                        '${percent(widget.focus.dy)}',
                    decreasedValue:
                        '${percent((widget.focus.dx - _step).clamp(0, 1))}, '
                        '${percent(widget.focus.dy)}',
                    onIncrease: () => widget.onNudge(const Offset(_step, 0)),
                    onDecrease: () => widget.onNudge(const Offset(-_step, 0)),
                    customSemanticsActions: {
                      CustomSemanticsAction(label: l10n.effectFocusUp): () =>
                          widget.onNudge(const Offset(0, -_step)),
                      CustomSemanticsAction(label: l10n.effectFocusDown): () =>
                          widget.onNudge(const Offset(0, _step)),
                    },
                    hint: l10n.effectFocusHint,
                    child: Focus(
                      focusNode: _focus,
                      onKeyEvent: _key,
                      child: Builder(
                        builder: (context) => Tooltip(
                          message:
                              '${l10n.effectFocusMarker} · '
                              '${l10n.effectFocusHint}',
                          excludeFromSemantics: true,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.move,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: colors.surfacePrimary.withValues(
                                  alpha: .55,
                                ),
                                border: Border.all(
                                  color: Focus.of(context).hasFocus
                                      ? colors.textColorPrimary
                                      : colors.positiveColor,
                                  width: 2,
                                ),
                              ),
                              child: Center(
                                child: PunkIcon(
                                  PunkGlyph.crosshair,
                                  size: 22,
                                  color: colors.positiveColor,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
