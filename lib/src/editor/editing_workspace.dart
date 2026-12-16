import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/desktop_header.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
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
  final _scope = FocusScopeNode();
  ValueChanged<EditorHeader?>? _header;
  double? _timelineHeight;
  Offset? _inspector;
  Offset? _library;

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

  @override
  void dispose() {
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
        const SingleActivator(
          LogicalKeyboardKey.escape,
          includeRepeats: false,
        ): () {
          if (widget.controller.gestureActive) {
            widget.controller.cancelGesture();
          } else {
            (widget.onCancelCrop ??
                (widget.tool == null ? widget.onDone : widget.onDismiss))();
          }
        },
    },
    child: FocusScope(
      node: _scope,
      onKeyEvent: widget.enabled && widget.onCancelCrop == null
          ? (_, event) => handleProjectHistory(widget.controller, event)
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
    final theme = Theme.of(context);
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
            MouseRegion(
              cursor: SystemMouseCursors.resizeUpDown,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onVerticalDragUpdate: (event) => setState(() {
                  final current = (_timelineHeight ?? tracks).clamp(min, max);
                  _timelineHeight = (current - event.delta.dy).clamp(min, max);
                }),
                onDoubleTap: () => setState(() => _timelineHeight = null),
                child: Tooltip(
                  message: context.l10n.editResize,
                  child: SizedBox(
                    height: grip,
                    child: Center(
                      child: Container(
                        height: 3,
                        width: 60,
                        decoration: BoxDecoration(
                          color: theme.textColorDisabled,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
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
    final theme = Theme.of(context);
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
            child: Material(
              elevation: 12,
              color: theme.surfacePrimary,
              shape: BeveledRectangleBorder(
                side: BorderSide(color: theme.borderActive),
                borderRadius: const BorderRadius.only(
                  topRight: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ColoredBox(
                    color: theme.surfaceSecondary,
                    child: Row(
                      children: [
                        Expanded(
                          child: MouseRegion(
                            cursor: SystemMouseCursors.move,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              dragStartBehavior: DragStartBehavior.down,
                              onPanUpdate: (event) => setState(() {
                                final current = inspect ? _inspector : _library;
                                final next = clamp(
                                  clamp(current ?? origin) + event.delta,
                                );
                                if (inspect) {
                                  _inspector = next;
                                } else {
                                  _library = next;
                                }
                              }),
                              child: Tooltip(
                                message: l10n.editMove,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    spacing: 10,
                                    children: [
                                      PunkIcon(
                                        tool.icon,
                                        color: theme.colorScheme.secondary,
                                        size: 18,
                                      ),
                                      Expanded(
                                        child: Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                      ),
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
                          tooltip: MaterialLocalizations.of(context)
                              .closeButtonLabel,
                          onTap: widget.enabled ? widget.onDismiss : null,
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                  Flexible(child: widget.palette!),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
