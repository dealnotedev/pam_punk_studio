import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/menu.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import 'clip_timeline.dart';
import 'crop_controls.dart';
import 'editing_workspace.dart';
import 'group_actions.dart';
import 'source_audio_button.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';
import 'text/caption_drawer.dart';
import 'text/caption_timeline.dart';
import 'timeline_window.dart';

/// The filmstrip owns the time scale. Layer selection and the set being
/// grouped are independent so that inspecting a layer never loses a check.
class EditingTimeline extends StatefulWidget {
  const EditingTimeline({
    super.key,
    required this.controller,
    required this.filmstrip,
    required this.onTool,
    required this.trimOpen,
    required this.onSelect,
    required this.onInspect,
    required this.onInspectGroup,
    required this.onSeek,
    this.crop,
    this.soundPeaks,
  });

  final CaptionController controller;
  final ClipTimeline filmstrip;
  final CropControls? crop;
  final ValueChanged<EditorTool> onTool;
  final bool trimOpen;
  final ValueChanged<Caption> onSelect;
  final ValueChanged<Caption> onInspect;
  final VoidCallback onInspectGroup;
  final ValueChanged<Duration> onSeek;
  final List<double>? Function(String)? soundPeaks;

  @override
  State<EditingTimeline> createState() => _EditingTimelineState();
}

class _EditingTimelineState extends State<EditingTimeline> {
  static const _verticalInset = 3.0;

  Set<int> _checked = const {};
  CaptionController get _controller => widget.controller;
  ClipTimeline get _clip => widget.filmstrip;
  TimelineWindow? _view;
  TimelineWindow? _dragWindow;
  TimelineWindow get _window =>
      _dragWindow ?? _view ?? fullTimeline(_clip.duration);

  void _show(TimelineWindow window) {
    if (!_clip.enabled || _controller.gestureActive || window == _window) {
      return;
    }
    setState(() => _view = window);
  }

  void _zoom(double factor, [double? anchor]) {
    final position =
        context.getInheritedWidgetOfExactType<TimelinePlayhead>()?.position ??
        _clip.position;
    final pivot =
        anchor ??
        (_window.containsTime(position) ? _window.fraction(position) : .5);
    _show(_window.zoom(factor, pivot, _clip.duration));
  }

