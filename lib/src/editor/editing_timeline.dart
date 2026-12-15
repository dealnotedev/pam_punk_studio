import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import 'clip_timeline.dart';
import 'crop_controls.dart';
import 'editing_workspace.dart';
import 'group_actions.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';
import 'text/caption_drawer.dart';
import 'text/caption_timeline.dart';
import 'trim_controls.dart';

/// The filmstrip owns the time scale. Layer selection and the set being
/// grouped are independent so that inspecting a layer never loses a check.
class EditingTimeline extends StatefulWidget {
  const EditingTimeline({
    super.key,
    required this.controller,
    required this.filmstrip,
    required this.onAdd,
    required this.onSelect,
    required this.onInspect,
    required this.onInspectGroup,
    required this.onTrim,
    required this.onReset,
    required this.onSeek,
    this.crop,
    this.soundPeaks,
  });

  final CaptionController controller;
  final ClipTimeline filmstrip;
  final CropControls? crop;
  final ValueChanged<EditorTool> onAdd;
  final ValueChanged<Caption> onSelect;
  final ValueChanged<Caption> onInspect;
  final VoidCallback onInspectGroup;
  final VoidCallback onTrim;
  final VoidCallback onReset;
  final ValueChanged<Duration> onSeek;
  final List<double>? Function(String)? soundPeaks;

  @override
  State<EditingTimeline> createState() => _EditingTimelineState();
}

