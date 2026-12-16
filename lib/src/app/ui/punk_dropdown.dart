import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'menu.dart';
import 'punk_input_border.dart';
import 'themes.dart';

class PunkDropdownOption<T extends Object> extends PunkMenuItem<T> {
  const PunkDropdownOption({
    required super.value,
    required super.label,
    required PunkGlyph super.icon,
    super.disabledReason,
  });
}

/// A controlled choice field. A null value always shows the placeholder.
class PunkDropdown<T extends Object> extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => PunkMenu<T>.choice(
        value: value,
        items: options,
        onSelected: onChanged,
        triggerBuilder: _field,
        triggerShape: PunkInputBorder.outline,
        triggerColor: Theme.of(context).inputDecorationTheme.fillColor,
        menuConstraints: BoxConstraints.tightFor(
          width: constraints.hasBoundedWidth ? constraints.maxWidth : null,
        ),
      ),
    );
  }

  Widget _field(
    BuildContext context,
    PunkMenuItem<T>? selected,
    bool open,
    Set<WidgetState> states,
  ) {
    final theme = Theme.of(context);
    final active = open || states.contains(WidgetState.focused);
    return Semantics(
      label: label,
      child: InputDecorator(
        isFocused: active,
        isHovering: states.contains(WidgetState.hovered),
        decoration: InputDecoration(
          enabled: !states.contains(WidgetState.disabled),
          filled: false,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
        ),
        child: Row(
          children: [
            if (selected?.icon case final icon?) ...[
              PunkIcon(icon, size: 16, color: theme.accentColor),
              const Gap(8),
            ],
            Expanded(
              child: Text(
                selected?.label ?? placeholder,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: selected == null
                      ? theme.textColorSecondary
                      : theme.textColorPrimary,
                ),
              ),
            ),
            const Gap(8),
            RotatedBox(
              quarterTurns: open ? 2 : 0,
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
}
