import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerPanZoomUpdateEvent,
        PointerScrollEvent,
        PointerSignalEvent;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/menu.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import 'clip_timeline.dart';
import 'crop_controls.dart';
import 'editing_workspace.dart';
import 'group_actions.dart';
import 'layer_commands.dart';
import 'source_audio_button.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';
import 'text/caption_drawer.dart';
import 'text/caption_timeline.dart';
import 'timeline_window.dart';
import 'video_clock.dart';

/// The filmstrip owns the time scale. Layer selection and the set being
/// grouped are independent so that inspecting a layer never loses a check.
/// Every time shown here is video time: 0:00 is the start of the cut.
/// The checks live in [CaptionController.checked], so the preset editor and
/// Esc can read them too.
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
    this.onScrub,
    this.onSelectGroup,
    this.onSavePreset,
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

  /// A click or drag on an empty layer track. Like the filmstrip, it keeps
  /// playback running. Defaults to [onSeek].
  final ValueChanged<Duration>? onScrub;

  /// Selects a whole group from its header row or bar. Defaults to
  /// [CaptionController.selectGroup].
  final ValueChanged<Caption>? onSelectGroup;

  /// Opens the preset editor with the checked layers or the selected group.
  final VoidCallback? onSavePreset;
  final List<double>? Function(String)? soundPeaks;

  @override
  State<EditingTimeline> createState() => _EditingTimelineState();
}

class _EditingTimelineState extends State<EditingTimeline> {
  static const _verticalInset = 3.0;
  static const _toolbarHeight = 42.0;

  /// Leaving and reopening the layer editor keeps the view of the same cut.
  static final _views =
      Expando<
        ({
          Key? clip,
          Duration duration,
          Duration start,
          Duration end,
          TimelineWindow? view,
        })
      >('timeline view');

  final _menu = PunkContextMenuController();
  CaptionController get _controller => widget.controller;
  ClipTimeline get _clip => widget.filmstrip;
  TimelineWindow? _view;
  TimelineWindow? _dragWindow;
  bool _resizingSpeed = false;
  Duration? _edgeSeek;
  // A drag that ends where it started sends no notification. Never let its
  // frozen scale outlive the gesture.
  TimelineWindow get _window =>
      (_controller.gestureActive ? _dragWindow : null) ??
      _view ??
      fullTimeline(_clip.duration);
  Duration? _followed;
  int? _revealed;
  double _pinch = 1;

  /// The user zoomed or panned away from the playhead. Playback leaves the
  /// view alone until the playhead is back in view.
  bool _userMoved = false;

  void _show(TimelineWindow window) {
    if (!_clip.enabled || _controller.gestureActive || window == _window) {
      return;
    }
    setState(() {
      _dragWindow = null;
      _view = window == fullTimeline(_clip.duration) ? null : window;
    });
  }

  /// A view the user chose stays put during playback.
  void _choose(TimelineWindow window) {
    _userMoved = true;
    _show(window);
  }

  /// Panning keeps the scale, so a drag past the edge can scroll the view.
  void _reveal(Duration time) {
    final window = _window;
    if (!_clip.enabled || window.containsTime(time)) return;
    final by = time < window.start ? time - window.start : time - window.end;
    _panView(window.pan(by, _clip.duration));
  }

