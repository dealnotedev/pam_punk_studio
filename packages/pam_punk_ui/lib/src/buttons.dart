import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'themes.dart';

class CustomButton extends StatelessWidget {
  const CustomButton({
    super.key,
    required this.text,
    required this.style,
    this.prefixIcon,
    this.suffixIcon,
    this.tooltip,
    this.loading = false,
    this.theme,
    this.padding,
    this.onTap,
  });

  static const labelSize = 12.0;
  static const beveledMinWidth = 188.0;

  final String text;
  final CustomButtonStyle style;
  final PunkGlyph? prefixIcon;
  final PunkGlyph? suffixIcon;
  final String? tooltip;
  final bool loading;
  final ThemeData? theme;
  final EdgeInsets? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = this.theme ?? Theme.of(context);
    final prefixIcon = this.prefixIcon;
    final suffixIcon = this.suffixIcon;
    final beveled = style != CustomButtonStyle.secondary;
    final (color, textColor, side) = switch (style) {
      CustomButtonStyle.primary => (
        theme.buttonColorPrimary,
        theme.buttonTextColorPrimary,
        theme.dark
            ? BorderSide.none
            : BorderSide(color: theme.positiveColor.withValues(alpha: 0.56)),
      ),
      CustomButtonStyle.outlined => (
        theme.buttonColorSecondary,
        theme.accentColor,
        BorderSide(color: theme.accentColor.withValues(alpha: 0.65)),
      ),
      CustomButtonStyle.secondary => (
        theme.buttonColorSecondary,
        theme.textColorPrimary,
        BorderSide(color: theme.border, width: 0.5),
      ),
    };
    final shape = beveled
        ? BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(9),
              bottomLeft: Radius.circular(9),
            ),
            side: side,
          )
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: side,
          );
    final defaultPadding = beveled
        ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 7);
    final foreground = textColor.withValues(alpha: onTap != null ? 1 : 0.75);
    final button = Material(
      color: color.withValues(alpha: onTap != null ? 1 : 0.56),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        hoverColor: beveled ? textColor.withValues(alpha: 0.10) : null,
        focusColor: beveled ? textColor.withValues(alpha: 0.20) : null,
        child: Padding(
          padding: padding ?? defaultPadding,
          child: Row(
            mainAxisAlignment: beveled
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                SizedBox.square(
                  dimension: prefixIcon == null ? 10 : 16,
                  child: Center(
                    child: SizedBox.square(
                      dimension: 10,
                      child: CircularProgressIndicator(
                        color: foreground,
                        strokeWidth: 1.5,
                      ),
                    ),
                  ),
                )
              else if (prefixIcon != null)
                PunkIcon(prefixIcon, size: 16, color: foreground),
              if (text.isNotEmpty) ...[
                if (loading || prefixIcon != null) const Gap(8),
                Flexible(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: labelSize,
                      fontWeight: beveled ? FontWeight.w800 : FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ),
              ],
              if (suffixIcon != null) ...[
                if (text.isNotEmpty || loading || prefixIcon != null)
                  const Gap(8),
                PunkIcon(suffixIcon, size: 16, color: foreground),
              ],
            ],
          ),
        ),
      ),
    );
    final sizedButton = beveled
        ? ConstrainedBox(
            constraints: const BoxConstraints(minWidth: beveledMinWidth),
            child: button,
          )
        : button;
    final tooltip = this.tooltip;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: tooltip == null
          ? sizedButton
          : Tooltip(message: tooltip, child: sizedButton),
    );
  }
}

enum CustomButtonStyle { primary, secondary, outlined }
