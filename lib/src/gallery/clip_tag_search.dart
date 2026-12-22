import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/clip_tag_chip.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_tags.dart';

/// Searches the available tags without modifying any clip's metadata.
class ClipTagSearch extends StatefulWidget {
  const ClipTagSearch({
    super.key,
    required this.compact,
    required this.focusNode,
    required this.suggestions,
    required this.selectedKeys,
    required this.untaggedCount,
    required this.untagged,
    required this.onToggleUntagged,
    required this.onToggle,
    this.onClear,
    this.anchor,
  });

  final bool compact;

  /// A passive anchor keeps Ctrl+F available in the title-only editor toolbar.
  final Widget? anchor;
  final FocusNode focusNode;
  final List<ClipTagSuggestion> suggestions;
  final Set<String> selectedKeys;
  final int untaggedCount;
  final bool untagged;
  final VoidCallback? onToggleUntagged;
  final ValueChanged<String>? onToggle;
  final VoidCallback? onClear;

  @override
  State<ClipTagSearch> createState() => _ClipTagSearchState();
}

class _ClipTagSearchState extends State<ClipTagSearch> {
  static const _frequentCount = 4;
  static const _menuPadding = EdgeInsets.all(8);

  final _menu = MenuController();
  final _text = TextEditingController();
  final _input = FocusNode();
  final _scroll = ScrollController(keepScrollOffset: false);
  // A null option filters clips without tags. Every tag name stays available.
  List<ClipTagSuggestion?> _matches = const [];
  int _active = -1;

  String get _query => clipTagKey(_text.text);
  bool get _enabled =>
      widget.onToggle != null || widget.onToggleUntagged != null;

  double get _rowHeight =>
      MediaQuery.textScalerOf(context).scale(12) * 1.4 + 18;
  double get _headingHeight => _rowHeight - 8;

