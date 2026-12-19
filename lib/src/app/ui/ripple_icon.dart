import 'package:material_ui/material_ui.dart';

class RippleIcon extends StatelessWidget {
  const RippleIcon({
    super.key,
    required this.iconWidget,
    required this.size,
    this.padding = 8,
    this.onTap,
    this.tooltip,
    this.disabledReason,
    this.background,
    this.borderRadius,
    this.hoverColor,
  });

  final Widget iconWidget;
  final double size;
  final double padding;
  final VoidCallback? onTap;
  final String? tooltip;

  /// Why the action is unavailable while [onTap] is null. The tooltip shows
  /// it under [tooltip], and screen readers hear it as a hint, so the
  /// button keeps its name.
  final String? disabledReason;
  final Color? background;
  final BorderRadius? borderRadius;
  final Color? hoverColor;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(size / 2 + padding);
    final iconButton = Material(
      color: background,
      borderRadius: radius,
      type: background == null
          ? MaterialType.transparency
          : MaterialType.canvas,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        focusColor: Theme.of(context).colorScheme.secondary
            .withValues(alpha: .28),
        hoverColor: hoverColor,
        child: SizedBox.square(
          dimension: size + padding * 2,
          child: Center(
            child: Opacity(
              opacity: onTap == null ? 0.45 : 1,
              child: iconWidget,
            ),
          ),
        ),
      ),
    );
    final tooltip = this.tooltip;
    final reason = onTap == null ? disabledReason : null;
    if (reason != null) {
      return Semantics(
        button: true,
        enabled: false,
        label: tooltip,
        hint: reason,
        child: Tooltip(
          message: tooltip == null ? reason : '$tooltip\n$reason',
          excludeFromSemantics: true,
          child: iconButton,
        ),
      );
    }
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: tooltip == null
          ? iconButton
          : Tooltip(message: tooltip, child: iconButton),
    );
  }
}
