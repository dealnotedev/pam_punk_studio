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
  Caption get editable => !isGroup && source.isTime ? source : layer;
  Duration get end => layer.end;
  final int count;
  final ValueChanged<Caption>? selectGroup;
  bool get isGroup => selectGroup != null;
  Duration get duration => end - layer.start;
  Key get key => ValueKey((isGroup, isGroup ? layer.groupId! : layer.id));

  Color color(ThemeData theme, bool enabled) {
    if (!enabled) return theme.textColorDisabled;
    if (isGroup) return theme.textColorSecondary;
    if (layer.bypassed || layer.muted) return theme.textColorDisabled;
    if (layer.isTime) return theme.colorScheme.secondary;
    if (layer.isEffect) return theme.positiveColor;
    return theme.accentColor;
  }
}

/// Scroll names and bars in a single viewport. The playhead sits outside it
/// so it stays aligned with the filmstrip while layers scroll underneath.
class _LayerTracks extends StatefulWidget {
  const _LayerTracks({
    required this.timeline,
    required this.onSelect,
    required this.track,
    required this.readout,
  });

  final CaptionTimeline timeline;
  final ValueChanged<Caption> onSelect;
  final Widget Function(_TrackRow, double Function(Duration), double) track;
  final ({Offset point, Duration start, Duration end})? readout;

  @override
  State<_LayerTracks> createState() => _LayerTracksState();
}

class _LayerTracksState extends State<_LayerTracks> {
  static const _height = CaptionTimeline.rowHeight;
  static const _labelWidth = CaptionTimeline.labelWidth;
  final _scroll = ScrollController();
  CaptionTimeline get _timeline => widget.timeline;
  CaptionController get _controller => _timeline.controller;
  final _collapsed = <int>{};
  final _rows = <_TrackRow>[];
  Map<int, int> _stackOrder = const {};
  List<Caption>? _layers;
  TimeMap? _timeMap;
  Widget? _list;
  double? _width;
  int? _selected;
  int _selectedSpan = 0;
  int? _selectedGroup;
  int? _selectingHeader;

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
    if (old.enabled != _timeline.enabled ||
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

  void _selectGroup(Caption leader) {
    if (_selected != leader.id) _selectingHeader = leader.id;
    widget.onSelect(leader);
  }

  void _sync() {
    final selected = _controller.selected;
    final id = selected?.id;
    final group = selected?.groupId;
    final changed = id != _selected || group != _selectedGroup;
    final header = _selectingHeader == id;
    _selectingHeader = null;
    _selected = id;
    _selectedGroup = group;
    if (changed || _selectedSpan != _controller.selectedSpanIndex) {
      _selectedSpan = _controller.selectedSpanIndex;
      _list = null;
    }
    final opened = changed && !header && _collapsed.remove(group);
    if (opened ||
        !identical(_layers, _controller.layers) ||
        !identical(_timeMap, _controller.timeMap)) {
      _buildRows();
    }
    if (!changed || id == null || header) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _selected != id) return;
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
          constraints.maxWidth - _labelWidth - 2 * inset,
        );
        if (_width != width) {
          _width = width;
          _list = null;
        }
        double x(Duration time) => inset + width * window.fraction(time);
        return Stack(
          children: [
            _list ??= _viewport(width, x),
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
            if (widget.readout case final info?)
              _dragLabel(constraints.biggest, info.point, info.start, info.end),
          ],
        );
      },
    );
  }

  Widget _dragLabel(Size size, Offset point, Duration start, Duration end) {
    final theme = Theme.of(context);
    final width = math.min(200.0, size.width);
    final height = math.min(26.0, size.height);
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
            border: Border.all(color: theme.accentColor),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${timecode(start)} – ${timecode(end)}',
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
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
                return _row(row, widget.track(row, x, width));
              },
            ),
          ),
        ),
      );

  Widget _row(_TrackRow row, Widget track) {
    final theme = Theme.of(context);
    final active = row.isGroup
        ? row.layer.groupId == _selectedGroup
        : row.layer.id == _selected;
    final select = _timeline.enabled
        ? () => (row.selectGroup ?? widget.onSelect)(row.source)
        : null;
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
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: _labelWidth,
                  child: _label(row, active, select),
                ),
              ),
            ),
          ),
          // Keep the bar's raw pointer events out of the row tap recognizer.
          Positioned(left: _labelWidth, right: 0, child: track),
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
        RippleIcon(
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
        Expanded(child: title),
        Text(
          '${row.count}',
          style: TextStyle(color: theme.textColorSecondary, fontSize: 12),
        ),
        const Gap(8),
      ],
    );
  }

  Widget _label(_TrackRow row, bool active, VoidCallback? select) {
    final layer = row.layer;
    final theme = Theme.of(context);
    final name = row.isGroup ? layer.groupName! : layerName(context, layer);
    final title = _title(row, name, active, select);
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
        const Gap(7),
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
            width: 19,
            child: Center(
              child: Container(
                width: 2,
                color: theme.colorScheme.secondary.withValues(alpha: .32),
              ),
            ),
          )
        else
          const Gap(19),
        const Gap(4),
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

  Widget _title(_TrackRow row, String name, bool active, VoidCallback? select) {
    final theme = Theme.of(context);
    final layer = row.layer;
    final order = row.isGroup ? null : _stackOrder[layer.id];
    final bold = row.isGroup || active;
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
              decoration: !row.isGroup && (layer.muted || layer.bypassed)
                  ? TextDecoration.lineThrough
                  : null,
            ),
          ),
        ),
      ],
    );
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
      value: order == null ? null : '#$order',
      onTap: select,
      child: FocusableActionDetector(
        enabled: select != null,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              select?.call();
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