  @override
  void didUpdateWidget(ClipTagSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_menu.isOpen) return;
    if (!_enabled || oldWidget.compact != widget.compact) {
      _menu.close();
    } else if (widget.suggestions != oldWidget.suggestions) {
      _updateMatches();
    }
  }

  void _updateMatches() {
    final query = _query;
    if (query.isEmpty) {
      final tags = widget.suggestions.toList()..sort(compareClipTagUsage);
      final more = tags.skip(_frequentCount).toList()
        ..sort((a, b) => clipTagKey(a.name).compareTo(clipTagKey(b.name)));
      _matches = [null, ...tags.take(_frequentCount), ...more];
      _active = -1;
      return;
    }
    final untagged = context.l10n.clipTagUntagged;
    String key(ClipTagSuggestion? tag) => clipTagKey(tag?.name ?? untagged);
    _matches = [
      if (key(null).contains(query)) null,
      for (final tag in widget.suggestions)
        if (key(tag).contains(query)) tag,
    ];
    _matches.sort((a, b) {
      final order = compareClipTagMatches(key(a), key(b), query);
      if (order != 0 || a == b) return order;
      if (a == null) return -1;
      return b == null ? 1 : 0;
    });
    _active = _matches.isEmpty ? -1 : 0;
  }

  @override
  void dispose() {
    _text.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _open() {
    if (!_enabled) return;
    if (!_menu.isOpen) _menu.open();
    _input.requestFocus();
  }

  void _reset() {
    _active = -1;
    _matches = const [];
    _text.clear();
    // Focus can also be on Clear all when the popup closes.
    widget.focusNode.unfocus();
  }

  bool _canChoose(ClipTagSuggestion? tag) =>
      tag == null ? widget.onToggleUntagged != null : widget.onToggle != null;

  void _choose(ClipTagSuggestion? tag) {
    if (!_canChoose(tag)) return;
    _menu.close();
    if (tag == null) {
      widget.onToggleUntagged?.call();
    } else {
      widget.onToggle?.call(tag.name);
    }
  }

  void _submit() {
    if (_active >= 0) _choose(_matches[_active]);
  }

  void _move(int step) {
    final length = _matches.length;
    if (length == 0) return;
    setState(
      () => _active = (_active < 0 && step < 0)
          ? length - 1
          : (_active + step) % length,
    );
    if (!_scroll.hasClients) return;
    final headings = _query.isNotEmpty || _active == 0
        ? 0
        : (_active <= _frequentCount ? 1 : 2);
    // Keep a row's inset visible when navigating with the keyboard.
    final top = _active * _rowHeight + headings * _headingHeight;
    final bottom = top + _rowHeight + _menuPadding.vertical;
    final view = _scroll.position;
    if (top < view.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > view.pixels + view.viewportDimension) {
      _scroll.jumpTo(bottom - view.viewportDimension);
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      _menu.close();
      return KeyEventResult.handled;
    }
    if (!_text.value.composing.isCollapsed) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      _move(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      skipTraversal: true,
      canRequestFocus: _enabled,
      onFocusChange: (focused) {
        if (!focused) {
          _menu.close();
        } else if (widget.focusNode.hasPrimaryFocus || _input.hasFocus) {
          _open();
        }
      },
      child: RawMenuAnchor(
        controller: _menu,
        onOpen: _updateMatches,
        onClose: _reset,
        overlayBuilder: _popup,
        builder: (context, menu, _) {
          if (widget.anchor case final anchor?) return anchor;
          if (!widget.compact) {
            // Keep Left and Right editing the query inside the menu anchor.
            return DefaultTextEditingShortcuts(child: _field(context));
          }
          final count = widget.untagged ? 1 : widget.selectedKeys.length;
          return CustomButton(
            style: CustomButtonStyle.secondary,
            prefixIcon: PunkGlyph.search,
            text: count == 0 ? '' : count.toString(),
            tooltip: '${context.l10n.clipTagSearch} (Ctrl+F)',
            padding: const EdgeInsets.all(7),
            onTap: !_enabled
                ? null
                : menu.isOpen
                ? menu.close
                : _open,
          );
        },
      ),
    );
  }

  Widget _field(BuildContext context) {
    final theme = Theme.of(context);
    final open = _menu.isOpen;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _key,
      child: TextField(
        groupId: _menu,
        enabled: _enabled,
        focusNode: _input,
        controller: _text,
        onTap: _open,
        onChanged: (_) {
          if (_scroll.hasClients) _scroll.jumpTo(0);
          setState(_updateMatches);
        },
        textInputAction: TextInputAction.done,
        onEditingComplete: _submit,
        style: theme.textTheme.bodyMedium,
        decoration: InputDecoration(
          hintText: context.l10n.clipTagSearch,
          contentPadding: const EdgeInsets.symmetric(vertical: 9),
          prefixIconConstraints: const BoxConstraints(minWidth: 36),
          prefixIcon: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: PunkIcon(
              PunkGlyph.search,
              size: 16,
              color: open ? theme.accentColor : theme.textColorSecondary,
            ),
          ),
          suffixIconConstraints: const BoxConstraints(minWidth: 36),
          suffixIcon: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: open
                ? ExcludeFocusTraversal(
                    // Escape closes the picker. Tab goes straight to Clear all.
                    excluding: widget.compact && widget.onClear != null,
                    child: RippleIcon(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      size: 15,
                      padding: 5,
                      onTap: _menu.close,
                      iconWidget: PunkIcon(
                        PunkGlyph.close,
                        size: 15,
                        color: theme.textColorSecondary,
                      ),
                    ),
                  )
                : Container(
                    margin: const EdgeInsets.only(right: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: theme.surfaceTertiary,
                      border: Border.all(color: theme.border),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Ctrl+F',
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.textColorSecondary,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _popup(BuildContext context, RawMenuOverlayInfo info) {
    final theme = Theme.of(context);
    final rect = info.anchorRect;
    final width = math.min(
      math.max(rect.width, 280.0),
      info.overlaySize.width - 16,
    );
    final top = rect.bottom + 6;
    return Positioned(
      top: top,
      left: math.max(8, rect.right - width),
      width: width,
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: Material(
          elevation: 6,
          clipBehavior: Clip.antiAlias,
          color: theme.surfaceSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: theme.border),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (info.overlaySize.height - top - 8).clamp(0, 350),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.compact)
                  Padding(
                    padding: _menuPadding.copyWith(bottom: 0),
                    child: _compactSearch(context),
                  ),
                Flexible(child: _results(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _compactSearch(BuildContext context) {
    if (widget.onClear == null) return _field(context);
    return Row(
      spacing: 8,
      children: [
        Expanded(child: _field(context)),
        TextFieldTapRegion(
          groupId: _menu,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _menu.close,
              const SingleActivator(LogicalKeyboardKey.space): _clear,
            },
            child: TextButton(
              onPressed: _clear,
              child: Text(context.l10n.clipTagClearAll),
            ),
          ),
        ),
      ],
    );
  }

  void _clear() {
    _menu.close();
    widget.onClear?.call();
  }

  Widget _results(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    if (_matches.isEmpty) {
      return Semantics(
        liveRegion: true,
        child: Padding(
          padding: _menuPadding + const EdgeInsets.all(12),
          child: Text(
            l10n.clipTagsNoMatches,
            style: TextStyle(color: theme.textColorSecondary),
          ),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: _menuPadding,
      shrinkWrap: true,
      itemCount: _matches.length,
      itemBuilder: (context, index) {
        final tag = _matches[index];
        final heading = switch (index - 1) {
          0 => l10n.clipTagsFrequent,
          _frequentCount => l10n.clipTagsMore,
          _ => null,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_query.isEmpty && heading != null)
              Container(
                height: _headingHeight,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  heading,
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.textColorSecondary,
                  ),
                ),
              ),
            _option(context, tag, _active == index),
          ],
        );
      },
    );
  }

  Widget _option(BuildContext context, ClipTagSuggestion? tag, bool active) {
    final theme = Theme.of(context);
    final selected = tag == null
        ? widget.untagged
        : widget.selectedKeys.contains(clipTagKey(tag.name));
    final radius = BorderRadius.circular(5);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: active ? theme.accentSubtle : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          canRequestFocus: false,
          borderRadius: radius,
          onTap: _canChoose(tag) ? () => _choose(tag) : null,
          child: Container(
            height: _rowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    spacing: 6,
                    children: [
                      if (tag == null) ...[
                        PunkIcon(
                          PunkGlyph.untagged,
                          size: 16,
                          color: theme.accentColor,
                        ),
                        Flexible(
                          child: Text(
                            context.l10n.clipTagUntagged,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: theme.accentColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ] else
                        Flexible(child: ClipTagChip(label: tag.name)),
                      if (selected)
                        PunkIcon(
                          PunkGlyph.check,
                          size: 15,
                          color: theme.accentColor,
                        ),
                    ],
                  ),
                ),
                const Gap(8),
                Text(
                  context.l10n.clipTagFilterCount(
                    tag?.usageCount ?? widget.untaggedCount,
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.textColorSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
