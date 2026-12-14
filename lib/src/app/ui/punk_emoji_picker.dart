import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../emoji_catalog.dart';
import 'menu.dart';
import 'ripple_icon.dart';
import 'themes.dart';

const _tileShape = BeveledRectangleBorder(
  borderRadius: BorderRadius.only(
    topRight: Radius.circular(5),
    bottomLeft: Radius.circular(5),
  ),
);

/// Anchors the palette to the full field, with its trigger in the label row.
class PunkEmojiPicker extends StatefulWidget {
  const PunkEmojiPicker({
    super.key,
    required this.fieldFocus,
    required this.recent,
    required this.onSelected,
    required this.builder,
  });

  static const fontFamily = 'Noto Color Emoji';

  final FocusNode fieldFocus;
  final List<String> recent;
  final ValueChanged<String> onSelected;
  final Widget Function(Widget button) builder;

  @override
  State<PunkEmojiPicker> createState() => _PunkEmojiPickerState();
}

class _PunkEmojiPickerState extends State<PunkEmojiPicker> {
  final _menu = MenuController();

  void _dismiss() {
    _menu.close();
    widget.fieldFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RawMenuAnchor(
      controller: _menu,
      consumeOutsideTaps: true,
      overlayBuilder: _overlay,
      builder: (context, menu, _) {
        final open = menu.isOpen;
        // Let arrow keys edit the caption instead of traversing menu items.
        return DefaultTextEditingShortcuts(
          child: widget.builder(
            Semantics(
              expanded: open,
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
                },
                child: RippleIcon(
                  size: 20,
                  padding: 5,
                  borderRadius: BorderRadius.circular(4),
                  tooltip: context.l10n.emojiInsert,
                  background: open ? theme.accentSubtle : null,
                  hoverColor: theme.accentSubtle,
                  iconWidget: PunkIcon(
                    PunkGlyph.emoji,
                    size: 20,
                    color: open ? theme.accentColor : theme.textColorSecondary,
                  ),
                  onTap: open ? _dismiss : menu.open,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _overlay(BuildContext context, RawMenuOverlayInfo info) {
    final theme = Theme.of(context);
    final field = info.anchorRect;
    final size = info.overlaySize;
    final below = size.height - field.bottom - 16;
    final above = field.top - 16;
    // Three rows of gaming reactions at the default text size.
    final ideal = 220 + MediaQuery.textScalerOf(context).scale(56);
    final up = below < ideal && above > below;
    final height = math.min(ideal, math.max(up ? above : below, 200.0));
    final top = up ? field.top - height - 8 : field.bottom + 8;
    return Positioned(
      top: top.clamp(8.0, math.max(8.0, size.height - height - 8)),
      height: height,
      left: field.left,
      width: field.width,
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: Material(
          clipBehavior: Clip.antiAlias,
          elevation: 6,
          color: theme.galleryCardSurface,
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(9),
              bottomLeft: Radius.circular(9),
            ),
            side: BorderSide(
              color: Color.lerp(theme.border, theme.accentColor, .38)!,
            ),
          ),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
            },
            child: FutureBuilder(
              future: EmojiCatalog.load(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text(context.l10n.emojiLoadFailed));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return _Palette(
                  catalog: snapshot.requireData,
                  recent: widget.recent,
                  onSelected: widget.onSelected,
                  onDismiss: _dismiss,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Palette extends StatefulWidget {
  const _Palette({
    required this.catalog,
    required this.recent,
    required this.onSelected,
    required this.onDismiss,
  });

  final EmojiCatalog catalog;
  final List<String> recent;
  final ValueChanged<String> onSelected;
  final VoidCallback onDismiss;

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  static const _rowHeight = 37.0;
  static const _padding = EdgeInsets.all(10);
  static final _gridPadding = _padding.copyWith(top: 7);
  final _query = TextEditingController();
  final _input = FocusNode();
  final _scroll = ScrollController(keepScrollOffset: false);
  // Never move a shortcut under the pointer while the user is picking.
  late final _recent = widget.recent
      .map(widget.catalog.lookup)
      .whereType<EmojiEntry>()
      .toList();
  var _category = EmojiCategory.gaming;
  List<EmojiEntry>? _matches;
  int _active = -1;

  List<EmojiEntry> get _entries =>
      _matches ?? widget.catalog.entries(_category);

  @override
  void initState() {
    super.initState();
    // Opening with Enter leaves the trigger focused in the same focus scope.
    _input.requestFocus();
  }

  @override
  void dispose() {
    _query.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _search(String text) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _matches = text.trim().isEmpty ? null : widget.catalog.search(text);
      _active = -1;
    });
  }

  void _submit() {
    if (_entries.isNotEmpty) {
      widget.onSelected(_entries[math.max(0, _active)].value);
    }
  }

  void _chooseCategory(EmojiCategory category) {
    _category = category;
    _search('');
    _input.requestFocus();
  }

  KeyEventResult _key(KeyEvent event, int columns) {
    if (!_input.hasPrimaryFocus || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space ||
        !_query.value.composing.isCollapsed) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _submit();
      return KeyEventResult.handled;
    }
    final step = switch (key) {
      LogicalKeyboardKey.arrowDown => columns,
      LogicalKeyboardKey.arrowUp => -columns,
      LogicalKeyboardKey.arrowLeft when _active >= 0 => -1,
      LogicalKeyboardKey.arrowRight when _active >= 0 => 1,
      _ => 0,
    };
    if (step == 0 || _entries.isEmpty) return KeyEventResult.ignored;
    setState(() {
      _active = _active < 0
          ? (step < 0 ? _entries.length - 1 : 0)
          : (_active + step).clamp(-1, _entries.length - 1);
    });
    if (_active >= 0 && _scroll.hasClients) {
      final row = _active ~/ columns;
      final top = _gridPadding.top + row * _rowHeight;
      final view = _scroll.position;
      if (row == 0) {
        _scroll.jumpTo(view.minScrollExtent);
      } else if (row == (_entries.length - 1) ~/ columns) {
        _scroll.jumpTo(view.maxScrollExtent);
      } else if (top < view.pixels) {
        _scroll.jumpTo(top);
      } else if (top + _rowHeight > view.pixels + view.viewportDimension) {
        _scroll.jumpTo(top + _rowHeight - view.viewportDimension);
      }
    }
    return KeyEventResult.handled;
  }

  Widget _searchField(int columns) {
    final theme = Theme.of(context);
    final tint = theme.textColorSecondary;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) => _key(event, columns),
      child: TextField(
        focusNode: _input,
        controller: _query,
        onChanged: _search,
        onEditingComplete: _submit,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontFamilyFallback: const [PunkEmojiPicker.fontFamily],
        ),
        decoration: InputDecoration(
          hintText: context.l10n.emojiSearch,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
          prefixIcon: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: PunkIcon(PunkGlyph.search, size: 16, color: tint),
          ),
          suffixIconConstraints: const BoxConstraints(),
          suffixIcon: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: OutlinedButton(
              onPressed: widget.onDismiss,
              style: OutlinedButton.styleFrom(
                foregroundColor: tint,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                minimumSize: Size.zero,
                side: BorderSide(color: theme.border),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: theme.textTheme.labelSmall,
              ),
              child: Text(context.l10n.emojiEscape),
            ),
          ),
        ),
      ),
    );
  }

  Widget _results() {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              _entries.isEmpty
                  ? l10n.emojiNoMatches
                  : l10n.emojiResults(_entries.length),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textColorSecondary,
              ),
            ),
          ),
        ),
        TextButton(
          onPressed: () {
            _query.clear();
            _search('');
            _input.requestFocus();
          },
          style: TextButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(l10n.emojiClear),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final shortcuts = _recent.isEmpty ? widget.catalog.quickPicks : _recent;
    final entries = _entries;
    return TextFieldTapRegion(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final content = constraints.deflate(_padding);
          final columns = (content.maxWidth / 36).floor().clamp(1, 8);
          final scale = MediaQuery.textScalerOf(context);
          final roomForShortcuts = content.maxHeight >= 130 + scale.scale(68);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: _padding.copyWith(bottom: 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _searchField(columns),
                    if (_matches != null)
                      _results()
                    else ...[
                      if (roomForShortcuts) ...[
                        const SizedBox(height: 8),
                        Text(
                          _recent.isEmpty
                              ? l10n.emojiQuickPicks
                              : l10n.emojiRecent,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.textColorSecondary,
                          ),
                        ),
                        Row(
                          children: [
                            for (final entry in shortcuts.take(columns))
                              SizedBox(
                                width: content.maxWidth / columns,
                                child: _tile(entry),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 6),
                      _Categories(
                        selected: _category,
                        onChanged: _chooseCategory,
                        compact: content.maxWidth < scale.scale(265),
                      ),
                      const SizedBox(height: 6),
                      const Divider(height: 1),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  thickness: 3,
                  child: GridView.builder(
                    controller: _scroll,
                    padding: _gridPadding,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisExtent: _rowHeight,
                    ),
                    itemCount: entries.length,
                    itemBuilder: (context, index) =>
                        _tile(entries[index], active: index == _active),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(EmojiEntry item, {bool active = false}) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: active,
      label: item.name,
      child: Material(
        color: active ? theme.accentSubtle : Colors.transparent,
        shape: _tileShape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.onSelected(item.value),
          hoverColor: theme.accentColor.withValues(alpha: .16),
          focusColor: theme.accentColor.withValues(alpha: .24),
          child: SizedBox(
            height: _rowHeight,
            child: ExcludeSemantics(child: _glyph(item.value)),
          ),
        ),
      ),
    );
  }

  Widget _glyph(String value) {
    // Windows draws small bitmap emoji with hard edges. Rasterize at twice
    // the tile resolution and filter only the glyph back to its display size.
    const scale = 2.0;
    return FractionallySizedBox(
      widthFactor: scale,
      heightFactor: scale,
      child: Transform.scale(
        scale: 1 / scale,
        filterQuality: FilterQuality.medium,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: const TextStyle(
              fontFamily: PunkEmojiPicker.fontFamily,
              fontSize: 22 * scale,
            ),
          ),
        ),
      ),
    );
  }
}

