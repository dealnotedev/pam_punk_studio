import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../video_clock.dart';

/// Where a time edit sits in the video, on the same clock as the ruler.
/// [startField] edits the start in this row.
class TimeResultRange extends StatelessWidget {
  const TimeResultRange({
    super.key,
    required this.start,
    required this.end,
    required this.clock,
    this.startField,
  });

  /// Timeline positions, shown on [clock].
  final Duration start, end;
  final VideoClock clock;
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
      // Show milliseconds. Copy the exact time, so a pasted value lines up.
      final position = first ? start : end;
      final exact = clock.formatExact(position);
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
                        clock.format(position),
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
            onTap: () => _copy(context, exact),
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

/// The exact recording frames a time edit uses, collapsed by default. Most
/// creators place an edit on the video timeline and never need them.
class TimeRecordingFrames extends StatefulWidget {
  const TimeRecordingFrames({super.key, required this.child});

  final Widget child;

  @override
  State<TimeRecordingFrames> createState() => _TimeRecordingFramesState();
}

class _TimeRecordingFramesState extends State<TimeRecordingFrames> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      spacing: 8,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Semantics(
            expanded: _open,
            child: CustomButton(
              style: CustomButtonStyle.secondary,
              prefixIcon: _open
                  ? PunkGlyph.chevronDown
                  : PunkGlyph.chevronRight,
              text: context.l10n.timeRecordingFrames,
              onTap: () => setState(() => _open = !_open),
            ),
          ),
        ),
        if (_open) widget.child,
      ],
    );
  }
}
