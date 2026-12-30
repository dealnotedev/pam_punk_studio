import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';

/// Controls the recording in the project mix, independently of monitor volume.
class SourceAudioButton extends StatelessWidget {
  const SourceAudioButton({
    super.key,
    required this.muted,
    required this.onChanged,
  });

  static const width = 38.0;
  final bool muted;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final label = muted ? l10n.unmuteOriginalAudio : l10n.muteOriginalAudio;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: Semantics(
        button: true,
        enabled: onChanged != null,
        toggled: muted,
        child: Tooltip(
          message: label,
          child: PunkAction(
            depth: PunkDepth.flat,
            radius: 11,
            selected: muted,
            onTap: onChanged == null ? null : () => onChanged!(!muted),
            child: SizedBox.square(
              dimension: width,
              child: Center(
                child: PunkIcon(
                  muted ? PunkGlyph.volumeOff : PunkGlyph.volumeOn,
                  size: 20,
                  color: onChanged == null
                      ? theme.textColorDisabled
                      : muted
                      ? theme.accentColor
                      : theme.textColorSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
