import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';

class TrimControls extends StatelessWidget {
  const TrimControls({
    super.key,
    required this.onSetStart,
    required this.onSetEnd,
    required this.onReset,
  });

  final VoidCallback? onSetStart;
  final VoidCallback? onSetEnd;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _buttons(context, compact: box.maxWidth < 220),
  );

  Widget _buttons(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final accent = theme.colorScheme.secondary;
    final border = Color.lerp(theme.border, accent, 0.28)!;
    final trimBackground = Color.alphaBlend(
      accent.withValues(alpha: 0.08),
      theme.surfaceSecondary,
    );
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: theme.textColorPrimary,
      disabledForegroundColor: theme.textColorDisabled,
      overlayColor: accent,
      minimumSize: Size(compact ? 40 : 44, 40),
      padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 11, vertical: 8),
      shape: const RoundedRectangleBorder(),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );

    Widget button({
      required String label,
      required String tooltip,
      required Widget icon,
      required VoidCallback? onPressed,
      bool alwaysExplain = false,
      ButtonStyle? style,
    }) {
      final control = TextButton(
        onPressed: onPressed,
        style: style ?? buttonStyle,
        child: Semantics(
          label: tooltip,
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              if (!compact) ...[
                const Gap(7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
      return Flexible(
        child: compact || alwaysExplain
            ? Tooltip(
                message: tooltip,
                excludeFromSemantics: true,
                child: control,
              )
            : control,
      );
    }

    return Material(
      color: trimBackground,
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(10),
          bottomRight: Radius.circular(10),
        ),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            label: l10n.setStart,
            tooltip: l10n.setStartHere,
            icon: PunkIcon(
              PunkGlyph.trimStart,
              size: 17,
              color: onSetStart == null ? theme.textColorDisabled : accent,
            ),
            onPressed: onSetStart,
          ),
          SizedBox(width: 1, height: 20, child: ColoredBox(color: border)),
          button(
            label: l10n.setEnd,
            tooltip: l10n.setEndHere,
            icon: PunkIcon(
              PunkGlyph.trimEnd,
              size: 17,
              color: onSetEnd == null ? theme.textColorDisabled : accent,
            ),
            onPressed: onSetEnd,
          ),
          button(
            label: l10n.resetTrim,
            tooltip: l10n.wholeClip,
            alwaysExplain: true,
            icon: const PunkIcon(PunkGlyph.reset, size: 17),
            onPressed: onReset,
            style: buttonStyle.copyWith(
              backgroundColor: WidgetStatePropertyAll(theme.surfaceTertiary),
            ),
          ),
        ],
      ),
    );
  }
}
