import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';

class GalleryToggleOption<T> {
  const GalleryToggleOption(
    this.value,
    this.label, {
    this.semanticLabel,
    this.leading,
  });

  final T value;
  final String label;
  final String? semanticLabel;
  final Widget Function(bool selected, Color color)? leading;
}

class GalleryToggle<T> extends StatelessWidget {
  const GalleryToggle({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<GalleryToggleOption<T>> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: label,
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: Material(
          color: theme.inputBackground,
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(7),
              bottomLeft: Radius.circular(7),
            ),
            side: BorderSide(color: theme.border, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [for (final option in options) _option(theme, option)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _option(ThemeData theme, GalleryToggleOption<T> option) {
    final change = onChanged;
    final enabled = change != null;
    final selected = option.value == value;
    final accent = theme.accentColor;
    final foreground = !enabled
        ? theme.textColorDisabled
        : selected
        ? theme.textColorPrimary
        : theme.textColorSecondary;
    final shape = BeveledRectangleBorder(
      borderRadius: const BorderRadius.only(
        topRight: Radius.circular(5),
        bottomLeft: Radius.circular(5),
      ),
      side: selected
          ? BorderSide(color: accent.withValues(alpha: enabled ? 0.68 : 0.3))
          : BorderSide.none,
    );
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: option.semanticLabel ?? option.label,
      child: Material(
        color: selected ? theme.accentSubtle : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          hoverColor: accent.withValues(alpha: 0.10),
          focusColor: accent.withValues(alpha: 0.22),
          onTap: change == null ? null : () => change(option.value),
          child: ExcludeSemantics(
            child: Container(
              constraints: const BoxConstraints(minHeight: 28),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (option.leading case final leading?) ...[
                    leading(
                      selected,
                      selected && enabled ? accent : foreground,
                    ),
                    const Gap(4),
                  ],
                  Flexible(
                    child: Text(
                      option.label,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
