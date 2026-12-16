import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'themes.dart';

/// Builds the trigger's contents. The menu supplies gestures, focus and semantics.
typedef PunkMenuTriggerBuilder<T extends Object> = Widget Function(
  BuildContext context,
  PunkMenuItem<T>? selected,
  bool open,
  Set<WidgetState> states,
);

class PunkMenuItem<T extends Object> {
  const PunkMenuItem({
    required this.value,
    required this.label,
    this.checked,
    this.icon,
    this.destructive = false,
    this.disabledReason,
    bool enabled = true,
  }) : enabled = enabled && disabledReason == null;

  final T value;
  final String label;

  /// For independently checked actions. Choices use [PunkMenu.value].
  final bool? checked;
  final PunkGlyph? icon;
  final bool destructive;

  /// A reason disables the item and appears in a tooltip.
  final String? disabledReason;
  final bool enabled;
}

/// An action menu. Use [PunkMenu.choice] for mutually exclusive options.
class PunkMenu<T extends Object> extends StatefulWidget {
  const PunkMenu({
    super.key,
    required this.items,
    this.onSelected,
    this.label,
    this.title,
    this.icon,
    this.tooltip,
    this.inline = false,
    this.onOpen,
    this.onClose,
    this.triggerBuilder,
    this.triggerShape,
    this.triggerColor,
    this.menuConstraints = _defaultConstraints,
    this.offset = const Offset(0, 4),
  }) : _choice = false,
       value = null,
       assert(
         triggerBuilder != null ||
             label != null ||
             (icon != null && tooltip != null),
       );

  /// Displays the selected item's label and icon. The caller owns the value.
  const PunkMenu.choice({
    super.key,
    required this.items,
    required this.value,
    this.onSelected,
    String? placeholder,
    this.title,
    this.tooltip,
    this.inline = false,
    this.onOpen,
    this.onClose,
    this.triggerBuilder,
    this.triggerShape,
    this.triggerColor,
    this.menuConstraints = _defaultConstraints,
    this.offset = const Offset(0, 4),
  }) : _choice = true,
       icon = null,
       label = placeholder;

  static const _defaultConstraints = BoxConstraints(
    minWidth: 144,
    maxWidth: 320,
    maxHeight: 360,
  );

  final bool _choice;

  /// Use a compact, transparent trigger alongside other text.
  final bool inline;

  /// The selected value for [PunkMenu.choice]. Null leaves every option unselected.
  final T? value;

  /// Values must be unique. An empty list disables the trigger.
  final List<PunkMenuItem<T>> items;

  /// Called after the menu closes. Null disables the trigger.
  final ValueChanged<T>? onSelected;
  final String? label;

  /// Optional non-interactive heading at the top of the open menu.
  final String? title;
  final PunkGlyph? icon;
  final String? tooltip;
  final VoidCallback? onOpen;

  /// Called on dismissal or selection while the menu is mounted.
  final VoidCallback? onClose;

  final PunkMenuTriggerBuilder<T>? triggerBuilder;

  /// The trigger Material clips its ink and contents to this shape.
  final ShapeBorder? triggerShape;

  /// Overrides the trigger Material's background color.
  final Color? triggerColor;
  final BoxConstraints menuConstraints;
  final Offset offset;

  @override
  State<PunkMenu<T>> createState() => _PunkMenuState<T>();
}

class _PunkMenuState<T extends Object> extends State<PunkMenu<T>> {
  // The first matching activator wins. Consume repeats so holding the key
  // that opened the menu can't select an item or start playback.
  static final _activationShortcuts = <ShortcutActivator, Intent>{
    for (final key in [
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
    ]) ...{
      SingleActivator(key, includeRepeats: false): const ActivateIntent(),
      SingleActivator(key): const DoNothingIntent(),
    },
  };

  final _controller = MenuController();
  final _states = WidgetStatesController();

  bool get _enabled => widget.onSelected != null && widget.items.isNotEmpty;