class _Categories extends StatelessWidget {
  const _Categories({
    required this.selected,
    required this.onChanged,
    required this.compact,
  });

  final EmojiCategory selected;
  final ValueChanged<EmojiCategory> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final labels = {
      EmojiCategory.gaming: l10n.emojiGaming,
      EmojiCategory.faces: l10n.emojiFaces,
      EmojiCategory.hands: l10n.emojiHands,
      EmojiCategory.symbols: l10n.emojiSymbols,
      EmojiCategory.people: l10n.emojiPeople,
      EmojiCategory.nature: l10n.emojiNature,
      EmojiCategory.food: l10n.emojiFood,
      EmojiCategory.travel: l10n.emojiTravel,
      EmojiCategory.activities: l10n.emojiActivities,
      EmojiCategory.objects: l10n.emojiObjects,
      EmojiCategory.flags: l10n.emojiFlags,
      EmojiCategory.components: l10n.emojiComponents,
    };
    final tabs = labels.keys.take(4).toList();
    if (!tabs.contains(selected)) tabs.last = selected;
    final options = [
      for (final category in labels.keys)
        if (compact || !tabs.contains(category))
          PunkMenuItem(value: category, label: labels[category]!),
    ];
    if (compact) {
      return Align(
        alignment: Alignment.centerLeft,
        child: PunkMenu.choice(
          inline: true,
          value: selected,
          items: options,
          tooltip: l10n.emojiCategories,
          onSelected: onChanged,
        ),
      );
    }
    return Row(
      children: [
        for (final category in tabs)
          Expanded(
            flex: labels[category]!.length + 2,
            child: Semantics(
              selected: selected == category,
              child: TextButton(
                onPressed: () => onChanged(category),
                style: TextButton.styleFrom(
                  foregroundColor: selected == category
                      ? theme.accentColor
                      : theme.textColorSecondary,
                  backgroundColor: selected == category
                      ? theme.accentSubtle
                      : null,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: _tileShape,
                  textStyle: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(
                  labels[category]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        PunkMenu(
          inline: true,
          icon: PunkGlyph.chevronDown,
          tooltip: l10n.emojiCategories,
          items: options,
          onSelected: onChanged,
        ),
      ],
    );
  }
}
