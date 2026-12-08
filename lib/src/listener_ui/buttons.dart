import 'package:material_ui/material_ui.dart';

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
  final IconData? prefixIcon;
  final IconData? suffixIcon;
  final String? tooltip;
  final bool loading;
  final ThemeData? theme;
  final EdgeInsets? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = this.theme ?? Theme.of(context);
    final Color color;
    final Color textColor;
    final BoxBorder? border;
    switch (style) {
      case CustomButtonStyle.primary:
        color = theme.buttonColorPrimary;
        textColor = theme.textColorPrimaryInverted;
        border = null;
      case CustomButtonStyle.secondary:
        color = theme.buttonColorSecondary;
        textColor = theme.textColorPrimary;
        border = Border.all(
          color: theme.border,
          strokeAlign: BorderSide.strokeAlignOutside,
          width: 0.5,
        );
    }

    final radius = BorderRadius.circular(6);
    final foreground = textColor.withValues(alpha: onTap != null ? 1 : 0.75);
    final button = Material(
      color: color.withValues(alpha: onTap != null ? 1 : 0.56),
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(border: border, borderRadius: radius),
          padding:
              padding ??
              const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                SizedBox.square(
                  dimension: 10,
                  child: CircularProgressIndicator(
                    color: foreground,
                    strokeWidth: 1.5,
                  ),
                )
              else if (prefixIcon != null)
                Icon(prefixIcon, size: 16, color: foreground),
              if (text.isNotEmpty) ...[
                if (loading || prefixIcon != null) const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ),
              ],
              if (suffixIcon != null) ...[
                if (text.isNotEmpty || loading || prefixIcon != null)
                  const SizedBox(width: 8),
                Icon(suffixIcon, size: 16, color: foreground),
              ],
            ],
          ),
        ),
      ),
    );
    final tooltip = this.tooltip;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: tooltip == null
          ? button
          : Tooltip(message: tooltip, child: button),
    );
  }
}

enum CustomButtonStyle { primary, secondary }
