import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/menu.dart';
import '../../app/ui/punk_toggle.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/units.dart';
import '../../export/export_card.dart';
import '../../export/export_toggle.dart';
import '../fun/fun_library.dart';
import '../fun/fun_preset.dart';
import '../group_actions.dart';
import '../text/caption.dart';
import '../text/caption_controller.dart';
import '../text/caption_drawer.dart';
import '../timeline_timecodes.dart';
import '../video_clock.dart';
import 'library_text_field.dart';
import 'preset_tile.dart';

class FunPanel extends StatefulWidget {
  const FunPanel({
    super.key,
    this.mode = LayerToolMode.combined,
    required this.controller,
    required this.presets,
    required this.onInsert,
    required this.onSave,
    required this.onDelete,
    required this.onSelect,
    required this.onPreview,
    required this.onSeek,
    this.compose = false,
    this.onComposed,
  });

  final LayerToolMode mode;
  final CaptionController controller;
  final List<FunPreset> presets;
  final ValueChanged<FunPreset> onInsert;
  final Future<bool> Function(String, List<Caption>) onSave;
  final ValueChanged<FunPreset> onDelete;
  final ValueChanged<Caption> onSelect;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onSeek;

  /// Opens the preset editor, for example from **Save as preset**.
  final bool compose;

  /// Lets the caller reset [compose] once the editor is open.
  final VoidCallback? onComposed;

  @override
  State<FunPanel> createState() => _FunPanelState();
}

enum _Collection { studio, time, saved }

