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
    this.outsideCount = 0,
    required this.trimControls,
    this.crop,
    this.position,
    this.recovery = false,
  });

  final VoidCallback? onEdit;
  final bool loading;
  final int layerCount;
  final int outsideCount;
  final TrimControls trimControls;
  final CropControls? crop;
  final Widget? position;
  final bool recovery;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final hasLayers = !loading && layerCount > 0;
    final edit = hasLayers
        ? _LayerEditButton(
            count: layerCount,
            outsideCount: outsideCount,
            onEdit: onEdit,
          )
        : CustomButton(
            text: recovery ? l10n.projectRecovery : l10n.editVideo,
            prefixIcon: recovery ? PunkGlyph.warning : PunkGlyph.edit,
            style: CustomButtonStyle.secondary,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            tooltip: loading ? l10n.captionLoading : null,
            onTap: loading ? null : onEdit,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        final room =
            constraints.maxWidth - (crop == null ? 0 : CropControls.width + 10);
        final showTitle = room >= (hasLayers ? 590 : 500) * scale;
        final heading = Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (showTitle)
              Text(
                l10n.clipTimeline,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            Flexible(child: edit),
          ],
        );
        final wrap = position != null || room < (hasLayers ? 380 : 290) * scale;
        final compact = !wrap && room < (hasLayers ? 530 : 440) * scale;
        final actions = Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            ?crop,
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: compact ? 128 : 305 * scale,
                ),
                child: trimControls,
              ),
            ),
          ],
        );
        if (wrap) {
          return Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [heading, ?position, actions],
          );
        }
        return Row(
          spacing: 12,
          children: [
            Expanded(child: heading),
            actions,
          ],
        );
      },
    );
  }
}

class _LayerEditButton extends StatelessWidget {
  const _LayerEditButton({
    required this.count,
    required this.outsideCount,
    required this.onEdit,
  });

  final int count;
  final int outsideCount;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final accent = onEdit == null ? theme.textColorDisabled : theme.accentColor;
    final line = Color.lerp(theme.border, accent, 0.35)!;
    return Tooltip(
      message: outsideCount == 0
          ? l10n.editLayersHint
          : '${l10n.timelineOutsideCount(outsideCount)}. ${l10n.editLayersHint}',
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
            PunkIcon(
              outsideCount > 0 ? PunkGlyph.warning : PunkGlyph.layers,
              size: 18,
              color: accent,
            ),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.editLayerCount(count),
                    style: TextStyle(
                      color: accent,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (outsideCount > 0)
                    Text(
                      l10n.timelineOutsideCount(outsideCount),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                ],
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
