import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/desktop_header.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import 'editor_grip.dart';
import 'layer_commands.dart';
import 'panel_focus.dart';
import 'text/caption_controller.dart';

enum EditorTool {
  text(PunkGlyph.text),
  stickers(PunkGlyph.sticker),
  effects(PunkGlyph.effects),
  time(PunkGlyph.speedTime),
  sounds(PunkGlyph.soundFx),
  fun(PunkGlyph.fun),
  trim(PunkGlyph.preciseTrim);

  const EditorTool(this.icon);
  final PunkGlyph icon;

  String label(AppLocalizations l10n) => switch (this) {
    text => l10n.captionTitle,
    stickers => l10n.stickerTitle,
    effects => l10n.effectTitle,
    time => l10n.timeTitle,
    sounds => l10n.soundTitle,
    fun => l10n.funTitle,
    trim => l10n.editTrim,
  };
}

/// Both editors share the project history. Text fields keep their own undo.
KeyEventResult handleProjectHistory(
  CaptionController controller,
  KeyEvent event,
) {
  final keys = HardwareKeyboard.instance;
  if (event is KeyUpEvent ||
      !keys.isControlPressed ||
      keys.isAltPressed ||
      keys.isMetaPressed ||
      primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() !=
          null) {
    return KeyEventResult.ignored;
  }
  // Honor Latin layouts that swap Y and Z. Other scripts use the same
  // physical keys even when Windows reports a different alphabet.
  final key = event.logicalKey;
  final latin =
      key.keyId >= LogicalKeyboardKey.keyA.keyId &&
      key.keyId <= LogicalKeyboardKey.keyZ.keyId;
  final z = latin
      ? key == LogicalKeyboardKey.keyZ
      : event.physicalKey == PhysicalKeyboardKey.keyZ;
  final y = latin
      ? key == LogicalKeyboardKey.keyY
      : event.physicalKey == PhysicalKeyboardKey.keyY;
  if (z && !keys.isShiftPressed) {
    controller.undo();
  } else if (z || (y && !keys.isShiftPressed)) {
    controller.redo();
  } else {
    return KeyEventResult.ignored;
  }
  return KeyEventResult.handled;
}

bool _typing() =>
    primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() !=
    null;

/// An open menu has the keyboard. Its keys never act on the layer behind it.
bool _inMenu() {
  final context = primaryFocus?.context;
  return context != null &&
      (context.findAncestorWidgetOfExactType<MenuItemButton>() != null ||
          context.findAncestorWidgetOfExactType<SubmenuButton>() != null);
}

