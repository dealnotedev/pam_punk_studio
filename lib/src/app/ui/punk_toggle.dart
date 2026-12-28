import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'themes.dart';

/// A labeled checkbox. Only the indicator is interactive.
class PunkCheckbox extends _PunkToggle {
  /// A mixed checkbox shows a dash and clears the selection on activation.
  const PunkCheckbox({
    super.key,
    required super.label,
    required super.value,
    required super.onChanged,
    super.mixed,
    super.dense,
  }) : super(isSwitch: false);

  /// A standalone indicator with an accessible name for compact layouts.
  /// Its 24 × 24 target surrounds the box, so a near miss still checks it.
  const PunkCheckbox.iconOnly({
    super.key,
    required super.label,
    required super.value,
    required super.onChanged,
    super.mixed,
  }) : super(isSwitch: false, iconOnly: true);

  @override
  Widget _indicator(ThemeData theme, Duration duration) {
    final active = value || mixed;
    return AnimatedContainer(
      width: 19,
      height: 19,
      duration: duration,
      decoration: _bevel(
        4,
        active ? theme.accentColor : theme.inputBackground,
        side: BorderSide(
          color: active ? theme.accentColor : theme.textColorSecondary,
          width: .75,
        ),
      ),
      child: AnimatedScale(
        scale: active ? 1 : 0,
        duration: duration,
        child: PunkIcon(
          mixed ? PunkGlyph.minus : PunkGlyph.check,
          size: 16,
          color: theme.colorScheme.onPrimary,
        ),
      ),
    );
  }
}

/// A labeled switch. Only the indicator is interactive.
class PunkSwitch extends _PunkToggle {
  const PunkSwitch({
    super.key,
    required super.label,
    required super.value,
    required super.onChanged,
    super.dense,
    super.padding,
  }) : super(isSwitch: true);

  @override
  Widget _indicator(ThemeData theme, Duration duration) {
    final grip = BorderSide(
      color: theme.colorScheme.onPrimary.withValues(alpha: .7),
    );
    return AnimatedContainer(
      width: 46,
      height: 24,
      duration: duration,
      padding: const EdgeInsets.all(2.5),
      decoration: _bevel(
        6,
        value ? theme.accentSubtle : theme.inputBackground,
        side: BorderSide(
          color: value ? theme.accentColor : theme.textColorDisabled,
          width: .5,
        ),
      ),
      child: AnimatedAlign(
        duration: duration,
        curve: Curves.easeOut,
        alignment: value
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: AnimatedContainer(
          width: 18,
          height: 18,
          duration: duration,
          decoration: _bevel(
            4,
            value ? theme.accentColor : theme.textColorSecondary,
          ),
          child: Center(
            child: Container(
              width: 6,
              height: 8,
              decoration: BoxDecoration(
                border: Border.symmetric(vertical: grip),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

ShapeDecoration _bevel(
  double cut,
  Color color, {
  BorderSide side = BorderSide.none,
}) {
  return ShapeDecoration(color: color, shape: _shape(cut, side));
}

BeveledRectangleBorder _shape(double cut, [BorderSide side = BorderSide.none]) {
  final radius = Radius.circular(cut);
  return BeveledRectangleBorder(
    borderRadius: BorderRadius.only(topRight: radius, bottomLeft: radius),
    side: side,
  );
}

sealed class _PunkToggle extends StatelessWidget {
  const _PunkToggle({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.isSwitch,
    this.mixed = false,
    this.dense = false,
    this.padding,
    this.iconOnly = false,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isSwitch;
  final bool mixed;
  final bool dense;
  final EdgeInsetsGeometry? padding;
  final bool iconOnly;

  Widget _indicator(ThemeData theme, Duration duration);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final change = onChanged;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    final control = Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      },
      child: Semantics(
        container: true,
        label: label,
        checked: isSwitch ? null : value && !mixed,
        mixed: isSwitch ? null : mixed,
        toggled: isSwitch ? value : null,
        enabled: change != null,
        child: Stack(
          children: [
            if (iconOnly)
              SizedBox.square(
                dimension: 24,
                child: Center(
                  child: ExcludeSemantics(child: _indicator(theme, duration)),
                ),
              )
            else
              ExcludeSemantics(child: _indicator(theme, duration)),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                shape: _shape(isSwitch ? 6 : 4),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: change == null ? null : () => change(!value && !mixed),
                  mouseCursor: WidgetStateMouseCursor.clickable,
                  hoverColor: theme.textColorPrimary.withValues(alpha: .14),
                  focusColor: theme.accentColor.withValues(alpha: .32),
                  splashFactory: NoSplash.splashFactory,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (iconOnly) {
      return Opacity(opacity: change == null ? .55 : 1, child: control);
    }
    final caption = Text(
      label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: theme.textColorPrimary,
      ),
    );
    return Opacity(
      opacity: change == null ? .55 : 1,
      child: Padding(
        padding:
            padding ??
            EdgeInsets.symmetric(horizontal: 2, vertical: dense ? 8 : 12),
        child: Row(
          spacing: 11,
          children: [
            if (!isSwitch) control,
            Expanded(child: ExcludeSemantics(child: caption)),
            if (isSwitch) control,
          ],
        ),
      ),
    );
  }
}
