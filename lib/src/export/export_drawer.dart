import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../app/ui/workspace_toolbar.dart';
import '../media/video_engine.dart';
import 'encoding_plan.dart';
import 'export_card.dart';
import 'export_toggle.dart';

enum ExportProfile {
  discord,
  tiktok;

  ExportPlan? planFor(
    VideoInfo video,
    Duration duration,
    HevcEncoder encoder, {
    TikTokCrop? crop,
    bool addedSound = false,
  }) => switch (this) {
    discord => VideoEngine.planExport(
      video,
      duration,
      encoder: encoder,
      addedSound: addedSound,
    ),
    tiktok => VideoEngine.planTikTokExport(
      video: video,
      duration: duration,
      encoder: encoder,
      crop: crop,
      addedSound: addedSound,
    ),
  };
}

class ExportButton extends StatelessWidget {
  const ExportButton({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    },
    child: SizedBox(
      width: MediaQuery.textScalerOf(context).scale(112).clamp(112, 180),
      child: CustomButton(
        text: context.l10n.exportTitle,
        prefixIcon: PunkGlyph.arrowForward,
        style: CustomButtonStyle.primary,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: onTap,
      ),
    ),
  );
}

class ExportDrawer extends StatelessWidget {
  const ExportDrawer({
    super.key,
    required this.video,
    required this.frames,
    required this.start,
    required this.end,
    required this.profile,
    required this.tikTokAvailable,
    required this.onProfileChanged,
    this.tikTokCrop,
    this.onTikTokCropChanged,
    required this.onClose,
    required this.child,
  });

  final VideoInfo video;
  final List<Uint8List?> frames;
  final Duration start;
  final Duration end;
  final ExportProfile profile;
  final bool tikTokAvailable;
  final ValueChanged<ExportProfile>? onProfileChanged;

  /// A null crop keeps the original aspect ratio.
  final TikTokCrop? tikTokCrop;
  final ValueChanged<TikTokCrop?>? onTikTokCropChanged;
  final VoidCallback? onClose;
  final Widget child;

  Uint8List? get _thumbnail {
    if (frames.isEmpty || video.duration <= Duration.zero) return null;
    final index =
        start.inMicroseconds * frames.length ~/ video.duration.inMicroseconds;
    return frames[index.clamp(0, frames.length - 1)];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.surfacePrimary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _toolbar(context),
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _profileCard(context),
                    const SizedBox(height: 12),
                    child,
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final theme = Theme.of(context);
    return WorkspaceToolbar(
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            PunkIcon(
              PunkGlyph.download,
              size: 18,
              color: theme.colorScheme.secondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  context.l10n.exportTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: constraints.maxWidth < 330 ? 15 : 20,
                    fontWeight: FontWeight.w800,
                    color: theme.textColorPrimary,
                  ),
                ),
              ),
            ),
            RippleIcon(
              size: 18,
              padding: 10,
              background: theme.surfaceTertiary,
              borderRadius: BorderRadius.circular(6),
              iconWidget: PunkIcon(
                PunkGlyph.close,
                size: 18,
                semanticLabel: MaterialLocalizations.of(context)
                    .closeButtonLabel,
              ),
              onTap: onClose,
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileCard(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return ExportCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _clipPreview(theme),
          const Divider(height: 24),
          Text(l10n.exportProfile, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          _profileToggle(context),
          if (tikTokAvailable && profile == ExportProfile.tiktok) ...[
            const SizedBox(height: 12),
            Text(l10n.exportVideoFormat, style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            _formatToggle(context),
          ],
        ],
      ),
    );
  }

  Widget _clipPreview(ThemeData theme) {
    final frame = _thumbnail;
    final name = File(video.path).uri.pathSegments.last;
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            width: 80,
            height: 45,
            child: ColoredBox(
              color: theme.inputBackground,
              child: frame == null
                  ? const Center(child: PunkIcon(PunkGlyph.videoCamera))
                  : Image.memory(
                      frame,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 3),
              Text(
                '${timecode(start)} – ${timecode(end)}',
                style: TextStyle(
                  color: theme.textColorSecondary,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _profileToggle(BuildContext context) {
    final l10n = context.l10n;
    final changeProfile = onProfileChanged;
    return ExportToggle(
      label: l10n.exportProfile,
      options: [
        ExportToggleOption(
          selected: profile == ExportProfile.discord,
          icon: PunkGlyph.chat,
          label: l10n.exportDiscord,
          onTap: changeProfile == null
              ? null
              : () => changeProfile(ExportProfile.discord),
        ),
        ExportToggleOption(
          selected: profile == ExportProfile.tiktok,
          icon: PunkGlyph.musicNote,
          label: l10n.exportTikTok,
          tooltip: tikTokAvailable ? null : l10n.exportTikTokUnavailable,
          onTap: !tikTokAvailable || changeProfile == null
              ? null
              : () => changeProfile(ExportProfile.tiktok),
        ),
      ],
    );
  }

  Widget _formatToggle(BuildContext context) {
    final l10n = context.l10n;
    final changeCrop = onTikTokCropChanged;
    const options = [
      (null, PunkGlyph.frameOriginal),
      (TikTokCrop.square, PunkGlyph.frameSquare),
      (TikTokCrop.vertical, PunkGlyph.frameVertical),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = MediaQuery.textScalerOf(context).scale(82);
        final stacked = constraints.maxWidth < options.length * minWidth;
        return ExportToggle(
          label: l10n.exportVideoFormat,
          axis: stacked ? Axis.vertical : Axis.horizontal,
          options: [
            for (final (crop, icon) in options)
              ExportToggleOption(
                selected: tikTokCrop == crop,
                dense: !stacked,
                icon: icon,
                label: crop?.aspectRatioLabel ?? l10n.exportOriginal,
                onTap: changeCrop == null ? null : () => changeCrop(crop),
              ),
          ],
        );
      },
    );
  }
}
