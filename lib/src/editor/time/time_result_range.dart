import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/timecode.dart';

/// Exact ruler positions. A movable pause edits the start in this same row.
class TimeResultRange extends StatelessWidget {
  const TimeResultRange({
    super.key,
    required this.start,
    required this.end,
    this.startField,
  });

  final Duration start, end;
  final Widget? startField;

  Future<void> _copy(BuildContext context, String value) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: value));
      message = l10n.timeCopied(value);
    } on PlatformException {
      message = l10n.timeCopyFailed;
    }
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 1)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    Widget edge(bool first) {
      final value = editableTimecode(first ? start : end);
      final field = first ? startField : null;
      return Row(
        children: [
          Expanded(
            child:
                field ??
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      first ? l10n.timeResultStart : l10n.timeResultEnd,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.textColorSecondary,
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        value,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: theme.accentColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
          ),
          RippleIcon(
            tooltip: first ? l10n.timeCopyResultStart : l10n.timeCopyResultEnd,
            iconWidget: PunkIcon(
              PunkGlyph.copy,
              color: theme.accentColor,
              size: 15,
            ),
            size: 15,
            padding: 6,
            onTap: () => _copy(context, value),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        final min = end.inHours > 0 ? 158 : 130;
        final half = (width - 8) / 2;
        final stack = half < min * scale;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final first in [true, false])
              SizedBox(width: stack ? width : half, child: edge(first)),
          ],
        );
      },
    );
  }
}
