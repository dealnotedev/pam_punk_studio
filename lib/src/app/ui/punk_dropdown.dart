import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'themes.dart';

class PunkDropdownOption<T> {
  const PunkDropdownOption({
    required this.value,
    required this.label,
    required this.icon,
    this.disabledReason,
  });

  final T value;
  final String label;
  final PunkGlyph icon;
  final String? disabledReason;
}

/// A controlled choice field. A null value always shows the placeholder.
class PunkDropdown<T extends Object> extends StatefulWidget {
  const PunkDropdown({
    super.key,
    required this.label,
    required this.placeholder,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String placeholder;
  final T? value;
  final List<PunkDropdownOption<T>> options;
  final ValueChanged<T> onChanged;

  @override
  State<PunkDropdown<T>> createState() => _PunkDropdownState<T>();
}

class _PunkDropdownState<T extends Object> extends State<PunkDropdown<T>> {
  bool _open = false;
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.arrowDown): ActivateIntent(),
      },
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (value) => setState(() => _focused = value),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: LayoutBuilder(
            builder: (_, constraints) => _menu(theme, constraints.maxWidth),
          ),
        ),
      ),
    );
  }

  Widget _menu(ThemeData theme, double width) => PopupMenuButton<T>(
    tooltip: '',
    position: PopupMenuPosition.under,
    offset: const Offset(0, 4),
    constraints: BoxConstraints.tightFor(width: width.isFinite ? width : null),
    color: theme.surfaceTertiary,
    shadowColor: Colors.black.withValues(alpha: theme.dark ? .42 : .12),
    elevation: 4,
    menuPadding: const EdgeInsets.all(4),
    shape: BeveledRectangleBorder(
      borderRadius: const BorderRadius.only(
        topRight: Radius.circular(8),
        bottomLeft: Radius.circular(8),
      ),
      side: BorderSide(color: theme.border),
    ),
    onOpened: () => setState(() => _open = true),
    onCanceled: () => setState(() => _open = false),
    onSelected: (value) {
      setState(() => _open = false);
      widget.onChanged(value);
    },
    itemBuilder: (_) => [
      for (final option in widget.options) _item(theme, option),
    ],
    child: _field(theme),
  );

  Widget _field(ThemeData theme) {
    final selected = widget.options
        .where((o) => o.value == widget.value)
        .firstOrNull;
    final active = _open || _focused;
    return Semantics(
      label: widget.label,
      child: InputDecorator(
        isFocused: active,
        isHovering: _hovered,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        ),
        child: Row(
          children: [
            if (selected != null) ...[
              PunkIcon(selected.icon, size: 16, color: theme.accentColor),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                selected?.label ?? widget.placeholder,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: selected == null
                      ? theme.textColorSecondary
                      : theme.textColorPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            RotatedBox(
              quarterTurns: _open ? 2 : 0,
              child: PunkIcon(
                PunkGlyph.chevronDown,
                size: 16,
                color: active ? theme.accentColor : theme.textColorSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<T> _item(ThemeData theme, PunkDropdownOption<T> option) {
    final reason = option.disabledReason;
    final selected = widget.value == option.value;
    final color = reason != null
        ? theme.textColorDisabled
        : selected
        ? theme.accentColor
        : theme.textColorPrimary;
    final row = Semantics(
      selected: selected,
      child: Row(
        children: [
          PunkIcon(option.icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              option.label,
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
            ),
          ),
          if (selected) PunkIcon(PunkGlyph.check, size: 16, color: color),
        ],
      ),
    );
    return PopupMenuItem<T>(
      value: option.value,
      enabled: reason == null,
      height: 0,
      padding: EdgeInsets.zero,
      child: Tooltip(
        message: reason ?? '',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: row,
        ),
      ),
    );
  }
}
