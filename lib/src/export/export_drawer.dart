import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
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

export 'encoding_plan.dart' show ExportProfile;

extension ExportProfilePlanning on ExportProfile {
  ExportPlan? planFor(
    VideoInfo video,
    Duration duration,
    HevcEncoder encoder, {
    VideoCrop? crop,
    bool addedSound = false,
    bool sourceMuted = false,
    AudioFormat audioFormat = AudioFormat.mp3,
  }) => switch (this) {
    ExportProfile.discord => VideoEngine.planExport(
      video,
      duration,
      encoder: encoder,
      crop: crop,
      addedSound: addedSound,
      sourceMuted: sourceMuted,
    ),
    ExportProfile.tiktok => VideoEngine.planTikTokExport(
      video: video,
      duration: duration,
      encoder: encoder,
      crop: crop,
      addedSound: addedSound,
      sourceMuted: sourceMuted,
    ),
    ExportProfile.phone => VideoEngine.planPhoneExport(
      video,
      duration,
      encoder: encoder,
      crop: crop,
      addedSound: addedSound,
      sourceMuted: sourceMuted,
    ),
    ExportProfile.audio => ExportPlan.forAudio(
      format: audioFormat,
      duration: duration,
      hasAudio: (video.hasAudio && !sourceMuted) || addedSound,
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
    this.outputDuration,
    this.outsideCount = 0,
    required this.profile,
    required this.tikTokAvailable,
    this.phoneAvailable = true,
    this.audioAvailable = true,
    required this.onProfileChanged,
    required this.onClose,
    required this.child,
  });

  final VideoInfo video;
  final List<Uint8List?> frames;
  final Duration start;
  final Duration end;
  final Duration? outputDuration;
  final int outsideCount;
  final ExportProfile profile;
  final bool tikTokAvailable;
  final bool phoneAvailable;
  final bool audioAvailable;
  final ValueChanged<ExportProfile>? onProfileChanged;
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
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            ?onClose,
      },
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: context.l10n.exportTitle,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 16, bottom: 14),
          child: PunkSurface(
            depth: PunkDepth.panel,
            radius: 24,
            clipBehavior: Clip.antiAlias,
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _toolbar(context),
                  Expanded(child: LayoutBuilder(builder: _settings)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _settings(BuildContext context, BoxConstraints space) {
    // Reserve space for the two rows of profiles, output and export action.
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final detailed =
        space.maxHeight >= 800 * scale && space.maxWidth >= 340 * scale;
    final padding = detailed
        ? const EdgeInsets.fromLTRB(24, 18, 24, 16)
        : const EdgeInsets.fromLTRB(18, 12, 18, 18);
    return ExportDrawerLayout(
      detailedDuration: detailed ? outputDuration ?? end - start : null,
      child: PunkScrollView(
        fadeExtent: 16,
        child: SingleChildScrollView(
          primary: false,
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: detailed
                  ? (space.maxHeight - padding.vertical).clamp(0, 940)
                  : 0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              spacing: detailed ? 32 : 20,
              children: [
                _profileCard(context, detailed: detailed),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final theme = Theme.of(context);
    return WorkspaceToolbar(
      background: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            PunkIcon(PunkGlyph.download, size: 18, color: theme.accentColor),
            const Gap(8),
            Expanded(
              child: Focus(
                autofocus: true,
                skipTraversal: true,
                child: Semantics(
                  header: true,
                  child: Text(
                    context.l10n.exportTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: constraints.maxWidth < 285 ? 15 : 20,
                      fontWeight: FontWeight.w800,
                      color: theme.textColorPrimary,
                    ),
                  ),
                ),
              ),
            ),
            RippleIcon(
              size: 18,
              padding: 10,
              background: theme.surfacePrimary,
              borderRadius: BorderRadius.circular(20),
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

  Widget _profileCard(BuildContext context, {required bool detailed}) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return ExportCard.flat(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _clipPreview(context, theme, detailed: detailed),
          if (outsideCount > 0) ...[
            const Gap(8),
            Row(
              spacing: 6,
              children: [
                PunkIcon(PunkGlyph.warning, size: 16, color: theme.accentColor),
                Expanded(child: Text(l10n.timelineOutsideCount(outsideCount))),
              ],
            ),
          ],
          PunkDivider(height: detailed ? 54 : 28),
          ExportHeading(l10n.exportProfile),
          Gap(detailed ? 16 : 12),
          LayoutBuilder(builder: _profileToggle),
        ],
      ),
    );
  }

  Widget _clipPreview(
    BuildContext context,
    ThemeData theme, {
    required bool detailed,
  }) {
    final frame = _thumbnail;
    final name = File(video.path).uri.pathSegments.last;
    return Row(
      children: [
        Tooltip(
          message: context.l10n.sourceThumbnail,
          triggerMode: TooltipTriggerMode.manual,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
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
        ),
        const Gap(10),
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
              const Gap(3),
              Text(
                '${timecode(start)} – ${timecode(end)}',
                style: TextStyle(
                  color: theme.textColorSecondary,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (!detailed)
                Text(
                  '${context.l10n.exportEditedDuration} · ${timecode(outputDuration ?? end - start)}',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _profileToggle(BuildContext context, BoxConstraints constraints) {
    final l10n = context.l10n;
    final changeProfile = onProfileChanged;
    // Four profiles share two rows. With three, place icons above the
    // labels to leave enough room for the Discord size limit.
    final profileCount =
        2 + (phoneAvailable ? 1 : 0) + (audioAvailable ? 1 : 0);
    final vertical =
        constraints.maxWidth <
        MediaQuery.textScalerOf(context).scale(profileCount == 3 ? 300 : 280);
    final iconAboveLabel = !vertical;
    return ExportToggle(
      label: l10n.exportProfile,
      axis: vertical ? Axis.vertical : Axis.horizontal,
      columns: profileCount == 4 ? 2 : null,
      options: [
        ExportToggleOption(
          selected: profile == ExportProfile.discord,
          icon: PunkGlyph.chat,
          iconAboveLabel: iconAboveLabel,
          label: l10n.exportDiscord,
          onTap: changeProfile == null
              ? null
              : () => changeProfile(ExportProfile.discord),
        ),
        ExportToggleOption(
          selected: profile == ExportProfile.tiktok,
          icon: PunkGlyph.musicNote,
          iconAboveLabel: iconAboveLabel,
          label: l10n.exportTikTok,
          tooltip: tikTokAvailable ? null : l10n.exportTikTokUnavailable,
          onTap: !tikTokAvailable || changeProfile == null
              ? null
              : () => changeProfile(ExportProfile.tiktok),
        ),
        if (phoneAvailable)
          ExportToggleOption(
            selected: profile == ExportProfile.phone,
            icon: PunkGlyph.phone,
            iconAboveLabel: iconAboveLabel,
            label: l10n.sendToPhone,
            onTap: changeProfile == null
                ? null
                : () => changeProfile(ExportProfile.phone),
          ),
        if (audioAvailable)
          ExportToggleOption(
            selected: profile == ExportProfile.audio,
            icon: PunkGlyph.soundFx,
            iconAboveLabel: iconAboveLabel,
            label: l10n.exportAudioOnly,
            onTap: changeProfile == null
                ? null
                : () => changeProfile(ExportProfile.audio),
          ),
      ],
    );
  }
}
