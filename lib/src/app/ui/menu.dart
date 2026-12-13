import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'themes.dart';

class ListenerMenuItem<T> {
  const ListenerMenuItem({
    required this.value,
    required this.label,
    this.checked,
    this.icon,
  });

  final T value;
  final String label;
  final bool? checked;
  final PunkGlyph? icon;
}

class ListenerMenu<T> extends StatelessWidget {
  const ListenerMenu({
    super.key,
    required this.items,
    this.onSelected,
    this.label,
    this.icon,
    this.tooltip,
  }) : _inline = false,
       assert(label != null || icon != null);

  const ListenerMenu.inline({
    super.key,
    required this.items,
    required String this.label,
    this.onSelected,
  }) : _inline = true,
       icon = null,
       tooltip = '';

  final bool _inline;
  final List<ListenerMenuItem<T>> items;
  final ValueChanged<T>? onSelected;
  final String? label;
  final PunkGlyph? icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onSelected != null && items.isNotEmpty;
    final label = this.label;
    final icon = this.icon;
    final radius = BorderRadius.circular(8);
    final color = label == null ? theme.textColorPrimary : theme.accentColor;
    return PopupMenuButton<T>(
      enabled: enabled,
      onSelected: onSelected,
      tooltip: tooltip,
      borderRadius: radius,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      color: theme.surfaceSecondary,
      shadowColor: Colors.black.withValues(alpha: theme.dark ? 0.42 : 0.12),
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: theme.border, width: 0.5),
      ),
      menuPadding: const EdgeInsets.all(4),
      itemBuilder: (context) => [
        for (final item in items)
          PopupMenuItem<T>(
            value: item.value,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Semantics(
              checked: item.checked,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.icon case final icon?) ...[
                    PunkIcon(icon, size: 16, color: theme.textColorPrimary),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      item.label,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.textColorPrimary,
                      ),
                    ),
                  ),
                  if (item.checked != null) ...[
                    const SizedBox(width: 8),
                    SizedBox.square(
                      dimension: 16,
                      child: item.checked!
                          ? PunkIcon(
                              PunkGlyph.check,
                              size: 16,
                              color: theme.textColorSecondary,
                            )
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
      child: Ink(
        decoration: BoxDecoration(
          color: _inline || label == null
              ? Colors.transparent
              : theme.accentSubtle,
          borderRadius: radius,
        ),
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: Padding(
            padding: _inline
                ? const EdgeInsets.symmetric(vertical: 2)
                : const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) PunkIcon(icon, size: 16, color: color),
                if (label != null) ...[
                  if (icon != null) const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _inline ? FontWeight.w600 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ),
                  SizedBox(width: _inline ? 2 : 6),
                  PunkIcon(PunkGlyph.chevronDown, size: 14, color: color),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
