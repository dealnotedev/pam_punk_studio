import 'package:flutter/services.dart';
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
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 220;
          Widget button(
            PunkGlyph glyph,
            String tooltip,
            VoidCallback? onTap, {
            String? label,
          }) {
            final iconOnly = label == null || compact;
            final textColor = onTap == null
                ? theme.textColorDisabled
                : theme.textColorPrimary;
            final glyphColor = onTap == null || glyph == PunkGlyph.reset
                ? textColor
                : theme.colorScheme.secondary;
            final key = Semantics(
              label: tooltip,
              button: true,
              enabled: onTap != null,
              child: PunkAction(
                onTap: onTap,
                radius: 11,
                child: ExcludeSemantics(
                  child: Container(
                    width: iconOnly ? 38 : null,
                    constraints: const BoxConstraints(minHeight: 38),
                    padding: EdgeInsets.symmetric(
                      horizontal: iconOnly ? 0 : 11,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        PunkIcon(glyph, size: 17, color: glyphColor),
                        if (!iconOnly) ...[
                          const Gap(7),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textColor,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
            return iconOnly
                ? Tooltip(
                    message: tooltip,
                    excludeFromSemantics: true,
                    child: key,
                  )
                : key;
          }

          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: compact ? 7 : 12,
            children: [
              Flexible(
                child: button(
                  PunkGlyph.trimStart,
                  l10n.setStartHere,
                  onSetStart,
                  label: l10n.setStart,
                ),
              ),
              Flexible(
                child: button(
                  PunkGlyph.trimEnd,
                  l10n.setEndHere,
                  onSetEnd,
                  label: l10n.setEnd,
                ),
              ),
              button(PunkGlyph.reset, l10n.wholeClip, onReset),
            ],
          );
        },
      ),
    );
  }
}