class _FunPanelState extends State<FunPanel> {
  _Collection _collection = _Collection.studio;
  int _moveRevision = 0;
  bool _creating = false;
  CaptionController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    if (widget.compose) _requestCompose();
  }

  @override
  void didUpdateWidget(FunPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.compose && !oldWidget.compose) _requestCompose();
  }

  void _requestCompose() {
    _creating = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onComposed?.call();
    });
  }

  void _compose(bool creating) {
    setState(() => _creating = creating);
    Scrollable.maybeOf(context)?.position.jumpTo(0);
  }

  void _move(Duration time) {
    Caption? conflict;
    if (_controller.withTimelineSeek(
      () => _controller.moveGroup(
        time,
        timeline: true,
        onConflict: (other) => conflict = other,
      ),
    )) {
      widget.onSeek(_controller.timelineGroupBounds!.start);
      return;
    }
    // Recreate the timecode field with the unchanged group position.
    setState(() => _moveRevision++);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            conflict == null
                ? context.l10n.funMoveBlocked
                : timeConflictLabel(context, _controller, conflict!),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final groupSettings = _controller.selected?.groupId == null
        ? null
        : _GroupSettings(
            key: ValueKey(_moveRevision),
            showActions: widget.mode == LayerToolMode.combined,
            controller: _controller,
            onSelect: widget.onSelect,
            onPreview: widget.onPreview,
            onMove: _move,
          );
    if (widget.mode == LayerToolMode.inspect) {
      return groupSettings == null
          ? const SizedBox.shrink()
          : ExportCard(child: groupSettings);
    }
    if (_creating) {
      return _PresetEditor(
        controller: _controller,
        onSave: widget.onSave,
        onDone: (saved) {
          if (saved) _collection = _Collection.saved;
          _compose(false);
        },
      );
    }
    // Layer order follows compositing. A group's earliest member can be a
    // different layer from its last member in the stack.
    final groups = <int, Caption>{};
    if (widget.mode == LayerToolMode.combined) {
      for (final layer in _controller.layers) {
        final id = layer.groupId;
        if (id == null) continue;
        final first = groups[id];
        final span = _controller.timelineSpan(layer);
        if (first == null || span.start < first.start) groups[id] = span;
      }
    }
    final occurrences = <String, int>{};
    String groupLabel(Caption first) {
      final label =
          '${first.groupName} · ${VideoClock.of(_controller).format(first.start)}';
      final index = occurrences.update(
        label,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      return index == 1 ? label : '$label ($index)';
    }

    final presets = widget.presets.where(
      (preset) => switch (_collection) {
        _Collection.studio => !preset.custom && !preset.hasTime,
        _Collection.time => !preset.custom && preset.hasTime,
        _Collection.saved => preset.custom,
      },
    );
    final theme = Theme.of(context);
    return Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (groups.isNotEmpty)
          ExportCard(
            child: Column(
              spacing: 10,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PunkMenu<int>.choice(
                  tooltip: l10n.funSelectGroup,
                  placeholder: l10n.funGroupsInClip,
                  value: _controller.selected?.groupId,
                  items: [
                    for (final entry in groups.entries)
                      PunkMenuItem(
                        label: groupLabel(entry.value),
                        value: entry.key,
                        icon: PunkGlyph.layers,
                      ),
                  ],
                  onSelected: (id) {
                    _controller.selectGroup(groups[id]!.id);
                    widget.onSeek(_controller.timelineGroupBounds!.start);
                  },
                ),
                ?groupSettings,
              ],
            ),
          ),
        ExportCard(
          child: Column(
            spacing: 10,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_controller.layers.isNotEmpty)
                CustomButton(
                  text: l10n.funNew,
                  style: CustomButtonStyle.secondary,
                  prefixIcon: PunkGlyph.add,
                  onTap: () => _compose(true),
                ),
              LayoutBuilder(
                builder: (context, box) => ExportToggle(
                  label: l10n.funTitle,
                  axis:
                      box.maxWidth < MediaQuery.textScalerOf(context).scale(210)
                      ? Axis.vertical
                      : Axis.horizontal,
                  options: [
                    for (final (collection, label, icon) in [
                      (_Collection.studio, l10n.funStudio, PunkGlyph.fun),
                      (_Collection.time, l10n.funTime, PunkGlyph.speedTime),
                      (
                        _Collection.saved,
                        l10n.funCustom,
                        PunkGlyph.savedPreset,
                      ),
                    ])
                      ExportToggleOption(
                        selected: _collection == collection,
                        label: label,
                        icon: icon,
                        dense: true,
                        onTap: () => setState(() => _collection = collection),
                      ),
                  ],
                ),
              ),
              if (_collection == _Collection.time)
                Text(
                  l10n.funTimeHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textColorSecondary,
                  ),
                ),
              if (presets.isEmpty)
                Text(
                  _controller.layers.isEmpty ? l10n.funNoLayers : l10n.funEmpty,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textColorSecondary,
                  ),
                )
              else
                LayerTileGrid(
                  children: [
                    for (final preset in presets)
                      PresetTile(
                        key: ValueKey(preset.id),
                        preset: preset,
                        onTap: () => widget.onInsert(preset),
                        onDelete: () => widget.onDelete(preset),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GroupSettings extends StatelessWidget {
  const _GroupSettings({
    super.key,
    required this.showActions,
    required this.controller,
    required this.onSelect,
    required this.onPreview,
    required this.onMove,
  });
  final bool showActions;
  final CaptionController controller;
  final ValueChanged<Caption> onSelect;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onMove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final group = controller.selectedGroup;
    final timed = group.any((l) => l.isTime);
    final (:start, :end) = controller.timelineGroupBounds!;
    final recording = timed && !group.any((l) => l.outputTime)
        ? controller.groupBounds
        : null;
    return Column(
      spacing: 6,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TimecodeField(
          key: ValueKey(group.first.groupId),
          label: l10n.funStart,
          enabled: controller.ready,
          clock: VideoClock.of(controller),
          value: start,
          bounds: (
            min: Duration.zero,
            max: controller.timelineDuration - (end - start),
          ),
          onChanged: (time) {
            // A timeline press can change selection before this field blurs.
            if (controller.selected?.groupId == group.first.groupId) {
              onMove(time);
            }
          },
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${l10n.funEnd} · ${VideoClock.of(controller).format(end)}',
              style: theme.textTheme.bodySmall,
            ),
            if (recording != null)
              Text(
                '${l10n.funSourceLength} · ${formatSeconds(l10n, recording.end - recording.start)}',
                style: theme.textTheme.bodySmall,
              ),
            Text(
              '${timed ? l10n.funOutputLength : l10n.effectDuration} · ${formatSeconds(l10n, end - start)}',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        for (final layer in group)
          Semantics(
            button: true,
            label: l10n.funEdit,
            child: Material(
              color: theme.inputBackground,
              borderRadius: BorderRadius.circular(5),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onSelect(layer),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  child: Row(
                    spacing: 6,
                    children: [
                      PunkIcon(
                        layerGlyph(layer),
                        size: 16,
                        color: theme.accentColor,
                      ),
                      Expanded(
                        child: Text(
                          layerName(context, layer),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                      Text(
                        '+${formatSeconds(l10n, controller.timelineSpan(layer).start - start)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.textColorSecondary,
                        ),
                      ),
                      const PunkIcon(PunkGlyph.chevronRight, size: 14),
                    ],
                  ),
                ),
              ),
            ),
          ),
        CustomButton(
          text: l10n.funPreview,
          style: CustomButtonStyle.primary,
          prefixIcon: PunkGlyph.play,
          onTap: onPreview,
        ),
        if (showActions)
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: CustomButton(
                  text: l10n.funUngroup,
                  prefixIcon: PunkGlyph.ungroup,
                  style: CustomButtonStyle.secondary,
                  onTap: controller.ungroup,
                ),
              ),
              RippleIcon(
                size: 17,
                padding: 8,
                tooltip: l10n.funRemove,
                iconWidget: PunkIcon(
                  PunkGlyph.delete,
                  size: 17,
                  color: theme.colorScheme.error,
                ),
                onTap: () => confirmGroupRemoval(context, controller),
              ),
            ],
          ),
      ],
    );
  }
}