class _EditingTimelineState extends State<EditingTimeline> {
  Set<int> _checked = const {};
  CaptionController get _controller => widget.controller;
  ClipTimeline get _clip => widget.filmstrip;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_prune);
  }

  @override
  void didUpdateWidget(EditingTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _controller) {
      oldWidget.controller.removeListener(_prune);
      _checked = const {};
      _controller.addListener(_prune);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_prune);
    super.dispose();
  }

  void _prune() {
    if (_checked.isEmpty) return;
    final remaining = {
      for (final layer in _controller.layers)
        if (layer.groupId == null && _checked.contains(layer.id)) layer.id,
    };
    if (remaining.length != _checked.length) _checked = remaining;
  }

  void _check(int id) {
    setState(() {
      _checked = {..._checked};
      if (!_checked.add(id)) _checked.remove(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: ListenableBuilder(
          listenable: _controller,
          child: _video(context),
          builder: (context, video) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 42,
                child: IgnorePointer(
                  ignoring: !_clip.enabled,
                  child: ExcludeFocus(
                    excluding: !_clip.enabled,
                    child: _actions(context),
                  ),
                ),
              ),
              video!,
              Expanded(
                child: _controller.layers.isEmpty
                    ? Center(
                        child: Text(
                          context.l10n.editEmpty,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.textColorSecondary,
                          ),
                        ),
                      )
                    : CaptionTimeline(
                        controller: _controller,
                        duration: _clip.duration,
                        position: _clip.position,
                        frameRate: _clip.frameRate,
                        enabled: _clip.enabled,
                        onSeek: widget.onSeek,
                        onSelect: widget.onSelect,
                        onInspect: widget.onInspect,
                        checked: _checked,
                        onCheck: _check,
                        soundPeaks: widget.soundPeaks,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _addLayer(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final enabled = _clip.enabled && _controller.ready;
    return PunkMenu<EditorTool>(
      title: l10n.editAdd,
      tooltip: l10n.editAdd,
      triggerColor: enabled ? theme.buttonColorPrimary : theme.surfaceTertiary,
      triggerShape: const BeveledRectangleBorder(
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(7),
          bottomLeft: Radius.circular(7),
        ),
      ),
      triggerBuilder: (_, _, _, _) => SizedBox.square(
        dimension: 34,
        child: Center(
          child: PunkIcon(
            PunkGlyph.add,
            semanticLabel: l10n.editAdd,
            size: 21,
            color: enabled
                ? theme.buttonTextColorPrimary
                : theme.textColorDisabled,
          ),
        ),
      ),
      onSelected: enabled ? widget.onAdd : null,
      items: [
        for (final tool in EditorTool.values)
          if (tool != EditorTool.trim)
            PunkMenuItem(value: tool, label: tool.label(l10n), icon: tool.icon),
      ],
    );
  }

  Widget _actions(BuildContext context) {
    final framing = widget.crop;
    if (framing != null && framing.editing) return framing;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final selected = _controller.selected;
    final count = _controller.layers.length;
    final enabled = _clip.enabled && _controller.ready;
    Widget history(PunkGlyph icon, String tooltip, VoidCallback? action) =>
        RippleIcon(
          size: 18,
          padding: 6,
          borderRadius: BorderRadius.circular(5),
          iconWidget: PunkIcon(icon, size: 18),
          tooltip: tooltip,
          onTap: enabled ? action : null,
        );

    return LayoutBuilder(
      builder: (context, box) {
        final scale =
            MediaQuery.textScalerOf(context)
                .scale(13)
                .clamp(13.0, double.infinity) /
            13;
        final tight = box.maxWidth < 610 * scale;
        final compact = box.maxWidth < 866 * scale;
        final showTrim = box.maxWidth >= 1180 * scale;
        final shortCount =
            tight && _checked.isEmpty && selected?.groupId != null;
        return Row(
          spacing: box.maxWidth < 420
              ? 0
              : tight
              ? 2
              : 6,
          children: [
            SizedBox(
              width: shortCount
                  ? 58
                  : compact
                  ? 124
                  : CaptionTimeline.labelWidth - 6,
              child: Row(
                spacing: tight ? 4 : 8,
                children: [
                  _addLayer(context),
                  Expanded(
                    child: Text(
                      shortCount ? '$count' : l10n.editLayerCount(count),
                      semanticsLabel: l10n.editLayerCount(count),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_checked.isNotEmpty || selected?.groupId != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: tight ? 86 : 178),
                child: GroupActions(
                  controller: _controller,
                  checked: _checked,
                  onClear: () => setState(() => _checked = const {}),
                  onInspectGroup: widget.onInspectGroup,
                  compact: compact,
                ),
              ),
            if (selected != null && _checked.isEmpty) ...[
              if (compact)
                RippleIcon(
                  iconWidget: const PunkIcon(PunkGlyph.edit, size: 17),
                  size: 17,
                  padding: 6,
                  tooltip: l10n.funEdit,
                  onTap: () => widget.onInspect(selected),
                )
              else
                CustomButton(
                  text: l10n.funEdit,
                  prefixIcon: PunkGlyph.edit,
                  style: CustomButtonStyle.secondary,
                  onTap: () => widget.onInspect(selected),
                ),
              LayerActions(
                controller: _controller,
                reorder: selected.isForeground,
              ),
            ],
            if (shortCount)
              const Spacer()
            else
              Expanded(
                child: Text(
                  _checked.length > 1
                      ? l10n.layerGroupCreate
                      : _checked.isNotEmpty
                      ? l10n.layerGroupHint
                      : selected != null
                      ? layerName(context, selected)
                      : count > 0
                      ? l10n.editSelectHint
                      : l10n.clipTimeline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textColorSecondary,
                  ),
                ),
              ),
            if (framing != null)
              SizedBox(
                width: tight
                    ? 34
                    : compact
                    ? 104 * scale
                    : 148 * scale,
                child: framing,
              ),
            history(
              PunkGlyph.undo,
              l10n.captionUndo,
              _controller.canUndo ? _controller.undo : null,
            ),
            history(
              PunkGlyph.redo,
              l10n.captionRedo,
              _controller.canRedo ? _controller.redo : null,
            ),
            if (showTrim)
              SizedBox(
                width: 305 * scale,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TrimControls(
                    onSetStart: () => _clip.onStart(_clip.position),
                    onSetEnd: () => _clip.onEnd(_clip.position),
                    onReset: widget.onReset,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _video(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Row(
      children: [
        SizedBox(
          width: CaptionTimeline.labelWidth,
          child: Column(
            spacing: 5,
            children: [
              CustomButton(
                text: l10n.editTrim,
                prefixIcon: PunkGlyph.trimStart,
                style: CustomButtonStyle.secondary,
                onTap: _clip.enabled ? widget.onTrim : null,
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  timecode(_clip.position),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.secondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 16,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ClipTimeline.trackInset,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final t in [
                        Duration.zero,
                        _clip.duration ~/ 2,
                        _clip.duration,
                      ])
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              timecode(
                                t,
                                showMilliseconds: _clip.duration.inSeconds < 3,
                              ),
                              style: TextStyle(
                                color: theme.textColorSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _clip,
            ],
          ),
        ),
      ],
    );
  }
}