  @override
  void didUpdateWidget(PunkMenu<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled && _controller.isOpen) _controller.close();
  }

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    assert(
      widget.items.map((item) => item.value).toSet().length ==
          widget.items.length,
      'Menu values must be unique.',
    );
    assert(
      !widget._choice || widget.items.every((item) => item.checked == null),
      'Use value instead of checked in a choice menu.',
    );
    final selected = widget.items
        .where((item) => item.value == widget.value)
        .firstOrNull;
    final initial = selected != null && selected.enabled
        ? selected
        : widget.items.where((item) => item.enabled).firstOrNull;
    final hasIcons = widget.items.any((item) => item.icon != null);
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        // A shortcut can move focus outside the menu without a pointer event.
        if (!focused && _controller.isOpen) _controller.close();
      },
      child: Shortcuts(
        shortcuts: _activationShortcuts,
        // Let the menu restore the previous focus. A childFocusNode would
        // focus the trigger even when the menu was opened with the mouse.
        child: MenuAnchor(
          controller: _controller,
          onOpen: widget.onOpen,
          onClose: widget.onClose,
          consumeOutsideTap: true,
          crossAxisUnconstrained: false,
          clipBehavior: Clip.antiAlias,
          alignmentOffset: widget.offset,
          style: _menuStyle(theme),
          builder: (context, controller, _) => Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.arrowDown): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.arrowUp): ActivateIntent(),
            },
            child: _trigger(theme, controller.isOpen, selected),
          ),
          menuChildren: [
            if (widget.title case final title?)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.textColorSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            for (final item in widget.items)
              _MenuRow(
                key: ValueKey(item.value),
                item: item,
                selected: widget._choice ? item == selected : null,
                reserveIcon: hasIcons,
                autofocus: item == initial,
                onSelected: _select,
              ),
          ],
        ),
      ),
    );
  }

  MenuStyle _menuStyle(ThemeData theme) => MenuStyle(
    alignment: AlignmentDirectional.bottomStart,
    visualDensity: VisualDensity.standard,
    minimumSize: WidgetStatePropertyAll(widget.menuConstraints.smallest),
    maximumSize: WidgetStatePropertyAll(widget.menuConstraints.biggest),
    backgroundColor: WidgetStatePropertyAll(theme.surfaceSecondary),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    shadowColor: WidgetStatePropertyAll(
      Colors.black.withValues(alpha: theme.dark ? .42 : .16),
    ),
    elevation: const WidgetStatePropertyAll(6),
    padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
    side: WidgetStatePropertyAll(BorderSide(color: theme.border)),
    shape: WidgetStatePropertyAll(_bevel(9)),
  );

  Widget _trigger(ThemeData theme, bool open, PunkMenuItem<T>? selected) {
    final builder = widget.triggerBuilder;
    final iconOnly = !widget._choice && widget.label == null && builder == null;
    final filled = builder == null && (open || !widget.inline && !iconOnly);
    final trigger = Semantics(
      container: true,
      enabled: _enabled,
      button: true,
      expanded: open,
      label: iconOnly ? widget.tooltip : null,
      child: Material(
        color:
            widget.triggerColor ??
            (filled ? theme.accentSubtle : Colors.transparent),
        shape: widget.triggerShape ?? _bevel(builder == null ? 5 : 0),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          statesController: _states,
          hoverColor: theme.accentColor.withValues(alpha: .10),
          focusColor: theme.accentColor.withValues(alpha: .22),
          onTap: !_enabled
              ? null
              : open
              ? _controller.close
              : _controller.open,
          child: builder == null
              ? _button(theme, open, selected)
              : ValueListenableBuilder(
                  valueListenable: _states,
                  builder: (context, states, _) =>
                      builder(context, selected, open, states),
                ),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    return tooltip == null
        ? trigger
        : Tooltip(
            message: tooltip,
            excludeFromSemantics: iconOnly,
            child: trigger,
          );
  }

  Widget _button(ThemeData theme, bool open, PunkMenuItem<T>? selected) {
    final label =
        selected?.label ??
        widget.label ??
        (widget._choice
            ? MaterialLocalizations.of(context).showMenuTooltip
            : null);
    final inline = widget.inline;
    final accent = theme.accentColor;
    final color = !_enabled
        ? theme.textColorDisabled
        : label == null && !open
        ? theme.textColorPrimary
        : accent;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (selected?.icon ?? widget.icon case final icon?)
          PunkIcon(icon, size: 16, color: color),
        if (label != null)
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: inline
          ? const EdgeInsets.symmetric(horizontal: 5, vertical: 3)
          : const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: inline ? 2 : 6,
        children: [
          Flexible(child: content),
          if (label != null)
            RotatedBox(
              quarterTurns: open ? 2 : 0,
              child: PunkIcon(PunkGlyph.chevronDown, size: 14, color: color),
            ),
        ],
      ),
    );
  }

  // MenuItemButton dispatches after the overlay closes. Recheck the current
  // options in case closing the menu changed the available actions.
  void _select(T value) {
    if (mounted &&
        widget.items.any((item) => item.value == value && item.enabled)) {
      widget.onSelected?.call(value);
    }
  }
}

class _MenuRow<T extends Object> extends StatelessWidget {
  const _MenuRow({
    super.key,
    required this.item,
    required this.selected,
    required this.reserveIcon,
    required this.autofocus,
    required this.onSelected,
  });

  final PunkMenuItem<T> item;
  final bool? selected;
  final bool reserveIcon;
  final bool autofocus;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = selected ?? item.checked ?? false;
    final accent = item.destructive
        ? theme.colorScheme.error
        : theme.accentColor;
    final color = !item.enabled
        ? theme.textColorDisabled
        : active || item.destructive
        ? accent
        : theme.textColorPrimary;
    final button = MenuItemButton(
      autofocus: autofocus,
      onPressed: item.enabled ? () => onSelected(item.value) : null,
      onFocusChange: (focused) {
        if (focused && autofocus) {
          Scrollable.of(context).position.ensureVisible(
            context.findRenderObject()!,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      },
      style: ButtonStyle(
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        ),
        shape: WidgetStatePropertyAll(_bevel(5)),
        backgroundColor: WidgetStatePropertyAll(
          active ? theme.accentSubtle : Colors.transparent,
        ),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          final focused = states.contains(WidgetState.focused);
          return accent.withValues(alpha: focused ? .18 : .09);
        }),
      ),
      leadingIcon: switch (item.icon) {
        final icon? => PunkIcon(icon, size: 16, color: color),
        null when reserveIcon => const SizedBox.square(dimension: 16),
        null => null,
      },
      trailingIcon: selected == null && item.checked == null
          ? null
          : SizedBox.square(
              dimension: 16,
              child: active
                  ? PunkIcon(PunkGlyph.check, size: 16, color: color)
                  : null,
            ),
      child: Semantics(
        hint: item.disabledReason,
        button: true,
        selected: selected,
        inMutuallyExclusiveGroup: selected != null,
        checked: item.checked,
        child: Text(
          item.label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: color,
          ),
        ),
      ),
    );
    final reason = item.disabledReason;
    return reason == null
        ? button
        : Tooltip(message: reason, excludeFromSemantics: true, child: button);
  }
}

BeveledRectangleBorder _bevel(double cut) {
  final radius = Radius.circular(cut);
  return BeveledRectangleBorder(
    borderRadius: BorderRadius.only(topRight: radius, bottomLeft: radius),
  );
}
