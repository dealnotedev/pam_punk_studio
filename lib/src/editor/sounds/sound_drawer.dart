import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../export/export_card.dart';
import '../../export/export_toggle.dart';
import '../fun/fun_preset.dart';
import '../text/caption.dart';
import '../text/caption_controller.dart';
import '../text/caption_drawer.dart';
import 'fun_panel.dart';
import 'sound_browser.dart';
import 'sound_inspector.dart';
import 'sound_source.dart';

class SoundDrawer extends StatefulWidget {
  const SoundDrawer({
    super.key,
    this.mode = LayerToolMode.combined,
    required this.controller,
    required this.fun,
    required this.onFunChanged,
    required this.sources,
    this.catalog,
    this.muted = false,
    this.onRemoveImport,
    required this.presets,
    required this.importing,
    required this.onImport,
    required this.onAdd,
    required this.onAudition,
    required this.onInsert,
    required this.onSave,
    required this.onDelete,
    required this.onSelect,
    required this.onPreview,
    required this.onSeek,
    required this.onClose,
    required this.position,
    this.positions,
    this.composePreset = false,
    this.onComposed,
  });

  final LayerToolMode mode;
  final CaptionController controller;
  final bool fun;
  final ValueChanged<bool> onFunChanged;
  final Map<String, SoundSource> sources;
  final Map<String, SoundSource>? catalog;
  final bool muted;
  final ValueChanged<String>? onRemoveImport;
  final List<FunPreset> presets;
  final bool importing;
  final VoidCallback onImport;
  final ValueChanged<SoundSource> onAdd;
  final ValueChanged<SoundSource?> onAudition;
  final ValueChanged<FunPreset> onInsert;
  final Future<bool> Function(String, List<Caption>) onSave;
  final ValueChanged<FunPreset> onDelete;
  final ValueChanged<Caption> onSelect;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onClose;
  final Duration position;
  final Stream<Duration>? positions;

  /// Opens the Fun Presets editor for a new preset.
  final bool composePreset;
  final VoidCallback? onComposed;

  @override
  State<SoundDrawer> createState() => _SoundDrawerState();
}

class _SoundDrawerState extends State<SoundDrawer> {
  final _scroll = ScrollController();
  int? _selection;

  @override
  void initState() {
    super.initState();
    _selection = widget.controller.selected?.id;
    widget.controller.addListener(_followSelection);
  }

  @override
  void didUpdateWidget(SoundDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_followSelection);
      widget.controller.addListener(_followSelection);
      _selection = widget.controller.selected?.id;
    }
    if (widget.mode != oldWidget.mode ||
        widget.fun != oldWidget.fun ||
        widget.controller != oldWidget.controller) {
      _showTop();
    }
  }

  void _showTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _followSelection() {
    final id = widget.controller.selected?.id;
    if (id == _selection) return;
    _selection = id;
    if (widget.mode.showsSettings && id != null) _showTop();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_followSelection);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final controller = widget.controller;
    final fun = widget.fun;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final selected = controller.selected;
        return LayerDrawerFrame(
          mode: widget.mode,
          controller: controller,
          scroll: _scroll,
          title: fun ? l10n.funTitle : l10n.soundTitle,
          icon: fun ? PunkGlyph.fun : PunkGlyph.soundFx,
          onClose: widget.onClose,
          children: [
            if (widget.mode == LayerToolMode.combined)
              ExportToggle(
                label: l10n.soundAndFun,
                options: [
                  for (final preset in [false, true])
                    ExportToggleOption(
                      label: preset ? l10n.funTitle : l10n.soundTitle,
                      icon: preset ? PunkGlyph.fun : PunkGlyph.soundFx,
                      dense: true,
                      selected: preset == fun,
                      onTap: () {
                        if (preset != fun) widget.onFunChanged(preset);
                      },
                    ),
                ],
              ),
            if (!controller.ready)
              ExportCard(
                child: Text(
                  controller.loading
                      ? l10n.captionLoading
                      : l10n.captionReadFailed,
                ),
              )
            else if (fun)
              FunPanel(
                mode: widget.mode,
                controller: controller,
                presets: widget.presets,
                onInsert: widget.onInsert,
                onSave: widget.onSave,
                onDelete: widget.onDelete,
                onSelect: widget.onSelect,
                onPreview: widget.onPreview,
                onSeek: widget.onSeek,
                compose: widget.composePreset,
                onComposed: widget.onComposed,
              )
            else ...[
              if (widget.mode.showsSettings && controller.layers.isNotEmpty)
                ExportCard(
                  child: Column(
                    spacing: 10,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.mode == LayerToolMode.combined)
                        _picker(selected?.isSound == true),
                      if (widget.mode == LayerToolMode.inspect &&
                          selected?.isSound == true &&
                          !widget.sources.containsKey(selected?.soundId))
                        SoundImportButton(
                          importing: widget.importing,
                          onImport: widget.onImport,
                        ),
                      if (selected != null && selected.isSound)
                        SoundInspector(
                          key: ValueKey(selected.id),
                          controller: controller,
                          layer: selected,
                          source: widget.sources[selected.soundId],
                          position: widget.position,
                          positions: widget.positions,
                          onPreview: widget.onPreview,
                          onSeek: widget.onSeek,
                        ),
                    ],
                  ),
                ),
              if (widget.mode.showsLibrary)
                SoundBrowser(
                  key: const ValueKey('sound-browser'),
                  standalone: widget.mode == LayerToolMode.insert,
                  sources: widget.catalog ?? widget.sources,
                  muted: widget.muted,
                  onRemoveImport: widget.onRemoveImport,
                  importing: widget.importing,
                  onImport: widget.onImport,
                  onAdd: widget.onAdd,
                  onAudition: widget.onAudition,
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _picker(bool editingSound) {
    final picker = LayerPicker(
      controller: widget.controller,
      onSelect: widget.onSelect,
    );
    if (!editingSound) return picker;
    final actions = LayerActions(controller: widget.controller);
    return LayoutBuilder(
      builder: (context, box) =>
          box.maxWidth < 120 + MediaQuery.textScalerOf(context).scale(155)
          ? Column(
              spacing: 4,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                picker,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
              ],
            )
          : Row(
              spacing: 8,
              children: [
                Expanded(child: picker),
                actions,
              ],
            ),
    );
  }
}
