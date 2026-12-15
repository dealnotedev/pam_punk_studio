import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/workspace_toolbar.dart';
import '../export/export_drawer.dart';
import 'text/caption_controller.dart';

enum EditorTool {
  text(PunkGlyph.text),
  stickers(PunkGlyph.sticker),
  effects(PunkGlyph.effects),
  time(PunkGlyph.speedTime),
  sounds(PunkGlyph.soundFx),
  fun(PunkGlyph.fun),
  trim(PunkGlyph.trimStart);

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
    required this.onAdd,
    required this.onDismiss,
    required this.onDone,
    required this.onExport,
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
  final ValueChanged<EditorTool> onAdd;
  final VoidCallback onDismiss;
  final VoidCallback onDone;
  final VoidCallback onExport;

  @override
  State<EditingWorkspace> createState() => _EditingWorkspaceState();
}

class _EditingWorkspaceState extends State<EditingWorkspace> {
  final _scope = FocusScopeNode();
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
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  KeyEventResult _historyShortcut(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (!widget.enabled ||
        event is KeyUpEvent ||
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
      widget.controller.undo();
    } else if (z || (y && !keys.isShiftPressed)) {
      widget.controller.redo();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      if (widget.enabled)
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            widget.tool == null ? widget.onDone : widget.onDismiss,
    },
    child: FocusScope(
      node: _scope,
      onKeyEvent: _historyShortcut,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkspaceToolbar(
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) => _toolbar(context),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: LayoutBuilder(builder: _layout),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _toolbar(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final controller = widget.controller;
    final enabled = widget.enabled;
    final tools = EditorTool.values.where((tool) => tool != EditorTool.trim);
    final add = enabled && controller.ready ? widget.onAdd : null;
    return LayoutBuilder(
      builder: (context, box) {
        final scale = math.max(
          1.0,
          MediaQuery.textScalerOf(context).scale(12) / 12,
        );
        final compact = box.maxWidth < 610 * scale;
        final labels = box.maxWidth >= 290 + 695 * scale;
        final filenameWidth = (box.maxWidth - (labels ? 970 : 610) * scale)
            .clamp(0.0, 152 * scale);
        Widget action(PunkGlyph icon, String label, VoidCallback? onTap) =>
            RippleIcon(
              size: 18,
              padding: 8,
              borderRadius: BorderRadius.circular(6),
              iconWidget: PunkIcon(
                icon,
                size: 18,
                color: theme.textColorPrimary,
              ),
              tooltip: label,
              onTap: enabled ? onTap : null,
            );
        return Row(
          spacing: compact ? 4 : 8,
          children: [
            if (compact)
              action(PunkGlyph.check, l10n.editExit, widget.onDone)
            else
              CustomButton(
                text: l10n.editDone,
                tooltip: l10n.editExit,
                prefixIcon: PunkGlyph.check,
                style: CustomButtonStyle.secondary,
                onTap: enabled ? widget.onDone : null,
              ),
            if (compact)
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PunkMenu<EditorTool>(
                    label: l10n.editAdd,
                    icon: PunkGlyph.add,
                    onSelected: add,
                    items: [
                      for (final tool in tools)
                        PunkMenuItem(
                          value: tool,
                          label: tool.label(l10n),
                          icon: tool.icon,
                        ),
                    ],
                  ),
                ),
              )
            else ...[
              if (filenameWidth >= 80)
                SizedBox(
                  width: filenameWidth,
                  child: Tooltip(
                    message: widget.filename,
                    child: Text(
                      widget.filename,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      if (box.maxWidth >= 1230 * scale) ...[
                        Text(
                          l10n.editAdd,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.textColorSecondary,
                          ),
                        ),
                        SizedBox(
                          height: 20,
                          child: VerticalDivider(color: theme.border),
                        ),
                      ],
                      for (final tool in tools) _toolButton(tool, labels, add),
                    ],
                  ),
                ),
              ),
            ],
            action(
              PunkGlyph.undo,
              l10n.captionUndo,
              controller.canUndo ? controller.undo : null,
            ),
            action(
              PunkGlyph.redo,
              l10n.captionRedo,
              controller.canRedo ? controller.redo : null,
            ),
            ExportButton(onTap: enabled ? widget.onExport : null),
          ],
        );
      },
    );
  }

  Widget _toolButton(
    EditorTool tool,
    bool labels,
    ValueChanged<EditorTool>? add,
  ) {
    final theme = Theme.of(context);
    final label = tool.label(context.l10n);
    final active = widget.tool == tool && !widget.inspecting;
    final color = active ? theme.colorScheme.secondary : theme.accentColor;
    final button = Material(
      color: active ? theme.accentSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: add == null ? null : () => add(tool),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              PunkIcon(
                tool.icon,
                size: 19,
                color: add == null ? theme.textColorDisabled : color,
              ),
              if (labels)
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: add == null
                        ? theme.textColorDisabled
                        : theme.textColorPrimary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: add != null,
      selected: active,
      child: Tooltip(
        message: tool == EditorTool.text ? context.l10n.captionAdd : label,
        excludeFromSemantics: labels,
        child: button,
      ),
    );
  }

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
            SizedBox(height: tracks, child: widget.timeline),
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
    final height = math.min(
      space.height,
      trim ? 240.0 : (previewHeight - top - 8).clamp(320.0, 680.0),
    );
    final dx = space.width - width;
    final dy = space.height - height;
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
    );
  }
}
