import 'dart:async';
import 'dart:io';

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../app/ui/video_recycle_drag.dart';
import '../export/encoding_plan.dart';
import '../export/export_details.dart';
import '../export/export_result_sheet.dart';
import '../media/video_engine.dart';
import '../phone_transfer/phone_transfer_error.dart';
import '../phone_transfer/phone_transfer_snapshot.dart' show TransferFailure;
import '../platform/windows/windows_explorer.dart';
import 'gameplay_recording_library.dart';
import 'recording_card_frame.dart';
import 'recording_card_menu.dart';

typedef SendSavedExport = Future<TransferFailure?> Function(
  BuildContext context,
  GameplayRecordingClip clip,
);

/// One finished file. Its export profile and original recording are unknown
/// when the file was found by scanning the export folder.
class ExportRecordingCard extends StatefulWidget {
  const ExportRecordingCard({
    super.key,
    required this.clip,
    required this.cover,
    this.enabled = true,
    this.onPreviewStart,
    this.onRecycle,
    this.destinations = const [],
    this.onMove,
    this.onSendToPhone,
    this.video,
    this.probe,
    this.reveal = WindowsExplorer.revealFile,
  });

  final GameplayRecordingClip clip;
  final Widget cover;
  final bool enabled;
  final VoidCallback? onPreviewStart;
  final Future<void> Function()? onRecycle;
  final Iterable<VideoMoveDestination> destinations;
  final Future<void> Function(VideoMoveDestination)? onMove;
  final SendSavedExport? onSendToPhone;
  final VideoInfo? video;
  final Future<VideoInfo> Function(String path)? probe;
  final Future<void> Function(String path) reveal;

  @override
  State<ExportRecordingCard> createState() => _ExportRecordingCardState();
}

class _ExportRecordingCardState extends State<ExportRecordingCard> {
  bool _sending = false;
  bool _revealing = false;

  AudioFormat? get _audioFormat => AudioFormat.fromPath(widget.clip.path);

  void _preview() {
    if (!widget.enabled || ModalRoute.isCurrentOf(context) == false) return;
    final clip = widget.clip;
    final send = widget.onSendToPhone;
    widget.onPreviewStart?.call();
    unawaited(
      showSavedExportSheet(
        context,
        output: File(clip.path),
        sizeBytes: clip.size,
        sendToPhone: send == null ? null : (sheet, _) => send(sheet, clip),
      ),
    );
  }

