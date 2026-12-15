import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../export/encoding_plan.dart';

/// Both timelines edit the same crop. Only the overlay needs to rebuild
/// on every pixel of a drag. The rest of the editor follows mode changes.
class CropController extends ChangeNotifier {
  VideoCrop? _applied;
  final _draft = ValueNotifier<VideoCrop?>(null);

  VideoCrop? get applied => _applied;
  ValueListenable<VideoCrop?> get draft => _draft;
  bool get editing => _draft.value != null;

  void select(VideoCrop? format) {
    final current = _draft.value ?? applied;
    if (format == null) {
      _applied = null;
      _draft.value = null;
    } else {
      _draft.value = current?.positioned(.5, .5) == format ? current : format;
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

enum _Format {
  original(null, PunkGlyph.frameOriginal),
  square(VideoCrop.square, PunkGlyph.frameSquare),
  wide(VideoCrop.wide, PunkGlyph.frameWide),
  vertical(VideoCrop.vertical, PunkGlyph.frameVertical);

  const _Format(this.crop, this.icon);
  final VideoCrop? crop;
  final PunkGlyph icon;
}

class CropControls extends StatelessWidget {
  const CropControls({
    super.key,
    required this.controller,
    required this.enabled,
    this.source,
  });

  final CropController controller;
  final bool enabled;
  final ({int width, int height})? source;

  bool get editing => controller.editing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final theme = Theme.of(context);
      final l10n = context.l10n;
      final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
      final width = box.maxWidth;
      final adjust =
          !editing && controller.applied != null && width >= 138 * scale;
      final menuWidth = editing
          ? (width * .38).clamp(64.0, 148 * scale)
          : adjust
          ? width - 38
          : width;
      final small = menuWidth < 96 * scale;
      final current = controller.draft.value ?? controller.applied;
      final format = current?.positioned(.5, .5);
      final menu = PunkMenu<_Format>.choice(
        title: l10n.cropTitle,
        tooltip: l10n.cropTitle,
        value: _Format.values.firstWhere((item) => item.crop == format),
        items: [
          for (final item in _Format.values)
            PunkMenuItem(
              value: item,
              label: item.crop?.aspectRatioLabel ?? l10n.cropOriginal,
              icon: item.icon,
              enabled:
                  source == null || item.crop?.sourceSize(source!).width != 0,
            ),
        ],
        onSelected: enabled ? (item) => controller.select(item.crop) : null,
        triggerColor: current == null
            ? theme.surfaceTertiary
            : theme.accentSubtle,
        triggerShape: BeveledRectangleBorder(
          side: BorderSide(
            color: current == null ? theme.border : theme.accentColor,
          ),
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(7),
            bottomLeft: Radius.circular(7),
          ),
        ),
        triggerBuilder: (_, selected, open, _) {
          final color = !enabled
              ? theme.textColorDisabled
              : current != null || open
              ? theme.accentColor
              : theme.textColorPrimary;
          return SizedBox(
            height: 34,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                PunkIcon(
                  selected!.icon!,
                  size: 18,
                  color: color,
                  semanticLabel: small ? selected.label : null,
                ),
                if (!small) ...[
                  if (menuWidth >= 138 * scale)
                    Text(
                      l10n.cropLabel,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.textColorSecondary,
                      ),
                    ),
                  Flexible(
                    child: Text(
                      selected.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                  ),
                  RotatedBox(
                    quarterTurns: open ? 2 : 0,
                    child: PunkIcon(
                      PunkGlyph.chevronDown,
                      size: 14,
                      color: color,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
      if (adjust) {
        return Row(
          spacing: 4,
          children: [
            Expanded(child: menu),
            RippleIcon(
              tooltip: l10n.cropAdjust,
              iconWidget: PunkIcon(
                PunkGlyph.edit,
                size: 16,
                color: theme.accentColor,
              ),
              size: 16,
              padding: 9,
              background: theme.accentSubtle,
              borderRadius: BorderRadius.circular(6),
              onTap: enabled ? () => controller.select(format) : null,
            ),
          ],
        );
      }
      if (!editing) return menu;
      final tight = width < 445 * scale;
      return Row(
        spacing: 8,
        children: [
          SizedBox(width: menuWidth, child: menu),
          Expanded(
            child: width < 730 * scale
                ? const SizedBox.shrink()
                : Text(
                    l10n.cropHint,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textColorSecondary,
                    ),
                  ),
          ),
          CustomButton(
            text: tight ? '' : l10n.cropCenter,
            tooltip: l10n.cropCenter,
            prefixIcon: PunkGlyph.crosshair,
            style: CustomButtonStyle.secondary,
            onTap: enabled ? controller.center : null,
          ),
          RippleIcon(
            tooltip: l10n.cropCancel,
            iconWidget: const PunkIcon(PunkGlyph.close, size: 16),
            size: 16,
            padding: 8,
            onTap: enabled ? controller.cancel : null,
          ),
          SizedBox(
            width: width < 340 * scale ? 42 : 98 * scale,
            child: CustomButton(
              text: width < 340 * scale ? '' : l10n.cropApply,
              tooltip: l10n.cropApplyHint,
              prefixIcon: PunkGlyph.check,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              style: CustomButtonStyle.primary,
              onTap: enabled ? controller.apply : null,
            ),
          ),
        ],
      );
    },
  );
}
