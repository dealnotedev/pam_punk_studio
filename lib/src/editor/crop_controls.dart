import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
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

  void center() => _draft.value = _draft.value?.positioned(.5, .5);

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

/// Only visible over the preview while moving an existing crop.
class CropAdjustmentActions extends StatelessWidget {
  const CropAdjustmentActions({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final CropController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Align(
      alignment: AlignmentDirectional.topEnd,
      heightFactor: 1,
      child: Material(
        color: theme.surfacePrimary,
        elevation: 4,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: theme.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text(
                  l10n.cropMoveHint,
                  style: TextStyle(color: theme.textColorPrimary, fontSize: 12),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  RippleIcon(
                    tooltip: l10n.cropCenter,
                    iconWidget: const PunkIcon(PunkGlyph.centerFrame, size: 16),
                    size: 16,
                    onTap: enabled ? controller.center : null,
                  ),
                  RippleIcon(
                    tooltip: l10n.cropCancel,
                    iconWidget: const PunkIcon(PunkGlyph.close, size: 16),
                    size: 16,
                    onTap: enabled ? controller.cancel : null,
                  ),
                  RippleIcon(
                    tooltip: l10n.cropApplyHint,
                    iconWidget: PunkIcon(
                      PunkGlyph.check,
                      size: 16,
                      color: theme.buttonTextColorPrimary,
                    ),
                    size: 16,
                    background: theme.buttonColorPrimary,
                    borderRadius: BorderRadius.circular(5),
                    onTap: enabled ? controller.apply : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
