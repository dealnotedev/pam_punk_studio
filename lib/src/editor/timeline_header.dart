import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'crop_controls.dart';
import 'trim_controls.dart';

class TimelineHeader extends StatelessWidget {
  const TimelineHeader({
    super.key,
    required this.onEdit,
    required this.loading,
    required this.layerCount,
    required this.trimControls,
    this.crop,
    this.position,
  });

  final VoidCallback? onEdit;
  final bool loading;
  final int layerCount;
  final TrimControls trimControls;
  final CropControls? crop;
  final Widget? position;

  @override
  Widget build(BuildContext context) {
    final framing = crop;
    if (framing != null && framing.editing) {
      return SizedBox(height: 40, child: framing);
    }
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final hasLayers = !loading && layerCount > 0;
    final edit = hasLayers
        ? _LayerEditButton(count: layerCount, onEdit: onEdit)
        : CustomButton(
            text: l10n.editVideo,
            prefixIcon: PunkGlyph.edit,
            style: CustomButtonStyle.secondary,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            tooltip: loading ? l10n.captionLoading : null,
            onTap: loading ? null : onEdit,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        final wide = constraints.maxWidth >= (hasLayers ? 740 : 640) * scale;
        final showTitle = framing != null
            ? wide
            : constraints.maxWidth >= (hasLayers ? 600 : 500) * scale;
        final cropButton = framing == null
            ? null
            : SizedBox(
                width: wide
                    ? 148 * scale
                    : constraints.maxWidth >= (hasLayers ? 620 : 524) * scale
                    ? 106 * scale
                    : 36,
                child: framing,
              );
        if (!hasLayers && !showTitle && position == null && scale <= 1.2) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 12,
            children: [
              edit,
              ?cropButton,
              Flexible(child: trimControls),
            ],
          );
        }
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            if (showTitle)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(
                    l10n.clipTimeline,
                    style: TextStyle(
                      color: theme.textColorPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Flexible(child: edit),
                  ?cropButton,
                ],
              )
            else ...[
              edit,
              ?cropButton,
            ],
            ?position,
            trimControls,
          ],
        );
      },
    );
  }
}

class _LayerEditButton extends StatelessWidget {
  const _LayerEditButton({required this.count, required this.onEdit});

  final int count;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final accent = onEdit == null ? theme.textColorDisabled : theme.accentColor;
    final line = Color.lerp(theme.border, accent, 0.35)!;
    return Tooltip(
      message: l10n.editLayersHint,
      child: TextButton(
        onPressed: onEdit,
        style: TextButton.styleFrom(
          foregroundColor: theme.textColorPrimary,
          disabledForegroundColor: theme.textColorDisabled,
          backgroundColor: theme.accentSubtle,
          overlayColor: accent,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          minimumSize: const Size(44, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          textStyle: theme.textTheme.labelLarge?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(10),
              bottomLeft: Radius.circular(10),
            ),
            side: BorderSide(color: line),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            PunkIcon(PunkGlyph.layers, size: 18, color: accent),
            Flexible(
              child: Text(
                l10n.editLayerCount(count),
                style: TextStyle(color: accent, fontWeight: FontWeight.w800),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: SizedBox(
                width: 1,
                height: 20,
                child: ColoredBox(color: line),
              ),
            ),
            Flexible(child: Text(l10n.editVideo)),
            PunkIcon(PunkGlyph.arrowForward, size: 16, color: accent),
          ],
        ),
      ),
    );
  }
}
