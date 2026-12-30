import 'dart:io';

import 'package:gap/gap.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart' show PunkProgressBar;

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/punk_dialog.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../export/encoding_plan.dart' show AudioFormat;
import '../media/video_engine.dart';
import 'gameplay_recording_library.dart';

Future<VideoInfo> _probe(String path) async =>
    (await VideoEngine.discover()).probe(path);

Future<void> showRecordingProperties(
  BuildContext context,
  GameplayRecordingClip clip, {
  Future<VideoInfo> Function(String path)? probe,
}) {
  final audio = AudioFormat.fromPath(clip.path);
  // Start once when the dialog builds, even if the window is resized.
  late final metadata = Future.sync(() => (probe ?? _probe)(clip.path));
  return showDialog<void>(
    context: context,
    builder: (context) => PunkDialog(
      title: context.l10n.videoProperties,
      actions: [
        CustomButton(
          text: context.l10n.windowClose,
          style: CustomButtonStyle.primary,
          onTap: () => Navigator.pop(context),
        ),
      ],
      child: FutureBuilder<VideoInfo>(
        future: audio == null ? metadata : null,
        builder: (context, snapshot) =>
            _properties(context, clip, snapshot, audio),
      ),
    ),
  );
}

Widget _properties(
  BuildContext context,
  GameplayRecordingClip clip,
  AsyncSnapshot<VideoInfo> snapshot,
  AudioFormat? audio,
) {
  final theme = Theme.of(context);
  final l10n = context.l10n;
  final format = NumberFormat('0.##', l10n.localeName);
  final video = snapshot.data;
  final frame = video?.frameSize;
  final rate = video?.averageFrameRate;
  final seconds =
      (video?.duration.inMicroseconds ?? 0) / Duration.microsecondsPerSecond;
  final loading = snapshot.connectionState != ConnectionState.done;
  final size = switch (clip.size) {
    >= 1000000000 => '${format.format(clip.size / 1000000000)} GB',
    >= 1000000 => '${format.format(clip.size / 1000000)} MB',
    _ => '${format.format(clip.size / 1000)} kB',
  };

  Widget row(String label, String? value) => MergeSemantics(
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13, color: theme.textColorSecondary),
          ),
        ),
        const Gap(12),
        Expanded(
          child: Text(
            value ?? (loading ? '…' : l10n.videoPropertiesUnavailable),
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: value == null
                  ? theme.textColorSecondary
                  : theme.textColorPrimary,
            ),
          ),
        ),
      ],
    ),
  );

  String bitrate(num bitsPerSecond) => bitsPerSecond >= 1000000
      ? '${format.format(bitsPerSecond / 1000000)} Mb/s'
      : '${format.format(bitsPerSecond / 1000)} kb/s';

  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PunkDialogItem(
        icon: audio == null ? PunkGlyph.movie : PunkGlyph.musicNote,
        label: clip.name,
        subtitle: File(clip.path).parent.path,
      ),
      const Gap(16),
      row(l10n.videoFileSize, size),
      const Gap(10),
      if (audio != null)
        row(l10n.exportAudioFormat, audio.name.toUpperCase())
      else if (snapshot.error case final error?)
        Text(
          error is VideoFailure
              ? localizedFailure(error, l10n)
              : l10n.errorReadVideo,
          style: TextStyle(fontSize: 14, color: theme.colorScheme.error),
        )
      else ...[
        row(
          l10n.effectDuration,
          video == null ? null : timecode(video.duration),
        ),
        const Gap(10),
        if (loading) const PunkProgressBar() else const PunkDivider(height: 9),
        const Gap(10),
        row(
          l10n.videoResolution,
          frame == null
              ? null
              : l10n.sourceFrameSize(frame.width, frame.height),
        ),
        const Gap(10),
        row(
          l10n.videoFrameRate,
          rate == null ? null : l10n.sourceFrameRate(format.format(rate)),
        ),
        const Gap(10),
        row(l10n.videoCodec, switch (video?.videoCodec) {
          'h264' => 'H.264 (AVC)',
          'hevc' => 'H.265 (HEVC)',
          final codec => codec?.toUpperCase(),
        }),
        const Gap(10),
        if (video?.sourceVideoBitRate case final bits?)
          row(l10n.videoBitrate, bitrate(bits))
        else if (seconds > 0)
          // The file-based estimate includes audio and container overhead.
          row(l10n.videoOverallBitrate, '≈ ${bitrate(clip.size * 8 / seconds)}')
        else
          row(l10n.videoBitrate, null),
      ],
    ],
  );
}
