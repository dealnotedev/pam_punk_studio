import 'dart:async';

import 'package:gap/gap.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../export/encoding_plan.dart';
import '../media/video_engine.dart';
import '../platform/windows/windows_explorer.dart';
import 'gameplay_recording_library.dart';
import 'recording_card_frame.dart';

/// One finished file. Its export profile and original recording are unknown
/// when the file was found by scanning the export folder.
class ExportRecordingCard extends StatefulWidget {
  const ExportRecordingCard({
    super.key,
    required this.clip,
    required this.cover,
    required this.selected,
    required this.onPreview,
    this.onSendToPhone,
    this.probe,
    this.reveal = WindowsExplorer.revealFile,
  });

  final GameplayRecordingClip clip;
  final Widget cover;
  final bool selected;
  final VoidCallback? onPreview;
  final Future<void> Function(GameplayRecordingClip clip)? onSendToPhone;
  final Future<VideoInfo> Function(String path)? probe;
  final Future<void> Function(String path) reveal;

  @override
  State<ExportRecordingCard> createState() => _ExportRecordingCardState();
}

class _ExportRecordingCardState extends State<ExportRecordingCard> {
  // A long list must not start a wave of FFprobe processes during a scroll.
  static Future<void>? _pending;
  VideoInfo? _video;
  bool _sending = false;
  bool _revealing = false;

  @override
  void initState() {
    super.initState();
    _requestMetadata();
  }

  @override
  void didUpdateWidget(ExportRecordingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clip != widget.clip) _video = null;
    if (oldWidget.clip != widget.clip ||
        oldWidget.probe == null && widget.probe != null) {
      _requestMetadata();
    }
  }

  void _requestMetadata() {
    final clip = widget.clip;
    if (_video != null || widget.probe == null) return;
    final pending = _pending = (_pending ?? Future<void>.value()).then((
      _,
    ) async {
      if (!mounted || widget.clip != clip || _video != null) {
        return;
      }
      try {
        final video = await widget.probe?.call(clip.path);
        if (mounted && widget.clip == clip) setState(() => _video = video);
      } catch (_) {
        // The file may be unavailable. Its name, size and date remain useful.
      }
    });
    unawaited(
      pending.whenComplete(() {
        if (identical(_pending, pending)) _pending = null;
      }),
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
    setState(() => _sending = true);
    try {
      await widget.onSendToPhone?.call(widget.clip);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RecordingCardFrame(
      selected: widget.selected,
      child: LayoutBuilder(builder: _layout),
    );
  }

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final clip = widget.clip;
    final width = constraints.maxWidth;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    if (width < 156) {
      return _previewTarget(
        clip.name,
        Padding(
          padding: const EdgeInsets.all(3),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: _thumbnail(showTime: false),
          ),
        ),
      );
    }
    final narrow = width < 440;
    final wide = width >= 760 && scale <= 1.3;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final video = _video;
    final format = NumberFormat('0.##', l10n.localeName);
    final size = clip.size >= 1000000
        ? '${format.format(clip.size / 1000000)} MB'
        : '${format.format(clip.size / 1000)} kB';
    final details = [
      size,
      if (video?.frameSize case final frame?)
        l10n.sourceFrameSize(frame.width, frame.height),
      if (video?.averageFrameRate case final rate?)
        l10n.sourceFrameRate(format.format(rate)),
    ].join(' · ');
    final stamp = clip.modified.toLocal();
    final date = l10n.highlightsRecordedAt(
      MaterialLocalizations.of(context).formatShortDate(stamp),
      TimeOfDay.fromDateTime(stamp).format(context),
    );
    final thumbnailWidth = narrow
        ? (width < 220 ? 60.0 : 84.0)
        : wide
        ? 140.0
        : 108.0;
    final preview = _previewTarget(
      '${clip.name}\n$details\n$date',
      Row(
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
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textColorSecondary,
                      fontSize: narrow ? 11 : 12,
                    ),
                  ),
                ],
                if (!narrow || scale <= 1.05) ...[
                  const Gap(2),
                  Text(
                    date,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textColorSecondary,
                      fontSize: narrow ? 11 : 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    final actions = _actions(wide);
    return Padding(
      padding: EdgeInsets.all(narrow ? 8 : 13),
      child: narrow
          ? Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(height: 54, child: preview),
                const Gap(6),
                actions,
              ],
            )
          : Row(
              children: [
                Expanded(child: preview),
                const Gap(12),
                actions,
              ],
            ),
    );
  }

  Widget _previewTarget(String label, Widget child) => Semantics(
    button: true,
    selected: widget.selected,
    label: label,
    enabled: widget.onPreview != null,
    child: InkWell(
      onTap: widget.onPreview,
      borderRadius: BorderRadius.circular(5),
      child: ExcludeSemantics(child: child),
    ),
  );

  Widget _thumbnail({required bool showTime}) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.cover,
        if (showTime && _video != null)
          Positioned(
            bottom: 4,
            right: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .8),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Text(
                  timecode(_video!.duration, showMilliseconds: false),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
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
    final canSend = !_sending && !tooLarge && widget.onPreview != null;
    final send = canSend ? _send : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (wide)
          CustomButton(
            text: l10n.libraryPreview,
            style: CustomButtonStyle.secondary,
            prefixIcon: PunkGlyph.play,
            onTap: widget.onPreview,
          )
        else
          RippleIcon(
            iconWidget: PunkIcon(
              PunkGlyph.play,
              size: 16,
              color: theme.accentColor,
            ),
            size: 16,
            tooltip: l10n.libraryPreview,
            onTap: widget.onPreview,
          ),
        if (widget.onSendToPhone != null) ...[
          const Gap(8),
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
        ],
        const Gap(8),
        RippleIcon(
          iconWidget: PunkIcon(
            PunkGlyph.folderOpen,
            size: 16,
            color: theme.textColorSecondary,
          ),
          size: 16,
          tooltip: l10n.showInExplorer,
          onTap: !_revealing && widget.onPreview != null ? _reveal : null,
        ),
      ],
    );
  }
}
