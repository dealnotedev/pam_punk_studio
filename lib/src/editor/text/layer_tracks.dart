part of 'caption_timeline.dart';

/// A group is represented by its earliest real member. Its visual extent
/// and drag bounds cover every member, without introducing a synthetic layer.
class _TrackRow {
  _TrackRow(this.source, this.spans, [this.index = 0])
    : count = 1,
      selectGroup = null;

  _TrackRow._group(this.source, Caption extent, this.count, this.selectGroup)
    : spans = [extent],
      index = 0;

  factory _TrackRow.group(
    List<_TrackRow> members,
    ValueChanged<Caption> select,
  ) {
    final leader = members.reduce(
      (a, b) => a.layer.start <= b.layer.start ? a : b,
    );
    final end = members
        .expand((m) => m.spans)
        .map((l) => l.end)
        .reduce((a, b) => a > b ? a : b);
    return _TrackRow._group(
      leader.source,
      leader.layer.copyWith(end: end),
      members.length,
      select,
    );
  }

  // Selection and storage use the original layer. One result bar is drawn
  // for each pass through its interval.
  final Caption source;
  final List<Caption> spans;
  final int index;
  Caption get layer => spans[index];
  Duration get end => layer.end;
  final int count;
  final ValueChanged<Caption>? selectGroup;
  bool get isGroup => selectGroup != null;
  Duration get duration => end - layer.start;
  Key get key => ValueKey((isGroup, isGroup ? layer.groupId! : layer.id));

  // A muted or bypassed layer keeps its type color and stays editable.
  // Only a locked timeline uses the disabled color.
  Color color(ThemeData theme, bool enabled) {
    if (!enabled) return theme.textColorDisabled;
    if (isGroup) return theme.textColorSecondary;
    if (layer.isTime) return theme.colorScheme.secondary;
    if (layer.isEffect) return theme.layerEffectColor;
    if (layer.isSound) return theme.layerSoundColor;
    if (layer.isSticker) return theme.layerStickerColor;
    return theme.layerTextColor;
  }

  /// The glyph and words for a layer that is switched off.
  ({PunkGlyph glyph, String label})? off(BuildContext context) {
    if (isGroup) return null;
    final l10n = context.l10n;
    if (layer.muted) {
      return (glyph: PunkGlyph.volumeOff, label: l10n.layerMuted);
    }
    if (!layer.bypassed) return null;
    return (
      glyph: PunkGlyph.bypass,
      label: layer.isForeground ? l10n.layerHidden : l10n.layerBypassed,
    );
  }
}

/// Opens the right-click menu of a focused row from the keyboard.
class _MenuIntent extends Intent {
  const _MenuIntent();
}

/// Scroll names and bars in a single viewport. The playhead sits outside it
/// so it stays aligned with the filmstrip while layers scroll underneath.
class _LayerTracks extends StatefulWidget {
  const _LayerTracks({
    required this.timeline,
    required this.onSelect,
    required this.onSelectGroup,
    required this.track,
    required this.readout,
    this.snap,
    this.originalEdge,
    this.videoDelta,
    this.limitLabel,
  });

  final CaptionTimeline timeline;
  final ValueChanged<Caption> onSelect;
  final ValueChanged<Caption> onSelectGroup;
  final Widget Function(_TrackRow, double Function(Duration), double) track;
  final ({Offset point, Duration start, Duration end})? readout;

  /// Where a dragged edge snapped, and what it snapped to.
  final _SnapTarget? snap;

  /// During a speed trim, compare the current result with the press position.
  final Duration? originalEdge;
  final Duration? videoDelta;
  final String? limitLabel;

  @override
  State<_LayerTracks> createState() => _LayerTracksState();
}