  Future<void> _reveal() async {
    if (_revealing) return;
    setState(() => _revealing = true);
    try {
      await widget.reveal(widget.clip.path);
    } catch (error) {
      if (!mounted) return;
      final l10n = context.l10n;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.showInExplorerFailed(localizedFailure(error, l10n)),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _revealing = false);
    }
  }

  Future<void> _send() async {
    if (_sending) return;
    // The row may scroll out of the list while the transfer is starting.
    final origin = Scaffold.of(context).context;
    setState(() => _sending = true);
    try {
      final failure = await widget.onSendToPhone!(origin, widget.clip);
      if (origin.mounted && failure != null) {
        ScaffoldMessenger.of(
          origin,
        ).showSnackBar(SnackBar(content: Text(failure.message(origin.l10n))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = RecordingCardFrame(child: LayoutBuilder(builder: _layout));
    final recycle = widget.onRecycle;
    final video = widget.video;
    return RecordingCardMenu(
      clip: widget.clip,
      onOpen: widget.enabled ? _preview : null,
      probe: video == null ? widget.probe : (_) async => video,
      reveal: widget.reveal,
      onRecycle: recycle,
      child: !widget.enabled || recycle == null
          ? card
          : VideoRecycleSource(
              name: widget.clip.name,
              preview: widget.cover,
              onRecycle: recycle,
              destinations: widget.destinations,
              onMove: widget.onMove,
              child: card,
            ),
    );
  }

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final clip = widget.clip;
    final width = constraints.maxWidth;
    final l10n = context.l10n;
    final preview = widget.enabled ? _preview : null;
    final details = formatExportDetails(
      l10n,
      clip.size,
      widget.video,
      audioFormat: _audioFormat,
    );
    final stamp = clip.modified.toLocal();
    final date = l10n.highlightsRecordedAt(
      MaterialLocalizations.of(context).formatShortDate(stamp),
      TimeOfDay.fromDateTime(stamp).format(context),
    );
    // Only the actions intercept taps above the full-width card surface.
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            container: true,
            button: true,
            enabled: widget.enabled,
            label: '${clip.name}\n$details\n$date',
            hint: _audioFormat == null ? l10n.libraryPreview : l10n.videoOpen,
            onTap: preview,
            child: RecordingCardTapSurface(
              onTap: preview,
              canRecycle: widget.enabled && widget.onRecycle != null,
            ),
          ),
        ),
        if (width < 156)
          Padding(
            padding: const EdgeInsets.all(3),
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: _thumbnail(showTime: false),
                ),
              ),
            ),
          )
        else
          _row(width, details, date),
      ],
    );
  }

  Widget _row(double width, String details, String date) {
    final theme = Theme.of(context);
    final clip = widget.clip;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final narrow = width < 440;
    final wide = width >= 760 && scale <= 1.3;
    final thumbnailWidth = switch (width) {
      < 220 => 60.0,
      < 440 => 84.0,
      _ => wide ? 140.0 : 108.0,
    };
    Text subtitle(String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: theme.textColorSecondary,
        fontSize: narrow ? 11 : 12,
      ),
    );
    final info = IgnorePointer(
      child: ExcludeSemantics(
        child: Row(
          children: [
            SizedBox(
              width: thumbnailWidth,
              height: thumbnailWidth * 9 / 16,
              child: _thumbnail(showTime: scale < 1.5),
            ),
            Gap(narrow ? 8 : 16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    clip.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: narrow ? 13 : 16,
                    ),
                  ),
                  if (!narrow || scale <= 1.35) ...[
                    Gap(narrow ? 2 : 6),
                    subtitle(details),
                  ],
                  if (!narrow || scale <= 1.05) ...[
                    const Gap(2),
                    subtitle(date),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.all(narrow ? 8 : 13),
      child: Flex(
        direction: narrow ? Axis.vertical : Axis.horizontal,
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          narrow ? SizedBox(height: 54, child: info) : Expanded(child: info),
          Gap(narrow ? 6 : 12),
          _actions(wide),
        ],
      ),
    );
  }

  Widget _thumbnail({required bool showTime}) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.cover,
        if (widget.video case final video? when showTime)
          Positioned(
            bottom: 4,
            right: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .8),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                timecode(video.duration, showMilliseconds: false),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _actions(bool wide) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final tooLarge = widget.clip.size > ExportProfile.phone.limitBytes;
    final send = widget.enabled && !_sending && !tooLarge ? _send : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onSendToPhone != null && _audioFormat == null) ...[
          if (wide)
            SizedBox(
              width: 160,
              child: CustomButton(
                text: l10n.sendToPhone,
                style: CustomButtonStyle.primary,
                prefixIcon: PunkGlyph.phone,
                loading: _sending,
                tooltip: tooLarge ? l10n.phoneTooLarge : null,
                onTap: send,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
              ),
            )
          else
            RippleIcon(
              iconWidget: _sending
                  ? const SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  : PunkIcon(
                      PunkGlyph.phone,
                      size: 16,
                      color: theme.positiveColor,
                    ),
              background: theme.positiveSubtle,
              borderRadius: BorderRadius.circular(6),
              size: 16,
              tooltip: l10n.sendToPhone,
              disabledReason: tooLarge ? l10n.phoneTooLarge : null,
              onTap: send,
            ),
          const Gap(8),
        ],
        RippleIcon(
          iconWidget: PunkIcon(
            PunkGlyph.folderOpen,
            size: 16,
            color: theme.textColorSecondary,
          ),
          size: 16,
          tooltip: l10n.showInExplorer,
          onTap: widget.enabled && !_revealing ? _reveal : null,
        ),
      ],
    );
  }
}
