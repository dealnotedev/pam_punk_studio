import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/timecode.dart';
import 'caption.dart';
import 'caption_controller.dart';

/// The compositing order applies only to text and sticker layers.
Map<int, int> layerStackOrder(List<Caption> layers) {
  final order = <int, int>{};
  for (final layer in layers) {
    if (layer.isForeground) order[layer.id] = order.length + 1;
  }
  return order;
}

String timeConflictLabel(
  BuildContext context,
  CaptionController controller,
  Caption other,
) {
  final bar = controller.timelineSpan(other);
  return context.l10n.timeConflictRange(
    editableTimecode(bar.start),
    editableTimecode(bar.end),
  );
}

PunkGlyph layerGlyph(Caption layer) {
  if (layer.isTime) return PunkGlyph.speedTime;
  if (layer.isSound) return PunkGlyph.soundFx;
  if (layer.isEffect) return PunkGlyph.effects;
  if (layer.isSticker) return PunkGlyph.sticker;
  return PunkGlyph.text;
}

String layerName(BuildContext context, Caption layer) {
  final text =
      layer.timing?.kind.label ??
      layer.effect?.label ??
      layer.text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return context.l10n.captionUntitled;
  return text.characters.length <= 34 ? text : '${text.characters.take(33)}…';
}