class _PresetEditor extends StatefulWidget {
  const _PresetEditor({
    required this.controller,
    required this.onSave,
    required this.onDone,
  });

  final CaptionController controller;
  final Future<bool> Function(String, List<Caption>) onSave;
  final ValueChanged<bool> onDone;

  @override
  State<_PresetEditor> createState() => _PresetEditorState();
}

class _PresetEditorState extends State<_PresetEditor> {
  final _name = TextEditingController();
  final _selected = <int>{};
  bool _saving = false;

  // Start from what the user picked: the selected group, the checked
  // layers, then the selected layer. Never tick every layer by default.
  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    final checked = controller.checked;
    final group = controller.groupSelected || checked.isEmpty
        ? controller.selectedGroup
        : const <Caption>[];
    _name.text = (group.firstOrNull?.groupName ?? '').characters
        .take(FunLibrary.maxNameLength)
        .toString();
    _selected.addAll(
      group.isNotEmpty
          ? group.map((layer) => layer.id)
          : checked.isNotEmpty
          ? checked
          : [?controller.selected?.id],
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(List<Caption> layers) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.onSave(_name.text.trim(), layers);
      if (mounted && saved) widget.onDone(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final layers = widget.controller.layers;
    final order = layerStackOrder(layers);
    final chosen = layers.where((l) => _selected.contains(l.id)).toList();
    final all = chosen.length == layers.length;
    return ExportCard(
      child: Column(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LibraryTextField(
            label: l10n.funName,
            controller: _name,
            maxCharacters: FunLibrary.maxNameLength,
            onChanged: (_) => setState(() {}),
          ),
          CustomButton(
            text: l10n.funSave,
            prefixIcon: PunkGlyph.savedPreset,
            style: CustomButtonStyle.primary,
            loading: _saving,
            onTap: _saving || _name.text.trim().isEmpty || chosen.isEmpty
                ? null
                : () => _save(chosen),
          ),
          CustomButton(
            text: MaterialLocalizations.of(context).cancelButtonLabel,
            style: CustomButtonStyle.secondary,
            onTap: _saving ? null : () => widget.onDone(false),
          ),
          const Divider(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${l10n.funPick} · ${chosen.length}/${layers.length}',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              CustomButton(
                text: all ? l10n.funSelectNone : l10n.funSelectAll,
                style: CustomButtonStyle.secondary,
                onTap: _saving
                    ? null
                    : () => setState(() {
                        _selected.clear();
                        if (!all) {
                          _selected.addAll(layers.map((layer) => layer.id));
                        }
                      }),
              ),
            ],
          ),
          for (final layer in layers)
            PunkCheckbox(
              key: ValueKey(layer.id),
              dense: true,
              label: layerLabel(
                context,
                order[layer.id],
                widget.controller.timelineSpan(layer),
                clock: VideoClock.of(widget.controller),
              ),
              value: _selected.contains(layer.id),
              onChanged: _saving
                  ? null
                  : (checked) => setState(() {
                      if (checked) {
                        _selected.add(layer.id);
                      } else {
                        _selected.remove(layer.id);
                      }
                    }),
            ),
        ],
      ),
    );
  }
}