/// Delete or Backspace removes the selection and Ctrl+D duplicates it,
/// unless a text field has focus or a drag is still running.
KeyEventResult _handleLayerKeys(
  BuildContext context,
  CaptionController controller,
  KeyEvent event,
) {
  if (event is! KeyDownEvent ||
      !controller.ready ||
      controller.gestureActive ||
      controller.selected == null ||
      _typing() ||
      _inMenu()) {
    return KeyEventResult.ignored;
  }
  final keys = HardwareKeyboard.instance;
  final key = event.logicalKey;
  final plain =
      !keys.isControlPressed && !keys.isAltPressed && !keys.isMetaPressed;
  if (plain &&
      (key == LogicalKeyboardKey.delete ||
          key == LogicalKeyboardKey.backspace)) {
    deleteSelection(context, controller);
    return KeyEventResult.handled;
  }
  final d =
      key.keyId >= LogicalKeyboardKey.keyA.keyId &&
          key.keyId <= LogicalKeyboardKey.keyZ.keyId
      ? key == LogicalKeyboardKey.keyD
      : event.physicalKey == PhysicalKeyboardKey.keyD;
  if (d &&
      keys.isControlPressed &&
      !keys.isAltPressed &&
      !keys.isMetaPressed &&
      !keys.isShiftPressed) {
    duplicateSelection(context, controller);
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}

/// The preview and the timeline keep their positions when a library opens.
/// Only the floating tool changes when switching from insertion to inspection.
class EditingWorkspace extends StatefulWidget {
  const EditingWorkspace({
    super.key,
    required this.filename,
    required this.controller,
    required this.enabled,
    required this.preview,
    required this.previewAspectRatio,
    required this.timeline,
    required this.tool,
    required this.inspecting,
    required this.palette,
    required this.onDismiss,
    required this.onDone,
    this.onCancelCrop,
  });

  final String filename;
  final CaptionController controller;
  final bool enabled;
  final Widget preview;
  final double previewAspectRatio;
  final Widget timeline;
  final EditorTool? tool;
  final bool inspecting;
  final Widget? palette;
  final VoidCallback onDismiss;
  final VoidCallback onDone;
  final VoidCallback? onCancelCrop;

  @override
  State<EditingWorkspace> createState() => _EditingWorkspaceState();
}

class _EditingWorkspaceState extends State<EditingWorkspace> {
  /// The timeline height and palette positions survive leaving and
  /// reopening the layer editor.
  static final _layouts =
      Expando<({double? timelineHeight, Offset? inspector, Offset? library})>(
        'workspace layout',
      );

  final _scope = FocusScopeNode();
  ValueChanged<EditorHeader?>? _header;
  late double? _timelineHeight = _layouts[widget.controller]?.timelineHeight;
  late Offset? _inspector = _layouts[widget.controller]?.inspector;
  late Offset? _library = _layouts[widget.controller]?.library;

  @override
  void initState() {
    super.initState();
    // The gallery can still own focus when its pane is hidden.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_scope.hasFocus) _scope.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _header = DesktopFrame.editorOf(context);
    _updateHeader();
  }

  @override
  void didUpdateWidget(EditingWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled ||
        widget.filename != oldWidget.filename) {
      _updateHeader();
    }
  }

  void _finish() {
    if (mounted &&
        widget.enabled &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      widget.onDone();
    }
  }

  // The window header lives above the Navigator. Disable Done while a
  // dialog is open and update the parent only after layout finishes.
  void _updateHeader() {
    final enabled = (ModalRoute.isCurrentOf(context) ?? true) && widget.enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _header?.call((
          filename: widget.filename,
          onDone: enabled ? _finish : null,
        ));
      }
    });
  }

  /// Esc steps back one level at a time: a drag, the crop frame, the open
  /// tool, the grouping checks, the selection, then the layer editor.
  void _escape() {
    final controller = widget.controller;
    if (controller.gestureActive) {
      controller.cancelGesture();
    } else if (widget.onCancelCrop case final cancel?) {
      cancel();
    } else if (widget.tool != null) {
      widget.onDismiss();
    } else if (controller.checked.isNotEmpty) {
      controller.clearChecked();
    } else if (controller.selected != null) {
      controller.select(null);
    } else {
      widget.onDone();
    }
  }

  @override
  void dispose() {
    _layouts[widget.controller] = (
      timelineHeight: _timelineHeight,
      inspector: _inspector,
      library: _library,
    );
    final header = _header;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      header?.call(null);
    });
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      if (widget.enabled)
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _escape,
    },
    child: FocusScope(
      node: _scope,
      onKeyEvent: widget.enabled && widget.onCancelCrop == null
          ? (_, event) {
              final history = handleProjectHistory(widget.controller, event);
              return history == KeyEventResult.ignored
                  ? _handleLayerKeys(context, widget.controller, event)
                  : history;
            }
          : null,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: LayoutBuilder(builder: _layout),
        ),
      ),
    ),
  );

  Widget _layout(BuildContext context, BoxConstraints box) {
    final height = box.maxHeight;
    const grip = 12.0;
    final max = math.max(0.0, height - grip - 92);
    final min = math.min(168.0, max);
    final tracks = (_timelineHeight ?? (height * .36).clamp(204.0, 344.0))
        .clamp(min, max);
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: widget.preview),
            _TimelineDivider(
              height: grip,
              onResize: (delta) => setState(() {
                final current = (_timelineHeight ?? tracks).clamp(min, max);
                _timelineHeight = (current - delta).clamp(min, max);
              }),
              onReset: () => setState(() => _timelineHeight = null),
            ),
            SizedBox(
              height: tracks,
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                child: widget.timeline,
              ),
            ),
          ],
        ),
        if (widget.tool != null && widget.palette != null)
          _palette(context, box.biggest, height - tracks - grip),
      ],
    );
  }

  Widget _palette(BuildContext context, Size space, double previewHeight) {
    final tool = widget.tool!;
    final trim = tool == EditorTool.trim;
    final inspect = widget.inspecting;
    // Fit libraries beside the frame when the preview has room on the right.
    final margin =
        (space.width - previewHeight * widget.previewAspectRatio) / 2;
    final top = previewHeight >= 390 ? 46.0 : 8.0;
    final width = math.min(
      space.width,
      inspect
          ? (space.width * .21).clamp(344.0, 392.0)
          : (margin - 16).clamp(384.0, trim ? 612.0 : 664.0),
    );
    // Leave the toolbar toggle accessible after a resize or a palette drag.
    final bottom = trim ? math.max(0.0, previewHeight) : space.height;
    final height = math.min(
      bottom,
      trim ? 240.0 : (previewHeight - top - 8).clamp(320.0, 680.0),
    );
    final dx = space.width - width;
    final dy = bottom - height;
    final initial = inspect ? _inspector : _library;
    Offset clamp(Offset value) =>
        Offset(value.dx.clamp(0, dx), value.dy.clamp(0, dy));
    final origin = clamp(initial ?? Offset(inspect ? 8 : dx - 8, top));
    final l10n = context.l10n;
    final title = inspect && tool == EditorTool.fun
        ? widget.controller.selected?.groupName ?? l10n.layerGroupEdit
        : tool.label(l10n);
    void move(Offset delta) {
      final current = inspect ? _inspector : _library;
      final next = clamp(clamp(current ?? origin) + delta);
      setState(() {
        if (inspect) {
          _inspector = next;
        } else {
          _library = next;
        }
      });
    }

    return Positioned(
      top: origin.dy,
      left: origin.dx,
      width: width,
      child: PanelFocus(
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: title,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: .6, end: 1),
              curve: Curves.easeOutCubic,
              duration: PunkMotion.duration(context),
              builder: (_, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: PunkSurface(
                depth: PunkDepth.floating,
                radius: 19,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ToolHeader(
                      icon: tool.icon,
                      title: title,
                      onMove: move,
                      onDismiss: widget.enabled ? widget.onDismiss : null,
                    ),
                    Flexible(child: widget.palette!),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolHeader extends StatelessWidget {
  const _ToolHeader({
    required this.icon,
    required this.title,
    required this.onMove,
    required this.onDismiss,
  });

  final PunkGlyph icon;
  final String title;
  final ValueChanged<Offset> onMove;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Focus(
      autofocus: true,
      skipTraversal: true,
      child: Semantics(
        header: true,
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onPanUpdate: (event) => onMove(event.delta),
              child: Tooltip(
                message: context.l10n.editMove,
                child: EditorGrip(
                  cursor: SystemMouseCursors.move,
                  builder: (hovered, pressed) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      spacing: 10,
                      children: [
                        PunkSurface(
                          depth: pressed ? PunkDepth.pressed : PunkDepth.raised,
                          hovered: hovered,
                          pressing: pressed,
                          radius: 10,
                          padding: const EdgeInsets.all(6),
                          child: PunkIcon(
                            icon,
                            color: theme.colorScheme.secondary,
                            size: 18,
                          ),
                        ),
                        Expanded(child: heading),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          RippleIcon(
            iconWidget: const PunkIcon(PunkGlyph.close, size: 18),
            size: 18,
            tooltip: MaterialLocalizations.of(context).closeButtonLabel,
            onTap: onDismiss,
          ),
          const Gap(8),
        ],
      ),
    );
  }
}

class _TimelineDivider extends StatefulWidget {
  const _TimelineDivider({
    required this.height,
    required this.onResize,
    required this.onReset,
  });

  final double height;
  final ValueChanged<double> onResize;
  final VoidCallback onReset;

  @override
  State<_TimelineDivider> createState() => _TimelineDividerState();
}

class _TimelineDividerState extends State<_TimelineDivider> {
  bool _focused = false;

  void _expand() => widget.onResize(-16);
  void _shrink() => widget.onResize(16);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      slider: true,
      onIncrease: _expand,
      onDecrease: _shrink,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp): _expand,
          const SingleActivator(LogicalKeyboardKey.arrowDown): _shrink,
          const SingleActivator(LogicalKeyboardKey.enter): widget.onReset,
        },
        child: FocusableActionDetector(
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onVerticalDragUpdate: (event) => widget.onResize(event.delta.dy),
            onDoubleTap: widget.onReset,
            child: Tooltip(
              message: context.l10n.editResize,
              child: EditorGrip(
                cursor: SystemMouseCursors.resizeUpDown,
                builder: (hovered, pressed) {
                  final active = hovered || pressed || _focused;
                  return SizedBox(
                    height: widget.height,
                    child: Center(
                      child: AnimatedContainer(
                        width: active ? 84 : 60,
                        height: active ? 5 : 4,
                        duration: PunkMotion.duration(
                          context,
                          pressing: pressed,
                        ),
                        curve: Curves.easeOutCubic,
                        child: PunkSurface(
                          depth: pressed ? PunkDepth.pressed : PunkDepth.inset,
                          pressing: pressed,
                          color: active
                              ? theme.accentColor
                              : theme.textColorDisabled,
                          radius: 4,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
