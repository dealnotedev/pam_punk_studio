import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/ripple_icon.dart';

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
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      toggled: muted,
      child: RippleIcon(
        tooltip: muted ? l10n.unmuteOriginalAudio : l10n.muteOriginalAudio,
        size: 20,
        padding: (width - 20) / 2,
        borderRadius: BorderRadius.circular(7),
        background: muted
            ? colors.secondary
            : colors.secondary.withValues(alpha: .10),
        iconWidget: PunkIcon(
          muted ? PunkGlyph.volumeOff : PunkGlyph.volumeOn,
          size: 20,
          color: muted ? colors.onSecondary : colors.secondary,
        ),
        onTap: onChanged == null ? null : () => onChanged!(!muted),
      ),
    );
  }
}
