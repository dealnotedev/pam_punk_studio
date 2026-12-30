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
        child: PunkSurface(
          depth: PunkDepth.inset,
          radius: 14,
          padding: const EdgeInsets.all(5),
          child: Wrap(
            spacing: 3,
            runSpacing: 3,
            children: [for (final option in options) _option(theme, option)],
          ),
        ),
      ),
    );
  }

  Widget _option(ThemeData theme, GalleryToggleOption<T> option) {
    final change = onChanged;
    final enabled = change != null;
    final selected = option.value == value;
    final foreground = !enabled
        ? theme.textColorDisabled
        : selected
        ? theme.accentColor
        : theme.textColorSecondary;
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: option.semanticLabel ?? option.label,
      child: PunkAction(
        depth: selected ? PunkDepth.raised : PunkDepth.flat,
        selected: selected && !enabled,
        radius: 10,
        onTap: change == null ? null : () => change(option.value),
        child: ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minHeight: 28),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (option.leading case final leading?) ...[
                  leading(selected, foreground),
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
    );
  }
}