class _LayerTracksState extends State<_LayerTracks> {
  /// Collapsed groups survive leaving and reopening the layer editor.
  static final _folded = Expando<({Object? video, Set<int> groups})>(
    'collapsed groups',
  );
  static const _height = CaptionTimeline.rowHeight;
  static const _labelWidth = CaptionTimeline.labelWidth;
  final _scroll = ScrollController();
  CaptionTimeline get _timeline => widget.timeline;
  CaptionController get _controller => _timeline.controller;
  late final _collapsed = <int>{
    if (_folded[_controller] case (:final video, :final groups)
        when identical(video, _controller.source))
      ...groups,
  };
  final _rows = <_TrackRow>[];
  Map<int, int> _stackOrder = const {};
  List<Caption>? _layers;
  TimeMap? _timeMap;
  Widget? _list;
  double? _width;
  LayerSelection? _selection;
  int? _selectedGroup;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _list = null;
  }

  @override
  void didUpdateWidget(_LayerTracks oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Playback changes the playhead at frame rate. Keep the list and its
    // waveform painters intact until the inputs to a row actually change.
    final old = oldWidget.timeline;
    // Drop the temporary highlight on the two cuts a pause was moving.
    if (oldWidget.readout != null && widget.readout == null ||
        old.enabled != _timeline.enabled ||
        old.padding != _timeline.padding ||
        old.checked != _timeline.checked ||
        old.frameRate != _timeline.frameRate ||
        old.duration != _timeline.duration ||
        old.selection != _timeline.selection ||
        old.onCheck != _timeline.onCheck ||
        old.onInspect != _timeline.onInspect ||
        old.soundPeaks != _timeline.soundPeaks) {
      _list = null;
    }
    _sync();
  }

  void _selectGroup(Caption leader) => widget.onSelectGroup(leader);

  void _sync() {
    final selection = _controller.selection;
    final id = selection.id;
    final group = _controller.selected?.groupId;
    // Selecting the group header keeps a collapsed group folded. Switching
    // plays only updates the highlighted bar.
    final header = selection.group;
    final changed =
        id != _selection?.id ||
        group != _selectedGroup ||
        header != _selection?.group;
    if (selection != _selection || group != _selectedGroup) _list = null;
    _selection = selection;
    _selectedGroup = group;
    final opened = changed && !header && _collapsed.remove(group);
    if (opened ||
        !identical(_layers, _controller.layers) ||
        !identical(_timeMap, _controller.timeMap)) {
      _buildRows();
    }
    if (!changed || id == null || header) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _selection?.id != id) return;
      final index = _rows.indexWhere((r) => !r.isGroup && r.layer.id == id);
      if (index < 0) return;
      final view = _scroll.position;
      // Reveal the selected row with the same clearance at either edge.
      final top = index * _height;
      final bottom = top + _height + _timeline.padding.vertical;
      if (top < view.pixels) {
        _scroll.jumpTo(top);
      } else if (bottom > view.pixels + view.viewportDimension) {
        _scroll.jumpTo(bottom - view.viewportDimension);
      }
    });
  }

  void _buildRows() {
    _list = null;
    final layers = _controller.layers;
    _layers = layers;
    final clock = _timeMap = _controller.timeMap;
    _rows.clear();
    final rows = [
      for (final layer in layers.reversed)
        _TrackRow(layer, clock.timelineSpans(layer)),
    ];
    final groups = <int, List<_TrackRow>>{};
    for (final row in rows) {
      if (row.layer.groupId case final id?) (groups[id] ??= []).add(row);
    }
    // Grouping can put nonadjacent objects next to each other in the list.
    // Keep their actual back-to-front order visible, including hidden members.
    _stackOrder = layerStackOrder(layers);
    _collapsed.retainAll(groups.keys);
    for (final row in rows) {
      final id = row.layer.groupId;
      if (id == null) {
        _rows.add(row);
      } else if (groups.remove(id) case final members?) {
        _rows.add(_TrackRow.group(members, _selectGroup));
        if (!_collapsed.contains(id)) _rows.addAll(members);
      }
    }
  }

  @override
  void dispose() {
    _folded[_controller] = (video: _controller.source, groups: {..._collapsed});
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final window = TimelineViewport.of(context, _timeline.duration);
    return LayoutBuilder(
      builder: (context, constraints) {
        const inset = ClipTimeline.trackInset;
        final width = math.max(
          1.0,
          constraints.maxWidth -
              _labelWidth -
              2 * inset -
              CaptionTimeline.scrollGutter,
        );
        if (_width != width) {
          _width = width;
          _list = null;
        }
        double x(Duration time) => inset + width * window.fraction(time);
        return Stack(
          children: [
            // A drag can cross other rows. Keep their hover tips out of
            // the way of the time readout and snap label.
            TooltipVisibility(
              visible: widget.readout == null && TooltipVisibility.of(context),
              child: _list ??= _viewport(width, x),
            ),
            if ((widget.readout, widget.originalEdge)
                case (final info?, final edge?)
                when window.containsTime(edge) &&
                    (x(edge) - x(info.start)).abs() > 2 &&
                    (x(edge) - x(info.end)).abs() > 2)
              Positioned(
                key: const ValueKey('speed-trim-origin'),
                left: _labelWidth + x(edge) - .5,
                width: 1,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: ColoredBox(
                    color: theme.textColorSecondary.withValues(alpha: .6),
                  ),
                ),
              ),
            if (window.containsTime(_timeline.position))
              Positioned(
                left: _labelWidth + x(_timeline.position) - 1,
                width: 2,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: ColoredBox(color: theme.textColorPrimary),
                ),
              ),
            if (widget.snap case final snap?
                when window.containsTime(snap.time))
              Positioned(
                left: _labelWidth + x(snap.time) - .5,
                width: 1,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: ColoredBox(color: theme.textColorPrimary),
                ),
              ),
            if (widget.readout case final info?)
              _dragLabel(constraints.biggest, info.point, info.start, info.end),
            if ((widget.readout, widget.snap) case (final info?, final snap?)
                when widget.videoDelta == null)
              _snapLabel(constraints.biggest, info.point, snap.label),
          ],
        );
      },
    );
  }

  /// The range and its duration share one line above or below the pointer.
  static const _readoutWidth = 240.0;

  Widget _dragLabel(Size size, Offset point, Duration start, Duration end) {
    final theme = Theme.of(context);
    final clock = VideoClock.of(_controller);
    final l10n = context.l10n;
    final delta = widget.videoDelta;
    final status = widget.limitLabel ?? widget.snap?.label;
    final range = Text(
      '${clock.format(start)} – ${clock.format(end)} · '
      '${formatSeconds(l10n, end - start)}',
      style: TextStyle(
        color: theme.textColorPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );
    // Keep the video change and any limit together on narrow timelines.
    // Reserve the same space for a snap as for a hard limit.
    final inlineWidth = delta == null
        ? _readoutWidth
        : status == null
        ? 360.0
        : 540.0;
    final stacked = delta != null && size.width < 540;
    final width = math.min(stacked ? 320.0 : inlineWidth, size.width);
    final height = math.min(stacked ? 44.0 : 26.0, size.height);
    final top = point.dy >= height + 12
        ? point.dy - height - 12
        : point.dy + 12;
    return Positioned(
      left: (point.dx - width / 2).clamp(0.0, size.width - width),
      top: top.clamp(0.0, size.height - height),
      width: width,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            border: Border.all(
              color: widget.limitLabel == null
                  ? theme.accentColor
                  : theme.colorScheme.error,
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: delta == null
                  ? range
                  : Flex(
                      direction: stacked ? Axis.vertical : Axis.horizontal,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        range,
                        Gap(stacked ? 2 : 12),
                        _videoChange(delta, status),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _videoChange(Duration delta, String? status) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final sign = delta > Duration.zero ? '+' : '';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          delta == Duration.zero
              ? l10n.timelineVideoUnchanged
              : l10n.timelineVideoDelta('$sign${formatSeconds(l10n, delta)}'),
          style: TextStyle(
            color: theme.colorScheme.secondary,
            fontFeatures: const [FontFeature.tabularFigures()],
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (status != null) ...[
          const Gap(12),
          if (widget.limitLabel != null) ...[
            PunkIcon(
              PunkGlyph.warning,
              size: 14,
              color: theme.colorScheme.error,
            ),
            const Gap(4),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 170),
            child: Text(
              status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }

  // Names the snap target beside the time readout, on the same line, so
  // it never covers the dragged bar.
  Widget _snapLabel(Size size, Offset point, String label) {
    final theme = Theme.of(context);
    // The time readout is 26 px high, centered above or below the pointer.
    final width = math.min(_readoutWidth, size.width);
    final height = math.min(26.0, size.height);
    final left = (point.dx - width / 2).clamp(0.0, size.width - width);
    final top =
        (point.dy >= height + 12 ? point.dy - height - 12 : point.dy + 12)
            .clamp(0.0, size.height - height)
            .toDouble();
    final right = left + width + 4;
    final after = size.width - right >= math.min(160.0, left - 4);
    return Positioned(
      left: after ? right : null,
      right: after ? null : size.width - left + 4,
      top: top,
      height: height,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.max(0.0, after ? size.width - right : left - 4),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border.all(color: theme.textColorPrimary),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.textColorPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _viewport(double width, double Function(Duration) x) =>
      RepaintBoundary(
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: ListView.builder(
              controller: _scroll,
              itemExtent: _height,
              scrollCacheExtent: const rendering.ScrollCacheExtent.pixels(
                _height * 2,
              ),
              padding: _timeline.padding,
              itemCount: _rows.length,
              findChildIndexCallback: (key) {
                final index = _rows.indexWhere((row) => row.key == key);
                return index == -1 ? null : index;
              },
              itemBuilder: (context, index) {
                final row = _rows[index];
                final end = x(_timeline.duration);
                final child = _row(
                  row,
                  widget.track(row, x, width),
                  end < width + ClipTimeline.trackInset ? end : null,
                );
                final signal = _timeline.onPointerSignal;
                return signal == null
                    ? child
                    : Listener(
                        key: row.key,
                        onPointerSignal: signal,
                        child: child,
                      );
              },
            ),
          ),
        ),
      );

  Widget _row(_TrackRow row, Widget track, double? mediaEnd) {
    final theme = Theme.of(context);
    final active =
        row.isGroup == _selection?.group &&
        (row.isGroup
            ? row.layer.groupId == _selectedGroup
            : row.layer.id == _selection?.id);
    final select = _timeline.enabled
        ? () => (row.selectGroup ?? widget.onSelect)(row.source)
        : null;
    final menu = _timeline.onContextMenu;
    void openMenu(Offset globalPosition) {
      if (select == null || menu == null) return;
      select();
      if (_controller.selected?.id == row.layer.id &&
          _controller.groupSelected == row.isGroup) {
        menu(globalPosition);
      }
    }

    return DecoratedBox(
      key: row.key,
      decoration: BoxDecoration(
        color: active ? theme.accentSubtle : theme.surfaceSecondary,
        border: Border(
          left: active
              ? BorderSide(color: row.color(theme, _timeline.enabled), width: 3)
              : BorderSide.none,
          bottom: BorderSide(color: theme.border),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.centerLeft,
        children: [
          MouseRegion(
            cursor: select == null
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: select,
              onSecondaryTapUp: menu == null || select == null
                  ? null
                  : (event) => openMenu(event.globalPosition),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: _labelWidth,
                  child: _label(row, active, select, openMenu),
                ),
              ),
            ),
          ),
          // Cover the selection target beyond the recording. Keep the
          // extended grab area of the last visible handle above this strip.
          if (mediaEnd != null)
            Positioned.fill(
              key: const ValueKey('timeline-tail'),
              left: _labelWidth + mediaEnd,
              bottom: 1,
              child: ColoredBox(color: theme.surfaceSecondary),
            ),
          // Keep the bar's raw pointer events out of the row tap recognizer.
          // The scrollbar has its own strip and never covers an end handle.
          Positioned(
            left: _labelWidth,
            right: CaptionTimeline.scrollGutter,
            child: track,
          ),
        ],
      ),
    );
  }

  Widget _groupLabel(_TrackRow row, Widget title) {
    final name = row.layer.groupName!;
    final id = row.layer.groupId!;
    final folded = _collapsed.contains(id);
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Row(
      children: [
        const Gap(3),
        Semantics(
          expanded: !folded,
          child: RippleIcon(
            size: 16,
            padding: 6,
            iconWidget: PunkIcon(
              folded ? PunkGlyph.chevronRight : PunkGlyph.chevronDown,
              size: 16,
            ),
            tooltip: folded
                ? l10n.layerGroupExpand(name)
                : l10n.layerGroupCollapse(name),
            onTap: () => setState(() {
              if (folded) {
                _collapsed.remove(id);
              } else {
                _collapsed.add(id);
              }
              _buildRows();
            }),
          ),
        ),
        Expanded(child: title),
        // The group title announces the count in words.
        ExcludeSemantics(
          child: Text(
            '${row.count}',
            style: TextStyle(color: theme.textColorSecondary, fontSize: 12),
          ),
        ),
        const Gap(8),
      ],
    );
  }

  Widget _label(
    _TrackRow row,
    bool active,
    VoidCallback? select,
    ValueChanged<Offset> menu,
  ) {
    final layer = row.layer;
    final theme = Theme.of(context);
    final name = row.isGroup ? layer.groupName! : layerFullName(context, layer);
    final title = _title(row, name, active, select, menu);
    if (row.isGroup) return _groupLabel(row, title);
    final selection = _timeline.selection;
    final outside =
        selection != null &&
        !layer.intersectsTrim(selection.start, selection.end);
    final clipped =
        selection != null &&
        (layer.start < selection.start || layer.end > selection.end);
    final color = active ? theme.textColorPrimary : theme.textColorSecondary;
    final check = _timeline.onCheck;
    final inspect = _timeline.onInspect;
    final groupLabel = context.l10n.layerGroupCheck(name);
    return Row(
      children: [
        const Gap(4),
        if (layer.groupId == null && check != null)
          Tooltip(
            message: groupLabel,
            excludeFromSemantics: true,
            child: PunkCheckbox.iconOnly(
              label: groupLabel,
              value: _timeline.checked.contains(layer.id),
              onChanged: _timeline.enabled ? (_) => check(layer.id) : null,
            ),
          )
        else if (layer.groupId != null)
          SizedBox(
            width: 24,
            child: Center(
              child: Container(
                width: 2,
                color: theme.colorScheme.secondary.withValues(alpha: .32),
              ),
            ),
          )
        else
          const Gap(24),
        const Gap(2),
        Expanded(child: title),
        if (clipped)
          Tooltip(
            message: outside
                ? context.l10n.timelineOutside
                : context.l10n.timelinePartial,
            child: PunkIcon(
              PunkGlyph.warning,
              size: 15,
              color: outside
                  ? theme.textColorPrimary
                  : theme.textColorSecondary,
            ),
          ),
        if (inspect != null)
          RippleIcon(
            iconWidget: PunkIcon(PunkGlyph.edit, size: 15, color: color),
            size: 15,
            padding: 6,
            tooltip: '${context.l10n.funEdit} · $name',
            onTap: _timeline.enabled ? () => inspect(row.source) : null,
          ),
      ],
    );
  }

  Widget _title(
    _TrackRow row,
    String name,
    bool active,
    VoidCallback? select,
    ValueChanged<Offset> menu,
  ) {
    final theme = Theme.of(context);
    final layer = row.layer;
    final order = row.isGroup ? null : _stackOrder[layer.id];
    final bold = row.isGroup || active;
    final off = row.off(context);
    final iconColor = row.isGroup
        ? theme.colorScheme.secondary
        : row.color(theme, _timeline.enabled);
    final content = Row(
      children: [
        Padding(
          padding: const EdgeInsets.all(6),
          child: PunkIcon(
            row.isGroup ? PunkGlyph.layers : layerGlyph(layer),
            size: 16,
            color: select == null
                ? iconColor.withValues(alpha: iconColor.a * .45)
                : iconColor,
          ),
        ),
        Expanded(
          child: _titleText(
            name,
            order: order,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: bold ? theme.textColorPrimary : theme.textColorSecondary,
              decoration: off != null ? TextDecoration.lineThrough : null,
            ),
          ),
        ),
        if (off != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: PunkIcon(
              off.glyph,
              size: 14,
              color: theme.textColorSecondary,
            ),
          ),
      ],
    );
    final state = [
      if (order != null) '#$order',
      if (row.isGroup) context.l10n.editLayerCount(row.count),
      ?off?.label,
    ];
    // The row handles pointer taps. Keep one keyboard and screen reader target
    // for its title, separate from the checkbox, disclosure and edit controls.
    return Semantics(
      container: true,
      button: true,
      enabled: select != null,
      selected: active,
      label: row.isGroup
          ? context.l10n.layerGroupSelect(name)
          : context.l10n.layerSelect(name),
      value: state.isEmpty ? null : state.join(', '),
      onTap: select,
      child: FocusableActionDetector(
        enabled: select != null,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(),
          SingleActivator(LogicalKeyboardKey.f10, shift: true): _MenuIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              select?.call();
              return null;
            },
          ),
          _MenuIntent: CallbackAction<_MenuIntent>(
            onInvoke: (_) {
              final box = primaryFocus?.context?.findRenderObject();
              if (box is RenderBox && box.hasSize) {
                menu(box.localToGlobal(box.size.center(Offset.zero)));
              }
              return null;
            },
          ),
        },
        child: Builder(
          builder: (context) => ColoredBox(
            color: Focus.of(context).hasFocus
                ? theme.colorScheme.secondary.withValues(alpha: .28)
                : Colors.transparent,
            child: ExcludeSemantics(child: content),
          ),
        ),
      ),
    );
  }

  Widget _titleText(String name, {int? order, required TextStyle style}) {
    final label = order == null ? name : '#$order · $name';
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: label,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: constraints.maxWidth);
        final clipped = painter.didExceedMaxLines;
        painter.dispose();
        if (!clipped) return text;
        return Tooltip(message: name, excludeFromSemantics: true, child: text);
      },
    );
  }
}
