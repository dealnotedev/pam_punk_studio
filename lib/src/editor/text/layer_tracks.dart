part of 'caption_timeline.dart';

/// A group is represented by its earliest real member. Its visual extent
/// and drag bounds cover every member, without introducing a synthetic layer.
class _TrackRow {
  _TrackRow(this.layer) : end = layer.end, count = 1, selectGroup = null;

  _TrackRow.group(List<Caption> members, this.selectGroup)
    : layer = members.reduce((a, b) => a.start <= b.start ? a : b),
      end = members.map((l) => l.end).reduce((a, b) => a > b ? a : b),
      count = members.length;

  final Caption layer;
  final Duration end;
  final int count;
  final ValueChanged<Caption>? selectGroup;
  bool get isGroup => selectGroup != null;
  Duration get duration => end - layer.start;
  Key get key => ValueKey((isGroup, isGroup ? layer.groupId! : layer.id));

  Color color(ThemeData theme, bool enabled) {
    if (!enabled) return theme.textColorDisabled;
    if (isGroup) return theme.colorScheme.secondary;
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
  });

  final CaptionTimeline timeline;
  final ValueChanged<Caption> onSelect;
  final Widget Function(_TrackRow, double Function(Duration), double) track;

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
  final _stackOrder = <int, int>{};
  List<Caption>? _layers;
  Widget? _list;
  double? _width;
  int? _selected;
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
    if (changed) _list = null;
    final opened = changed && !header && _collapsed.remove(group);
    if (opened || !identical(_layers, _controller.layers)) _buildRows();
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
    _rows.clear();
    final groups = <int, List<Caption>>{};
    for (final layer in layers.reversed) {
      if (layer.groupId case final id?) (groups[id] ??= []).add(layer);
    }
    // Grouping can put nonadjacent objects next to each other in the list.
    // Keep their actual back-to-front order visible, including hidden members.
    _stackOrder.clear();
    if (groups.isNotEmpty) {
      for (final layer in layers) {
        if (layer.isForeground) _stackOrder[layer.id] = _stackOrder.length + 1;
      }
    }
    _collapsed.retainAll(groups.keys);
    for (final layer in layers.reversed) {
      final id = layer.groupId;
      if (id == null) {
        _rows.add(_TrackRow(layer));
      } else if (groups.remove(id) case final members?) {
        _rows.add(_TrackRow.group(members, _selectGroup));
        if (!_collapsed.contains(id)) _rows.addAll(members.map(_TrackRow.new));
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
        double x(Duration time) =>
            inset +
            width *
                (time.inMicroseconds / _timeline.duration.inMicroseconds).clamp(
                  0.0,
                  1.0,
                );
        return Stack(
          children: [
            _list ??= _viewport(width, x),
            Positioned(
              left: _labelWidth + x(_timeline.position) - 1,
              width: 2,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: ColoredBox(color: theme.textColorPrimary),
              ),
            ),
          ],
        );
      },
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
              scrollCacheExtent: const ScrollCacheExtent.pixels(_height * 2),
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
      child: Row(
        children: [
          SizedBox(
            width: _labelWidth,
            child: row.isGroup ? _groupLabel(row) : _label(row, active),
          ),
          Expanded(child: track),
        ],
      ),
    );
  }

  Widget _groupLabel(_TrackRow row) {
    final name = row.layer.groupName!;
    final id = row.layer.groupId!;
    final folded = _collapsed.contains(id);
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Row(
      children: [
        const SizedBox(width: 3),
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
        RippleIcon(
          size: 16,
          padding: 6,
          iconWidget: PunkIcon(
            PunkGlyph.layers,
            size: 16,
            color: theme.colorScheme.secondary,
          ),
          tooltip: l10n.layerGroupSelect(name),
          onTap: _timeline.enabled ? () => _selectGroup(row.layer) : null,
        ),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: theme.textColorPrimary,
              fontSize: 13,
            ),
          ),
        ),
        Text(
          '${row.count}',
          style: TextStyle(color: theme.textColorSecondary, fontSize: 12),
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _label(_TrackRow row, bool active) {
    final layer = row.layer;
    final theme = Theme.of(context);
    final title = layerName(context, layer);
    final order = _stackOrder[layer.id];
    final color = active ? theme.textColorPrimary : theme.textColorSecondary;
    final check = _timeline.onCheck;
    final inspect = _timeline.onInspect;
    final groupLabel = context.l10n.layerGroupCheck(title);
    return Row(
      children: [
        const SizedBox(width: 7),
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
          const SizedBox(width: 19),
        const SizedBox(width: 4),
        RippleIcon(
          iconWidget: PunkIcon(
            layerGlyph(layer),
            size: 16,
            color: row.color(theme, _timeline.enabled),
          ),
          tooltip: context.l10n.layerSelect(title),
          size: 16,
          padding: 6,
          onTap: _timeline.enabled ? () => widget.onSelect(layer) : null,
        ),
        Expanded(
          child: Text(
            order == null ? title : '#$order · $title',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: color,
              decoration: layer.muted || layer.bypassed
                  ? TextDecoration.lineThrough
                  : null,
            ),
          ),
        ),
        if (inspect != null)
          RippleIcon(
            iconWidget: PunkIcon(PunkGlyph.edit, size: 15, color: color),
            size: 15,
            padding: 6,
            tooltip: '${context.l10n.funEdit} · $title',
            onTap: _timeline.enabled ? () => inspect(layer) : null,
          ),
      ],
    );
  }
}
