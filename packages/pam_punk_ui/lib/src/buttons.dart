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
    final Color color;
    final Color textColor;
    final ShapeBorder shape;
    switch (style) {
      case CustomButtonStyle.primary:
        color = theme.buttonColorPrimary;
        textColor = theme.buttonTextColorPrimary;
        shape = BeveledRectangleBorder(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(9),
            bottomLeft: Radius.circular(9),
          ),
          side: theme.dark
              ? BorderSide.none
              : BorderSide(color: theme.positiveColor.withValues(alpha: 0.56)),
        );
      case CustomButtonStyle.secondary:
        color = theme.buttonColorSecondary;
        textColor = theme.textColorPrimary;
        shape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: theme.border, width: 0.5),
        );
    }

    final primary = style == CustomButtonStyle.primary;
    final defaultPadding = primary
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
        hoverColor: primary ? textColor.withValues(alpha: 0.10) : null,
        focusColor: primary ? textColor.withValues(alpha: 0.20) : null,
        child: Padding(
          padding: padding ?? defaultPadding,
          child: Row(
            mainAxisAlignment: primary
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
                      fontSize: 12,
                      fontWeight: primary ? FontWeight.w800 : FontWeight.w600,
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
    final sizedButton = primary
        ? ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 188),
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

enum CustomButtonStyle { primary, secondary }
