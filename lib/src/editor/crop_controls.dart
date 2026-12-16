import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../export/encoding_plan.dart';
import '../export/export_toggle.dart';

/// Format changes apply immediately. Only repositioning has a draft, so
/// dragging updates the overlay without rebuilding the timeline or player.
class CropController extends ChangeNotifier {
  VideoCrop? _applied;
  final _draft = ValueNotifier<VideoCrop?>(null);

  VideoCrop? get applied => _applied;
  ValueListenable<VideoCrop?> get draft => _draft;
  bool get editing => _draft.value != null;

  /// Restoring history must never toggle repositioning on a centered crop.
  void restore(VideoCrop? crop) {
    if (crop == _applied && !editing) return;
    _draft.value = null;
    _applied = crop;
    notifyListeners();
  }

  void select(VideoCrop? format) {
    if (format != null && format == applied?.positioned(.5, .5)) {
      if (editing) {
        apply();
        return;
      }
      _draft.value = applied;
    } else {
      if (format == applied && !editing) return;
      _draft.value = null;
      _applied = format;
    }
    notifyListeners();
  }

  void move(VideoCrop crop) {
    if (editing) _draft.value = crop;
  }

  void apply() {
    if (!editing) return;
    _applied = _draft.value;
    cancel();
  }

  void cancel() {
    if (!editing) return;
    _draft.value = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }
}

class CropControls extends StatelessWidget {
  const CropControls({
    super.key,
    required this.controller,
    required this.enabled,
    this.source,
  });

  static const double width = 154;
  final CropController controller;
  final bool enabled;
  final ({int width, int height})? source;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final format = controller.applied?.positioned(.5, .5);
    ExportToggleOption option(VideoCrop? crop, PunkGlyph icon, String label) {
      final selected = crop == format;
      final supported = source == null || crop?.sourceSize(source!).width != 0;
      final hint = controller.editing ? l10n.cropApplyHint : l10n.cropAdjust;
      return ExportToggleOption(
        compact: true,
        icon: icon,
        label: label,
        selected: selected,
        tooltip: enabled && selected && crop != null ? '$label\n$hint' : label,
        onTap: enabled && supported ? () => controller.select(crop) : null,
      );
    }

    return SizedBox(
      width: width,
      height: 38,
      child: ExportToggle(
        label: l10n.cropTitle,
        options: [
          option(null, PunkGlyph.frameOriginal, l10n.cropOriginal),
          option(VideoCrop.square, PunkGlyph.frameSquare, l10n.cropSquare),
          option(VideoCrop.wide, PunkGlyph.frameWide, l10n.cropLandscape),
          option(
            VideoCrop.vertical,
            PunkGlyph.frameVertical,
            l10n.cropPortrait,
          ),
        ],
      ),
    );
  }
}