  void _scroll(PointerSignalEvent event, double width) {
    if (event is! PointerScrollEvent || width <= 0) return;
    final keys = HardwareKeyboard.instance;
    final delta = event.scrollDelta;
    if (keys.isControlPressed && delta.dy != 0) {
      final anchor =
          ((event.localPosition.dx - ClipTimeline.trackInset) / width).clamp(
            0.0,
            1.0,
          );
      _zoom(delta.dy < 0 ? .8 : 1.25, anchor);
    } else if (keys.isShiftPressed || delta.dx != 0) {
      final pixels = delta.dx != 0 ? delta.dx : delta.dy;
      _show(_window.pan(_window.span * (pixels / width), _clip.duration));
    }
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_prune);
  }

  @override
  void didUpdateWidget(EditingTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filmstrip.key != _clip.key ||
        oldWidget.controller != _controller) {
      _view = null;
      _dragWindow = null;
    } else if (oldWidget.filmstrip.duration != _clip.duration) {
      // Resizing a hold or rate interval changes the ruler itself. Keep
      // pixels per second fixed under the pointer until the drag finishes.
      if (_controller.gestureActive) {
        _dragWindow ??= _view ?? fullTimeline(oldWidget.filmstrip.duration);
      } else {
        _fitView();
      }
    }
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
    if (_dragWindow != null && !_controller.gestureActive) {
      setState(() {
        _dragWindow = null;
        _fitView();
      });
    }
    if (_checked.isEmpty) return;
    final remaining = {
      for (final layer in _controller.layers)
        if (layer.groupId == null && _checked.contains(layer.id)) layer.id,
    };
    if (remaining.length != _checked.length) _checked = remaining;
  }

  void _fitView() {
    final view = _view;
    if (view == null) return;
    _view = view.span >= _clip.duration
        ? null
        : view.pan(Duration.zero, _clip.duration);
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
    return TimelineViewport(
      window: _window,
      child: DecoratedBox(
        decoration: theme.cardDecoration,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: LayoutBuilder(builder: _timeline),
        ),
      ),
    );
  }

  Widget _timeline(BuildContext context, BoxConstraints box) {
    final theme = Theme.of(context);
    // Keep precise trim in the toolbar even when crop moves to the filmstrip.
    final cropByClip = box.maxWidth < 396 + CropControls.width;
    final crop = cropByClip ? null : widget.crop;
    final room =
        box.maxWidth - 44 - (crop == null ? 0 : CropControls.width + 6);
    final gap = box.maxHeight >= 196 ? 4.0 : 0.0;
    final divider = Divider(height: 1, color: theme.border);
    return ListenableBuilder(
      listenable: _controller,
      child: _video(context, cropByClip ? widget.crop : null),
      builder: (context, video) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Gap(_verticalInset),
          SizedBox(
            height: 42,
            child: IgnorePointer(
              ignoring: !_clip.enabled,
              child: ExcludeFocus(
                excluding: !_clip.enabled,
                child: _actions(context, room: room, crop: crop),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: gap),
            child: divider,
          ),
          video!,
          if (_controller.layers.isNotEmpty) ...[
            Gap(gap),
            divider,
            Expanded(
              child: Builder(
                builder: (context) => CaptionTimeline(
                  padding: EdgeInsets.only(top: gap, bottom: _verticalInset),
                  controller: _controller,
                  duration: _clip.duration,
                  selection: (start: _clip.start, end: _clip.end),
                  position: TimelinePlayhead.of(context, _clip.position),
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
            ),
          ],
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
      tooltip: compact ? l10n.editAdd : null,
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
      onSelected: enabled ? widget.onTool : null,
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
          width: tight ? 70 : CaptionTimeline.labelWidth - 6,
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
          LayerActions(
            controller: _controller,
            reorder: selected.isForeground,
            reserveOrder: true,
          ),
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
        Semantics(
          expanded: widget.trimOpen,
          child: RippleIcon(
            tooltip: l10n.editTrim,
            size: 20,
            padding: 9,
            borderRadius: BorderRadius.circular(7),
            background: widget.trimOpen
                ? theme.colorScheme.secondary
                : theme.colorScheme.secondary.withValues(alpha: .10),
            iconWidget: PunkIcon(
              EditorTool.trim.icon,
              size: 20,
              color: widget.trimOpen
                  ? theme.colorScheme.onSecondary
                  : theme.colorScheme.secondary,
            ),
            onTap: enabled ? () => widget.onTool(EditorTool.trim) : null,
          ),
        ),
      ],
    );
  }

  Widget _playhead(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final time = timecode(TimelinePlayhead.of(context, _clip.position));
    final label = _clip.timeMap?.plan == null
        ? context.l10n.timeSource
        : context.l10n.timeResult;
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 4, end: 6, bottom: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact)
              Text(
                label,
                style: TextStyle(
                  color: theme.textColorSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            Text(
              time,
              semanticsLabel: compact ? '$label $time' : null,
              style: TextStyle(
                color: theme.colorScheme.secondary,
                fontFeatures: const [FontFeature.tabularFigures()],
                fontSize: compact ? 17 : 21,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scaleControls(BuildContext context, {required bool compact}) {
    final l10n = context.l10n;
    final full = fullTimeline(_clip.duration);
    final fitted = fitTimeline(_clip.duration, _clip.start, _clip.end);
    final view = _window;
    final actions = [
      (PunkGlyph.zoomOut, l10n.timelineZoomOut, view != full, () => _zoom(2)),
      (
        PunkGlyph.fitSelection,
        l10n.timelineFit,
        view != fitted,
        () => _show(fitted),
      ),
      (
        PunkGlyph.showAll,
        l10n.timelineShowAll,
        view != full,
        () => _show(full),
      ),
      (
        PunkGlyph.zoomIn,
        l10n.timelineZoomIn,
        view.span > const Duration(milliseconds: 100),
        () => _zoom(.5),
      ),
    ];
    if (compact) {
      return PunkMenu<int>(
        icon: PunkGlyph.fitSelection,
        tooltip: l10n.timelineZoom,
        inline: true,
        items: [
          for (final (i, item) in actions.indexed)
            PunkMenuItem(
              value: i,
              icon: item.$1,
              label: item.$2,
              enabled: item.$3,
            ),
        ],
        onSelected: _clip.enabled ? (i) => actions[i].$4() : null,
      );
    }
    return Row(
      spacing: 6,
      children: [
        for (final (icon, label, enabled, action) in actions)
          RippleIcon(
            size: 17,
            padding: 7,
            tooltip: label,
            borderRadius: BorderRadius.circular(5),
            iconWidget: PunkIcon(icon, size: 17),
            onTap: _clip.enabled && enabled ? action : null,
          ),
      ],
    );
  }

  Widget _video(BuildContext context, CropControls? crop) {
    return Row(
      children: [
        SizedBox(
          width: CaptionTimeline.labelWidth,
          height: 82,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ?crop,
              Expanded(
                child: Row(
                  children: [
                    if (_controller.source?.hasAudio == true) ...[
                      ListenableBuilder(
                        listenable: _controller,
                        builder: (context, _) => SourceAudioButton(
                          muted: _controller.sourceMuted,
                          onChanged: _clip.enabled && _controller.ready
                              ? _controller.setSourceMuted
                              : null,
                        ),
                      ),
                      const Gap(8),
                    ] else
                      const Gap(6),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Builder(
                          builder: (context) =>
                              _playhead(context, compact: crop != null),
                        ),
                      ),
                    ),
                    if (crop != null) _scaleControls(context, compact: true),
                  ],
                ),
              ),
              if (crop == null) _scaleControls(context, compact: false),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth - 2 * ClipTimeline.trackInset;
              return Listener(
                onPointerSignal: (event) => _scroll(event, width),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: ClipTimeline.trackInset,
                      ),
                      child: _TimelineLabels(
                        window: _window,
                        width: width,
                        duration: _clip.duration,
                        onPan: _clip.enabled
                            ? (fraction) => _show(
                                _window.pan(
                                  _window.span * fraction,
                                  _clip.duration,
                                ),
                              )
                            : null,
                      ),
                    ),
                    _clip,
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TimelineLabels extends StatelessWidget {
  const _TimelineLabels({
    required this.window,
    required this.width,
    required this.duration,
    required this.onPan,
  });

  final TimelineWindow window;
  final double width;
  final Duration duration;
  final ValueChanged<double>? onPan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (width <= 0) return const SizedBox(height: 16);
    final step = window.tickStep(width);
    final ms = step < const Duration(seconds: 1);
    final labelWidth = (ms ? 80.0 : 58.0).clamp(0.0, width);
    final zoomed = window.span < duration;
    final scale = fullTimeline(duration);
    Widget label(Duration time) {
      final x = window.fraction(time) * width;
      final left = (x - labelWidth / 2).clamp(0.0, width - labelWidth);
      final alignment = (2 * (x - left) / labelWidth - 1).clamp(-1.0, 1.0);
      return Positioned(
        left: left,
        width: labelWidth,
        top: 0,
        bottom: 0,
        child: Align(
          alignment: Alignment(alignment, 0),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              timecode(time, showMilliseconds: ms),
              style: TextStyle(
                color: theme.textColorSecondary,
                fontSize: 11,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }

    final labels = SizedBox(
      height: 16,
      child: Stack(
        children: [
          if (zoomed)
            Positioned(
              left: scale.fraction(window.start) * width,
              width:
                  width * window.span.inMicroseconds / duration.inMicroseconds,
              height: 2,
              bottom: 0,
              child: ColoredBox(color: theme.accentColor),
            ),
          for (final t in window.ticks(step)) label(t),
        ],
      ),
    );
    if (!zoomed || onPan == null) return labels;
    return Tooltip(
      message: context.l10n.timelinePan,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (e) => onPan!(-e.delta.dx / width),
          child: labels,
        ),
      ),
    );
  }
}
