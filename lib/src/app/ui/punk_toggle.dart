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
    return SizedBox.square(
      dimension: 19,
      child: PunkSurface(
        depth: active ? PunkDepth.pressed : PunkDepth.inset,
        radius: 6,
        color: active ? theme.accentColor : theme.inputBackground,
        child: AnimatedScale(
          scale: active ? 1 : 0,
          duration: duration,
          child: PunkIcon(
            mixed ? PunkGlyph.minus : PunkGlyph.check,
            size: 16,
            color: theme.colorScheme.onPrimary,
          ),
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
    return SizedBox(
      width: 46,
      height: 24,
      child: PunkSurface(
        depth: PunkDepth.inset,
        radius: 12,
        color: value ? theme.accentColor : theme.inputBackground,
        padding: const EdgeInsets.all(3),
        child: AnimatedAlign(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: value
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: SizedBox.square(
            dimension: 18,
            child: PunkSurface(
              radius: 9,
              color: value
                  ? theme.colorScheme.onPrimary
                  : theme.surfaceTertiary,
              child: Center(
                child: AnimatedContainer(
                  duration: duration,
                  width: value ? 6 : 4,
                  height: value ? 6 : 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: value ? theme.accentColor : theme.textColorSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
    final duration = PunkMotion.duration(context);
    final radius = iconOnly
        ? 0.0
        : isSwitch
        ? 12.0
        : 6.0;
    final indicator = ExcludeSemantics(child: _indicator(theme, duration));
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
              SizedBox.square(dimension: 24, child: Center(child: indicator))
            else
              indicator,
            Positioned.fill(
              child: ClipPath(
                clipper: ShapeBorderClipper(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                  ),
                ),
                child: PunkAction(
                  depth: PunkDepth.flat,
                  radius: iconOnly ? 5 : radius,
                  color: Colors.transparent,
                  hoverColor: theme.accentColor.withValues(alpha: .12),
                  onTap: change == null ? null : () => change(!value && !mixed),
                  mouseCursor: WidgetStateMouseCursor.clickable,
                  child: const SizedBox.expand(),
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
