import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import 'crop_controls.dart';
import 'source_audio_button.dart';
import 'trim_controls.dart';

// Larger labels need room, but smaller text never shrinks the icon keys.
double _textScale(BuildContext context) =>
    math.max(1.0, MediaQuery.textScalerOf(context).scale(13) / 13);

/// Recording audio, framing and trim actions shared by the player and header.
class TimelineTools extends StatelessWidget {
  const TimelineTools({
    super.key,
    required this.trimControls,
    this.sourceAudio,
    this.crop,
    this.compact = false,
  });

  final TrimControls trimControls;
  final SourceAudioButton? sourceAudio;
  final CropControls? crop;
  final bool compact;

  static const _gap = 10.0;
  static const _compactTrim = 128.0;

  /// Space for every action on one line, with icon-only trim keys.
  static const minimumWidth =
      SourceAudioButton.width + CropControls.width + 2 * _gap + _compactTrim;

  static double _fixedWidth(
    SourceAudioButton? sourceAudio,
    CropControls? crop,
  ) =>
      (sourceAudio == null ? 0.0 : SourceAudioButton.width + _gap) +
      (crop == null ? 0.0 : CropControls.width + _gap);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = _textScale(context);
      final room = constraints.maxWidth - _fixedWidth(sourceAudio, crop);
      // TrimControls shares the remaining width equally between its labels.
      // Its icons, gaps and padding use 154 px. Allow 58 px for "Set start".
      final iconsOnly = compact || room < 154 + 2 * 58 * scale;
      return Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: _gap,
        runSpacing: 6,
        children: [
          ?sourceAudio,
          ?crop,
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: iconsOnly ? _compactTrim : math.min(room, 305 * scale),
            ),
            child: trimControls,
          ),
        ],
      );
    },
  );
}

class TimelineHeader extends StatelessWidget {
  const TimelineHeader({
    super.key,
    required this.onEdit,
    required this.loading,
    required this.layerCount,
    this.outsideCount = 0,
    required this.trimControls,
    this.sourceAudio,
    this.crop,
    this.position,
    this.loadFailed = false,
    this.showEdit = true,
  });

  final VoidCallback? onEdit;
  final bool loading;
  final int layerCount;
  final int outsideCount;
  final TrimControls trimControls;
  final SourceAudioButton? sourceAudio;
  final CropControls? crop;
  final Widget? position;
  final bool loadFailed;

  /// The wide clip view places the same action beside the recording title.
  final bool showEdit;

  TimelineTools tools({bool compact = false}) => TimelineTools(
    trimControls: trimControls,
    sourceAudio: sourceAudio,
    crop: crop,
    compact: compact,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final hasLayers = showEdit && !loading && layerCount > 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = _textScale(context);
        final room =
            constraints.maxWidth - TimelineTools._fixedWidth(sourceAudio, crop);
        final showTitle = !showEdit || room >= (hasLayers ? 590 : 500) * scale;
        final heading = Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (showTitle)
              Text(
                l10n.clipTimeline,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontSize: showEdit ? 15 : 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (showEdit)
              Flexible(
                child: EditVideoButton(
                  layerCount: layerCount,
                  outsideCount: outsideCount,
                  loading: loading,
                  loadFailed: loadFailed,
                  onEdit: onEdit,
                ),
              ),
          ],
        );
        final wrap = position != null || room < (hasLayers ? 380 : 290) * scale;
        final compact = !wrap && room < (hasLayers ? 530 : 440) * scale;
        final actions = tools(compact: compact);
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

class EditVideoButton extends StatelessWidget {
  const EditVideoButton({
    super.key,
    required this.layerCount,
    required this.outsideCount,
    required this.onEdit,
    required this.loading,
    required this.loadFailed,
  });

  final int layerCount;
  final int outsideCount;
  final VoidCallback? onEdit;
  final bool loading;
  final bool loadFailed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final count = loading ? 0 : layerCount;
    final action = loading ? null : onEdit;
    if (loadFailed && count == 0) {
      return CustomButton(
        text: l10n.projectLoadError,
        prefixIcon: PunkGlyph.warning,
        style: CustomButtonStyle.secondary,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: action,
      );
    }
    final accent = action == null ? theme.textColorDisabled : theme.accentColor;
    final style = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: accent,
    );
    final button = Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: PunkAction(
        onTap: action,
        radius: 13,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              PunkIcon(
                count > 0 && outsideCount > 0
                    ? PunkGlyph.warning
                    : PunkGlyph.layers,
                size: 19,
                color: accent,
              ),
              if (count > 0)
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.editLayerCount(count), style: style),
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
              Flexible(child: Text(l10n.editVideo, style: style)),
            ],
          ),
        ),
      ),
    );
    if (loading) return Tooltip(message: l10n.captionLoading, child: button);
    if (count == 0) return button;
    return Tooltip(
      message: outsideCount == 0
          ? l10n.editLayersHint
          : '${l10n.timelineOutsideCount(outsideCount)}. ${l10n.editLayersHint}',
      child: button,
    );
  }
}
