import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'punk_action.dart';
import 'punk_progress_bar.dart';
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
  static const fullSizeMinWidth = 188.0;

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
    final fullSize = style != CustomButtonStyle.secondary;
    final enabled = onTap != null && !loading;
    final (color, textColor) = switch (style) {
      CustomButtonStyle.primary => (
        theme.buttonColorPrimary,
        theme.buttonTextColorPrimary,
      ),
      CustomButtonStyle.accent => (
        theme.buttonColorSecondary,
        theme.accentColor,
      ),
      CustomButtonStyle.secondary => (
        theme.buttonColorSecondary,
        theme.textColorPrimary,
      ),
    };
    final defaultPadding = fullSize
        ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 7);
    final foreground = enabled || loading
        ? textColor
        : theme.textColorSecondary;
    final button = PunkAction(
      radius: fullSize ? 13 : 10,
      color: enabled || loading ? color : theme.inputBackground,
      onTap: enabled ? onTap : null,
      padding: padding ?? defaultPadding,
      child: Row(
        mainAxisAlignment: fullSize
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
                  child: PunkActivityIndicator(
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
                  fontWeight: fullSize ? FontWeight.w800 : FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ],
          if (suffixIcon != null) ...[
            if (text.isNotEmpty || loading || prefixIcon != null) const Gap(8),
            PunkIcon(suffixIcon, size: 16, color: foreground),
          ],
        ],
      ),
    );
    final sizedButton = fullSize
        ? ConstrainedBox(
            constraints: const BoxConstraints(minWidth: fullSizeMinWidth),
            child: button,
          )
        : button;
    final tooltip = this.tooltip;
    return Semantics(
      button: true,
      enabled: enabled,
      child: tooltip == null
          ? sizedButton
          : Tooltip(message: tooltip, child: sizedButton),
    );
  }
}

enum CustomButtonStyle { primary, secondary, accent }
