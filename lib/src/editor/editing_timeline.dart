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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: LayoutBuilder(builder: _timeline),
      ),
    );
  }

  Widget _timeline(BuildContext context, BoxConstraints box) {
    final theme = Theme.of(context);
    // Keep the group actions and all four crop options reachable even when
    // the window is too narrow for them to share the toolbar.
    final cropByClip = box.maxWidth < 386 + CropControls.width;
    final crop = cropByClip ? null : widget.crop;
    final scale =
        MediaQuery.textScalerOf(context)
            .scale(13)
            .clamp(13.0, double.infinity) /
        13;
    // Reserve the right-hand controls before deciding how much text fits.
    // Selecting a layer or grouping it must not move Add layer or the clock.
    final available =
        box.maxWidth - (crop == null ? 0 : CropControls.width + 6);
    final trimWidth = available >= 810 * scale ? 305 * scale : 0.0;
    final room = available - trimWidth;
    final clockInBar = room >= 700;
    final divider = Divider(
      height: box.maxHeight >= 190 ? 9 : 1,
      color: theme.border,
    );
    return ListenableBuilder(
      listenable: _controller,
      child: _video(context, cropByClip ? widget.crop : null, clockInBar),
      builder: (context, video) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 42,
            child: IgnorePointer(
              ignoring: !_clip.enabled,
              child: ExcludeFocus(
                excluding: !_clip.enabled,
                child: _actions(
                  context,
                  room: room,
                  crop: crop,
                  trimWidth: trimWidth,
                  clockInBar: clockInBar,
                ),
              ),
            ),
          ),
          divider,
          video!,
          divider,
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
    );
  }

  Widget _addLayer(BuildContext context, {required bool compact}) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final enabled = _clip.enabled && _controller.ready;
    final foreground = enabled
        ? theme.buttonTextColorPrimary
        : theme.textColorDisabled;
    return PunkMenu<EditorTool>(
      title: compact ? l10n.editAdd : null,
      tooltip: l10n.editAdd,
      triggerColor: enabled ? theme.buttonColorPrimary : theme.surfaceTertiary,
      triggerShape: const BeveledRectangleBorder(
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(7),
          bottomLeft: Radius.circular(7),
        ),
      ),
      triggerBuilder: (_, _, open, _) => SizedBox(
        width: compact ? 34 : 132,
        height: 34,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8,
          children: [
            PunkIcon(
              PunkGlyph.add,
              semanticLabel: compact ? l10n.editAdd : null,
              size: compact ? 21 : 18,
              color: foreground,
            ),
            if (!compact) ...[
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    l10n.editAdd,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              RotatedBox(
                quarterTurns: open ? 2 : 0,
                child: PunkIcon(
                  PunkGlyph.chevronDown,
                  size: 13,
                  color: foreground,
                ),
              ),
            ],
          ],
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

  Widget _actions(
    BuildContext context, {
    required double room,
    required double trimWidth,
    required bool clockInBar,
    required CropControls? crop,
  }) {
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

    final tight = room < 510;
    return Row(
      spacing: tight ? 2 : 6,
      children: [
        SizedBox(
          width: tight ? 78 : CaptionTimeline.labelWidth - 6,
          child: Row(
            spacing: 8,
            children: [
              _addLayer(context, compact: tight),
              if (count > 0)
                Flexible(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.accentSubtle,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$count',
                          semanticsLabel: l10n.editLayerCount(count),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                            color: theme.accentColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (clockInBar) ...[
          SizedBox(
            height: 22,
            child: VerticalDivider(width: 1, color: theme.border),
          ),
          SizedBox(width: 150, child: _playhead(context)),
        ],
        if (_checked.isNotEmpty || selected?.groupId != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: tight ? 86 : 178),
            child: GroupActions(
              controller: _controller,
              checked: _checked,
              onClear: () => setState(() => _checked = const {}),
              onInspectGroup: widget.onInspectGroup,
              compact: room < 800,
            ),
          ),
        if (selected != null && _checked.isEmpty)
          LayerActions(controller: _controller, reorder: selected.isForeground),
        Expanded(
          child: Text(
            _checked.length > 1
                ? l10n.layerGroupCreate
                : _checked.isNotEmpty
                ? l10n.layerGroupHint
                : selected == null
                ? ''
                : layerName(context, selected),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.textColorSecondary,
            ),
          ),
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
        ?crop,
        if (trimWidth > 0)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: trimWidth),
            child: TrimControls(
              onSetStart: () => _clip.onStart(_clip.position),
              onSetEnd: () => _clip.onEnd(_clip.position),
              onReset: widget.onReset,
            ),
          ),
      ],
    );
  }

  Widget _playhead(BuildContext context, {bool compact = false}) {
    final theme = Theme.of(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        spacing: 9,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact)
            Text(
              context.l10n.timelinePlayheadTime,
              style: TextStyle(
                color: theme.textColorSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          Text(
            timecode(_clip.position),
            style: TextStyle(
              color: theme.colorScheme.secondary,
              fontFeatures: const [FontFeature.tabularFigures()],
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _video(BuildContext context, CropControls? crop, bool clockInBar) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final trim = CustomButton(
      text: l10n.editTrimShort,
      tooltip: l10n.editTrim,
      prefixIcon: PunkGlyph.trimStart,
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 9),
      style: CustomButtonStyle.secondary,
      onTap: _clip.enabled ? widget.onTrim : null,
    );
    return Row(
      children: [
        SizedBox(
          width: CaptionTimeline.labelWidth,
          height: 82,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 2, end: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (crop != null)
                  crop
                else
                  SizedBox(
                    height: 22,
                    child: clockInBar ? null : _playhead(context),
                  ),
                Expanded(
                  child: Row(
                    spacing: 8,
                    children: [
                      if (crop == null) ...[
                        PunkIcon(
                          PunkGlyph.movie,
                          size: 18,
                          color: theme.colorScheme.secondary,
                        ),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              l10n.editVideoTrack,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: theme.textColorPrimary,
                              ),
                            ),
                          ),
                        ),
                      ] else
                        Expanded(child: _playhead(context, compact: true)),
                      trim,
                    ],
                  ),
                ),
              ],
            ),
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