  // Page along when playback or a seek moves the playhead out of view. A
  // zoom or pan that leaves it outside stays where the user put it.
  void _follow(Duration position) {
    final previous = _followed;
    _followed = position;
    if (previous == null || previous == position) return;
    // A preview seek can arrive after pointer-up. The handle owns the
    // viewport for this edit, even when its last frame is just off screen.
    final preview = _edgeSeek;
    _edgeSeek = null;
    if (_resizingSpeed || preview == position) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _followed != position || _resizingSpeed) return;
      final window = _window;
      if (window.containsTime(position)) {
        _userMoved = false;
        return;
      }
      if (_userMoved) return;
      final start = position > window.end
          ? position - window.span ~/ 10
          : position - window.span * 9 ~/ 10;
      _show(window.pan(start - window.start, _clip.duration));
    });
  }

  // A layer selected on the canvas or in the inspector scrolls into view. A
  // selected group stays put while any part of it is in view.
  void _revealSelection() {
    final selected = _controller.selected;
    if (selected?.id == _revealed) return;
    _revealed = selected?.id;
    if (selected == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controller.selected?.id != selected.id) return;
      final (start: from, end: to) = _controller.selectionBounds()!;
      final window = _window;
      if (window.intersects(from, to) || window.containsTime(from)) {
        return;
      }
      final start = from - window.span ~/ 10;
      _show(window.pan(start - window.start, _clip.duration));
    });
  }

  // A short cut of a long recording opens fitted to the cut.
  TimelineWindow? _fitCut() {
    final cut = _clip.end - _clip.start;
    if (cut <= Duration.zero ||
        cut.inMicroseconds >= _clip.duration.inMicroseconds * .6) {
      return null;
    }
    return fitTimeline(_clip.duration, _clip.start, _clip.end);
  }

  // A speed handle can change the duration and finish between two builds.
  // Keep the previous manual view intact until the handle commits, so
  // cancelling also rolls back any scrolling during the drag.
  void _startSpeedResize() {
    _dragWindow = _view ?? fullTimeline(_clip.duration);
    _resizingSpeed = true;
  }

  void _endSpeedResize(bool changed) {
    if (!_resizingSpeed) return;
    setState(() {
      if (changed) _view = _dragWindow;
      _resizingSpeed = false;
      _dragWindow = null;
    });
  }

  void _seekLayer(Duration position) {
    _edgeSeek = _resizingSpeed ? position : null;
    widget.onSeek(position);
  }

  // Auto-pan and Shift+wheel must share the same visible window.
  void _panView(TimelineWindow window) {
    if (!_clip.enabled || window == _window) return;
    setState(() {
      if (_resizingSpeed || _view == null && _controller.gestureActive) {
        _dragWindow = window;
      } else {
        _view = window;
        if (_dragWindow != null) _dragWindow = window;
      }
    });
  }

  void _zoom(double factor, [double? anchor]) {
    if (factor >= 1 && _window.span >= _clip.duration) return;
    _userMoved = true;
    final position =
        context.getInheritedWidgetOfExactType<TimelinePlayhead>()?.position ??
        _clip.position;
    final pivot =
        anchor ??
        (_window.containsTime(position) ? _window.fraction(position) : .5);
    _show(_window.zoom(factor, pivot, _clip.duration));
  }

  // Ctrl+wheel zooms and Shift+wheel pans anywhere over the time area. The
  // resolver lets these win over the layer list, which keeps plain wheels.
  void _scroll(PointerSignalEvent event, double origin, double width) {
    if (event is! PointerScrollEvent || width <= 0) return;
    final keys = HardwareKeyboard.instance;
    final delta = event.scrollDelta;
    final anchor = ((event.localPosition.dx - origin) / width).clamp(0.0, 1.0);
    if (keys.isControlPressed && delta.dy != 0) {
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (_) => _zoom(delta.dy < 0 ? .8 : 1.25, anchor),
      );
    } else if (keys.isShiftPressed || delta.dx != 0) {
      final pixels = delta.dx != 0 ? delta.dx : delta.dy;
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (_) => _pan(pixels / width),
      );
    }
  }

  // Panning keeps the scale, so it also works during a drag.
  void _pan(double fraction) {
    _userMoved = true;
    _panView(_window.pan(_window.span * fraction, _clip.duration));
  }

  // Precision touchpads pinch to zoom and swipe sideways to pan.
  void _panZoom(PointerPanZoomUpdateEvent event, double origin, double width) {
    if (width <= 0) return;
    if (event.scale > 0 && event.scale != _pinch) {
      final anchor = ((event.localPosition.dx - origin) / width).clamp(
        0.0,
        1.0,
      );
      final factor = _pinch / event.scale;
      _pinch = event.scale;
      _zoom(factor, anchor);
    }
    final dx = event.localPanDelta.dx;
    if (dx != 0) _pan(-dx / width);
  }

  Widget _gestures({
    required double origin,
    required double width,
    required Widget child,
  }) => Listener(
    onPointerSignal: (event) => _scroll(event, origin, width),
    onPointerPanZoomStart: (_) => _pinch = 1,
    onPointerPanZoomUpdate: (event) => _panZoom(event, origin, width),
    child: child,
  );

  @override
  void initState() {
    super.initState();
    final saved = _views[_controller];
    _view =
        saved != null &&
            saved.clip == _clip.key &&
            saved.duration == _clip.duration &&
            saved.start == _clip.start &&
            saved.end == _clip.end
        ? saved.view
        : _fitCut();
    _revealed = _controller.selected?.id;
    _controller.addListener(_prune);
  }

  @override
  void didUpdateWidget(EditingTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filmstrip.key != _clip.key ||
        oldWidget.controller != _controller) {
      _view = _fitCut();
      _dragWindow = null;
      _resizingSpeed = false;
      _edgeSeek = null;
    } else if (oldWidget.filmstrip.duration != _clip.duration) {
      // Resizing a hold or rate interval changes the ruler itself. Keep
      // pixels per second fixed under the pointer until the drag finishes.
      if (_controller.gestureActive) {
        _dragWindow ??= _view ?? fullTimeline(oldWidget.filmstrip.duration);
      } else {
        _dragWindow = null;
        _fitView();
      }
    }
    if (oldWidget.controller != _controller) {
      oldWidget.controller.removeListener(_prune);
      _controller.addListener(_prune);
    }
  }

  @override
  void dispose() {
    _views[_controller] = (
      clip: _clip.key,
      duration: _clip.duration,
      start: _clip.start,
      end: _clip.end,
      view: _view,
    );
    _controller.removeListener(_prune);
    super.dispose();
  }

  void _prune() {
    if (_resizingSpeed) {
      // Arrow keys and accessibility actions apply synchronously within
      // withTimelineSeek, without starting a pointer gesture.
      if (!_controller.gestureActive && !_controller.timelineSeekPending) {
        _endSpeedResize(false);
      }
    } else if (_dragWindow != null && !_controller.gestureActive) {
      setState(() {
        _dragWindow = null;
        _fitView();
      });
    }
    _revealSelection();
  }

  void _fitView() {
    final view = _view;
    // An explicit view may extend past the new media end. Only bring it
    // back if an edit or a history change would leave it completely empty.
    if (view == null || view.start < _clip.duration) return;
    _view = view.span >= _clip.duration
        ? null
        : view.pan(_clip.duration - view.end, _clip.duration);
  }

  List<PunkMenuItem<_LayerMenu>> _menuItems(BuildContext context) {
    final l10n = context.l10n;
    final layer = _controller.selected;
    if (layer == null) return const [];
    if (_controller.groupSelected) {
      return [
        PunkMenuItem(
          value: _LayerMenu.edit,
          label: l10n.layerGroupEdit,
          icon: PunkGlyph.fun,
        ),
        PunkMenuItem(
          value: _LayerMenu.duplicate,
          label: l10n.layerGroupDuplicate,
          icon: PunkGlyph.duplicate,
          disabledReason: duplicateBlockedReason(context, _controller),
        ),
        if (widget.onSavePreset != null)
          PunkMenuItem(
            value: _LayerMenu.savePreset,
            label: l10n.layerGroupSavePreset,
            icon: PunkGlyph.savedPreset,
          ),
        PunkMenuItem(
          value: _LayerMenu.ungroup,
          label: l10n.funUngroup,
          icon: PunkGlyph.ungroup,
        ),
        PunkMenuItem(
          value: _LayerMenu.delete,
          label: l10n.funRemove,
          icon: PunkGlyph.delete,
          destructive: true,
        ),
      ];
    }
    return [
      PunkMenuItem(
        value: _LayerMenu.edit,
        label: l10n.funEdit,
        icon: PunkGlyph.edit,
      ),
      PunkMenuItem(
        value: _LayerMenu.duplicate,
        label: l10n.captionDuplicate,
        icon: PunkGlyph.duplicate,
        disabledReason: duplicateBlockedReason(context, _controller),
      ),
      if (layer.isForeground) ...[
        PunkMenuItem(
          value: _LayerMenu.forward,
          label: l10n.captionMoveForward,
          icon: PunkGlyph.layerUp,
          enabled: _controller.canMoveForward,
        ),
        PunkMenuItem(
          value: _LayerMenu.backward,
          label: l10n.captionMoveBackward,
          icon: PunkGlyph.layerDown,
          enabled: _controller.canMoveBackward,
        ),
        PunkMenuItem(
          value: _LayerMenu.hide,
          label: l10n.layerHide,
          checked: layer.bypassed,
        ),
      ],
      PunkMenuItem(
        value: _LayerMenu.delete,
        label: l10n.captionRemove,
        icon: PunkGlyph.delete,
        destructive: true,
      ),
    ];
  }

  void _onMenu(_LayerMenu action) {
    final layer = _controller.selected;
    if (layer == null || !_clip.enabled || !_controller.ready) return;
    final group = _controller.groupSelected;
    switch (action) {
      case _LayerMenu.edit:
        if (group) {
          widget.onInspectGroup();
        } else {
          widget.onInspect(layer);
        }
      case _LayerMenu.duplicate:
        duplicateSelection(context, _controller);
      case _LayerMenu.forward:
        _controller.moveForward();
      case _LayerMenu.backward:
        _controller.moveBackward();
      case _LayerMenu.hide:
        _controller.update(layer.copyWith(bypassed: !layer.bypassed));
      case _LayerMenu.savePreset:
        widget.onSavePreset?.call();
      case _LayerMenu.ungroup:
        _controller.ungroup();
      case _LayerMenu.delete:
        deleteSelection(context, _controller);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TimelineViewport(
      window: _window,
      origin: _clip.origin,
      onReveal: _reveal,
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
    // Keep room for a layer row when the user shrinks the timeline. In a
    // short panel the waveform takes part of the thumbnails' height.
    const reserved =
        _toolbarHeight +
        _TimelineLabels.height +
        CaptionTimeline.rowHeight +
        2 * _verticalInset +
        2; // Two dividers.
    final clipHeight = (box.maxHeight - reserved - 4 * gap).clamp(
      ClipTimeline.baseHeight,
      _clip.height,
    );
    const inset = ClipTimeline.trackInset;
    // The layer rows leave a strip at the right for their scrollbar.
    final trackWidth =
        box.maxWidth -
        CaptionTimeline.labelWidth -
        2 * inset -
        CaptionTimeline.scrollGutter;
    return ListenableBuilder(
      listenable: _controller,
      child: _video(context, cropByClip ? widget.crop : null, clipHeight),
      builder: (context, video) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Follow(fallback: _clip.position, onPosition: _follow),
          const Gap(_verticalInset),
          SizedBox(
            height: _toolbarHeight,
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
              child: _gestures(
                origin: CaptionTimeline.labelWidth + inset,
                width: trackWidth,
                child: PunkContextMenu<_LayerMenu>(
                  controller: _menu,
                  title: _menuTitle(context),
                  items: _menuItems(context),
                  onSelected: _clip.enabled ? _onMenu : null,
                  child: Builder(
                    builder: (context) => CaptionTimeline(
                      padding: EdgeInsets.only(
                        top: gap,
                        bottom: _verticalInset,
                      ),
                      controller: _controller,
                      duration: _clip.duration,
                      selection: (start: _clip.start, end: _clip.end),
                      position: TimelinePlayhead.of(context, _clip.position),
                      frameRate: _clip.frameRate,
                      enabled: _clip.enabled,
                      onSeek: _seekLayer,
                      onSpeedResizeStart: _startSpeedResize,
                      onSpeedResizeEnd: _endSpeedResize,
                      onScrub: widget.onScrub,
                      onSelect: widget.onSelect,
                      onSelectGroup: widget.onSelectGroup,
                      onInspect: widget.onInspect,
                      onContextMenu: _menu.open,
                      checked: _controller.checked,
                      onCheck: _controller.toggleChecked,
                      soundPeaks: widget.soundPeaks,
                      onPan: _panView,
                      // The rows sit inside the list and line up with
                      // this area, so they claim Ctrl+wheel before the
                      // list scrolls.
                      onPointerSignal: (event) => _scroll(
                        event,
                        CaptionTimeline.labelWidth + inset,
                        trackWidth,
                      ),
                    ),
                  ),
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

  String? _menuTitle(BuildContext context) {
    final layer = _controller.selected;
    if (layer == null) return null;
    return _controller.groupSelected
        ? layer.groupName
        : layerName(context, layer);
  }

  Widget _groupButtons(BuildContext context) {
    final l10n = context.l10n;
    Widget action(
      PunkGlyph glyph,
      String label,
      VoidCallback? onTap, {
      String? disabledReason,
    }) => RippleIcon(
      iconWidget: PunkIcon(glyph, size: 18),
      tooltip: label,
      disabledReason: disabledReason,
      onTap: onTap,
      size: 18,
      padding: 7,
      borderRadius: BorderRadius.circular(5),
    );
    final duplicable = _controller.canDuplicateGroup;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        action(
          PunkGlyph.duplicate,
          l10n.layerGroupDuplicate,
          duplicable ? _controller.duplicateGroup : null,
          disabledReason: duplicable ? null : l10n.captionDuplicateNoRoom,
        ),
        action(
          PunkGlyph.delete,
          l10n.funRemove,
          () => confirmGroupRemoval(context, _controller),
        ),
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
    final group = _controller.groupSelected;
    final checked = _controller.checked;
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
        if (checked.isNotEmpty || selected?.groupId != null)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: !tight
                  ? 178
                  : checked.isNotEmpty && widget.onSavePreset != null
                  ? 112
                  : 86,
            ),
            child: GroupActions(
              controller: _controller,
              checked: checked,
              onClear: _controller.clearChecked,
              onInspectGroup: widget.onInspectGroup,
              onSavePreset: widget.onSavePreset,
              compact: room < 800,
            ),
          ),
        // Checking layers for a group keeps the selected layer's actions.
        if (selected != null && group)
          _groupButtons(context)
        else if (selected != null)
          LayerActions(
            controller: _controller,
            reorder: selected.isForeground && (checked.isEmpty || !tight),
            reserveOrder: checked.isEmpty || !tight,
          ),
        Expanded(
          child: Text(
            checked.isNotEmpty && selected?.groupName != null
                ? l10n.layerGroupAddHint(selected!.groupName!)
                : checked.length > 1
                ? l10n.layerGroupCreate
                : checked.isNotEmpty
                ? l10n.layerGroupHint
                : selected == null
                ? ''
                : group
                ? '${selected.groupName} · '
                      '${l10n.editLayerCount(_controller.selectedGroup.length)}'
                : layerFullName(context, selected),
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
    final time = VideoClock(_clip.origin)
        .format(TimelinePlayhead.of(context, _clip.position));
    final label = context.l10n.timelineVideoTime;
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
      (
        PunkGlyph.zoomOut,
        l10n.timelineZoomOut,
        view.span < _clip.duration,
        () => _zoom(2),
      ),
      (
        PunkGlyph.fitSelection,
        l10n.timelineFit,
        view != fitted,
        () => _choose(fitted),
      ),
      (
        PunkGlyph.showAll,
        l10n.timelineShowAll,
        view != full,
        () => _choose(full),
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

  Widget _video(BuildContext context, CropControls? crop, double clipHeight) {
    return Row(
      children: [
        SizedBox(
          width: CaptionTimeline.labelWidth,
          height: _TimelineLabels.height + clipHeight,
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
              return _gestures(
                origin: ClipTimeline.trackInset,
                width: width,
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
                        clock: VideoClock(_clip.origin),
                        onPan: _clip.enabled
                            ? (fraction) => _choose(
                                _window.pan(
                                  _window.span * fraction,
                                  _clip.duration,
                                ),
                              )
                            : null,
                      ),
                    ),
                    SizedBox(height: clipHeight, child: _clip),
                  ],
                ),
              );
            },
          ),
        ),
        // Line up with the layer bars beside the list's scrollbar.
        const Gap(CaptionTimeline.scrollGutter),
      ],
    );
  }
}

enum _LayerMenu {
  edit,
  duplicate,
  forward,
  backward,
  hide,
  savePreset,
  ungroup,
  delete,
}

/// Reports every playhead position without rebuilding the timeline.
class _Follow extends StatelessWidget {
  const _Follow({required this.fallback, required this.onPosition});

  final Duration fallback;
  final ValueChanged<Duration> onPosition;

  @override
  Widget build(BuildContext context) {
    onPosition(TimelinePlayhead.of(context, fallback));
    return const SizedBox.shrink();
  }
}

class _TimelineLabels extends StatelessWidget {
  static const height = 16.0;

  const _TimelineLabels({
    required this.window,
    required this.width,
    required this.duration,
    required this.clock,
    required this.onPan,
  });

  final TimelineWindow window;
  final double width;
  final Duration duration;
  final VideoClock clock;
  final ValueChanged<double>? onPan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (width <= 0) return const SizedBox(height: height);
    final step = window.tickStep(width);
    final ms = step < const Duration(seconds: 1);
    final labelWidth = (ms ? 80.0 : 58.0).clamp(0.0, width);
    final visible = window.media(duration);
    final zoomed = visible.span < duration;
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
              clock.format(time, showMilliseconds: ms),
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
      height: height,
      child: Stack(
        children: [
          if (zoomed)
            Positioned(
              left: scale.fraction(window.start) * width,
              width:
                  width * visible.span.inMicroseconds / duration.inMicroseconds,
              height: 2,
              bottom: 0,
              child: ColoredBox(color: theme.accentColor),
            ),
          for (final t in window.ticks(step, origin: clock.origin)) label(t),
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
