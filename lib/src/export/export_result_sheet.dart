import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../editor/source_player.dart';
import '../media/video_engine.dart'
    show EncodeStage, VideoFailure, VideoEncodingFailure, VideoInfo;
import '../phone_transfer/phone_transfer_error.dart';
import '../phone_transfer/phone_transfer_snapshot.dart' show TransferFailure;
import '../platform/windows/windows_explorer.dart';
import 'encoding_effect.dart';
import 'encoding_plan.dart';
import 'export_details.dart';
import 'export_media_frame.dart';
import 'export_plan_summary.dart';
import 'export_preview.dart';
import 'export_session.dart';

typedef PostBuilder = Widget Function(File output, VoidCallback close);
typedef SendToPhone = Future<TransferFailure?> Function(
  BuildContext context,
  File output,
);

Future<bool?> showExportSheet(
  BuildContext context, {
  required ExportSession session,
  PostBuilder? postBuilder,
  SendToPhone? sendToPhone,
}) {
  assert(session.plan.isTikTok == (postBuilder != null));
  return _showExportDialog(
    context,
    _ExportSheet(
      session: session,
      postBuilder: postBuilder,
      sendToPhone: session.plan.canSendToPhone ? sendToPhone : null,
    ),
  );
}

/// A saved file has no encoding session or reliable record of its export plan.
Future<void> showSavedExportSheet(
  BuildContext context, {
  required File output,
  required int sizeBytes,
  SendToPhone? sendToPhone,
}) async {
  final audioFormat = AudioFormat.fromPath(output.path);
  await _showExportDialog(
    context,
    _ExportSheet.saved(
      file: (output: output, sizeBytes: sizeBytes, audioFormat: audioFormat),
      sendToPhone: audioFormat == null && sizeBytes <= phoneMaxBytes
          ? sendToPhone
          : null,
    ),
  );
}

Future<bool?> _showExportDialog(BuildContext context, _ExportSheet sheet) {
  // The default dialog fade drops the sliders' semantics on its first frame
  // while their overlays are already in the Windows accessibility tree.
  final skipFade =
      MediaQuery.disableAnimationsOf(context) ||
      WidgetsBinding.instance.semanticsEnabled;
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: false,
    animationStyle: skipFade ? AnimationStyle.noAnimation : null,
    builder: (context) {
      if (sheet.sendToPhone == null) return sheet;
      // A snackbar on the editor's scaffold would sit behind the modal barrier.
      // In short windows, float over the preview to keep export actions usable.
      final size = MediaQuery.sizeOf(context);
      return SnackBarTheme(
        data: SnackBarTheme.of(context).copyWith(
          behavior: SnackBarBehavior.floating,
          width: (size.width - 32).clamp(1.0, 420.0),
          insetPadding: EdgeInsets.only(
            bottom: size.height < 800 ? size.height * .4 : 16,
          ),
        ),
        child: ScaffoldMessenger(
          child: Scaffold(backgroundColor: Colors.transparent, body: sheet),
        ),
      );
    },
  );
}

typedef _SavedExport = ({File output, int sizeBytes, AudioFormat? audioFormat});

enum _FileAction { reveal, play }

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({
    required ExportSession this.session,
    required this.postBuilder,
    required this.sendToPhone,
  }) : file = null;

  const _ExportSheet.saved({
    required _SavedExport this.file,
    required this.sendToPhone,
  }) : session = null,
       postBuilder = null;

  final ExportSession? session;
  final _SavedExport? file;
  final PostBuilder? postBuilder;
  final SendToPhone? sendToPhone;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  static const _padding = EdgeInsets.all(16);
  static const _sectionGap = 12.0;

  _FileAction? _opening;
  bool _sending = false;
  bool _phoneOpened = false;
  bool _showDetails = false;
  String? _openError;
  VideoInfo? _savedVideo;

  File? get _output => widget.file?.output ?? widget.session?.output;
  bool get _audioOnly =>
      widget.file?.audioFormat != null || _plan?.isAudioOnly == true;
  bool get _encoding => _output == null && widget.session?.error == null;
  bool get _cancelling => switch (widget.session?.status) {
    ExportStatus.cancelling || ExportStatus.cancelled => true,
    _ => false,
  };
  ExportPlan? get _plan =>
      widget.session?.progress?.plan ?? widget.session?.plan;
  double get _aspectRatio {
    final frame = _savedVideo?.frameSize;
    if (frame != null) return frame.width / frame.height;
    final plan = _plan;
    return plan == null ? 16 / 9 : plan.width / plan.height;
  }

  @override
  void initState() {
    super.initState();
    widget.session?.addListener(_onSessionChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_current) _handleResult();
  }

  @override
  void dispose() {
    widget.session?.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    setState(() {});
    _handleResult();
  }

  void _handleResult() {
    final session = widget.session;
    if (session == null) return;
    final cancelled = session.status == ExportStatus.cancelled;
    final send =
        session.status == ExportStatus.succeeded &&
        session.plan.isPhone &&
        widget.sendToPhone != null &&
        !_phoneOpened;
    if (!cancelled && !send) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_current) return;
      if (cancelled) {
        Navigator.of(context).pop(true);
      } else if (!_phoneOpened) {
        // Only the explicit Export and send action opens the first QR.
        // The completed preview stays underneath for later manual sends.
        unawaited(_send(session.output!));
      }
    });
  }

  void _close() {
    if (!_encoding) {
      Navigator.of(context).pop();
      return;
    }
    if (_cancelling) return;
    unawaited(widget.session?.cancel());
  }

  Future<void> _openFile(File output, _FileAction action) async {
    if (_opening != null) return;
    setState(() {
      _opening = action;
      _openError = null;
    });
    try {
      switch (action) {
        case _FileAction.reveal:
          await WindowsExplorer.revealFile(output.path);
        case _FileAction.play:
          if (AudioFormat.fromPath(output.path) == null) {
            throw const FormatException();
          }
          await WindowsExplorer.openVideo(output.path);
      }
    } catch (error) {
      if (!mounted) return;
      final l10n = context.l10n;
      _openError = action == _FileAction.play
          ? l10n.videoDefaultPlayerFailed
          : l10n.showInExplorerFailed(localizedFailure(error, l10n));
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  bool get _current => ModalRoute.isCurrentOf(context) == true;

  Future<void> _send(File output) async {
    if (!mounted || _sending || !_current) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    _phoneOpened = true;
    setState(() => _sending = true);
    try {
      final failure = await widget.sendToPhone!(context, output);
      if (!mounted || failure == null || !_current) return;
      final l10n = context.l10n;
      messenger.showSnackBar(
        SnackBar(
          content: Text(failure.message(l10n)),
          duration: const Duration(seconds: 6),
          persist: false,
          action: failure.canRetry
              ? SnackBarAction(
                  label: l10n.phoneTryAgain,
                  onPressed: () => unawaited(_send(output)),
                )
              : null,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final output = _output;
    final post = output == null
        ? null
        : widget.postBuilder?.call(output, _close);
    final error = widget.session?.error;
    final (title, icon, color) = switch (widget.session?.status) {
      null when _audioOnly => (
        l10n.exportAudioOnly,
        PunkGlyph.musicNote,
        theme.positiveColor,
      ),
      null => (l10n.libraryPreview, PunkGlyph.play, theme.positiveColor),
      ExportStatus.succeeded when post != null => (
        l10n.exportTikTok,
        PunkGlyph.musicNote,
        theme.accentColor,
      ),
      ExportStatus.succeeded => (
        l10n.exportComplete,
        PunkGlyph.success,
        theme.positiveColor,
      ),
      ExportStatus.failed => (
        l10n.exportFailed,
        PunkGlyph.error,
        theme.colorScheme.error,
      ),
      _ when _audioOnly => (
        l10n.encodingAudio,
        PunkGlyph.musicNote,
        theme.accentColor,
      ),
      _ => (l10n.encodingVideo, PunkGlyph.lightning, theme.accentColor),
    };
    final Widget? media;
    if (post != null || (output != null && _audioOnly)) {
      media = null;
    } else if (output != null) {
      media = _ExportPlayer(
        output: output,
        aspectRatio: _aspectRatio,
        onFirstFrame: widget.file == null
            ? null
            : (video) => setState(() => _savedVideo = video),
      );
    } else if (error != null) {
      final message = switch (error) {
        VideoFailure.fileSizeLimit || VideoFailure.segmentTooLong
            when _plan?.isPhone == true =>
          l10n.phoneExportSizeLimit,
        VideoFailure.fileSizeLimit || VideoFailure.segmentTooLong
            when _plan?.isTikTok == true =>
          l10n.tiktokSizeLimit,
        FileSystemException(:final osError)
            when Platform.isWindows
                ? const {39, 112, 1295}.contains(osError?.errorCode)
                : osError?.errorCode == 28 =>
          l10n.errorExportDiskFull,
        FileSystemException() => l10n.errorExportAccess,
        ProcessException(errorCode: 2 || 3) => l10n.errorVideoToolsMissing,
        ProcessException() => l10n.errorExportAccess,
        _ => localizedFailure(error, l10n),
      };
      final details = switch (error) {
        VideoEncodingFailure(:final diagnostics) => diagnostics.trim(),
        FileSystemException() || ProcessException() => error.toString(),
        _ => '',
      };
      media = Center(
        key: const ValueKey('error'),
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              SelectableText(
                message,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              if (details.isNotEmpty)
                Semantics(
                  expanded: _showDetails,
                  child: CustomButton(
                    style: CustomButtonStyle.secondary,
                    prefixIcon: _showDetails
                        ? PunkGlyph.chevronDown
                        : PunkGlyph.chevronRight,
                    text: l10n.exportFailureDetails,
                    onTap: () => setState(() => _showDetails = !_showDetails),
                  ),
                ),
              if (_showDetails && details.isNotEmpty)
                SelectableText(
                  details,
                  style: TextStyle(
                    color: theme.textColorSecondary,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
      );
    } else {
      media = _encodingProgress(l10n, widget.session!);
    }

    final content = SingleChildScrollView(
      primary: false,
      padding: _padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _sectionGap,
        children: [
          _header(title, icon, color),
          if (post != null)
            post
          else ...[
            if (media != null)
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                transitionBuilder: _fadeMedia,
                child: media,
              ),
            _footer(l10n, output),
          ],
        ],
      ),
    );
    return PopScope<bool>(
      canPop: !_encoding,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _encoding) _close();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Dialog(
            backgroundColor: theme.surfaceSecondary,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(16),
            constraints: const BoxConstraints(maxWidth: 620),
            shape: BeveledRectangleBorder(
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(6),
                bottomRight: Radius.circular(18),
                bottomLeft: Radius.circular(6),
              ),
              side: BorderSide(color: color.withValues(alpha: 0.7)),
            ),
            clipBehavior: Clip.antiAlias,
            child: content,
          ),
        ),
      ),
    );
  }

  static Widget _fadeMedia(Widget child, Animation<double> animation) {
    return FadeTransition(
      key: ValueKey(child.key),
      opacity: animation,
      alwaysIncludeSemantics: child is _ExportPlayer,
      child: child,
    );
  }

  Widget _header(String title, PunkGlyph icon, Color color) {
    final theme = Theme.of(context);
    final filename =
        _output?.uri.pathSegments.last ?? widget.session!.sourceName;
    return Row(
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: color.withValues(alpha: 0.14),
            shape: const BeveledRectangleBorder(
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(8),
                bottomLeft: Radius.circular(8),
              ),
            ),
          ),
          child: SizedBox.square(
            dimension: 38,
            child: PunkIcon(icon, color: color),
          ),
        ),
        const Gap(12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: theme.textColorPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Gap(3),
              Text(
                filename,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.textColorSecondary),
              ),
            ],
          ),
        ),
        const Gap(8),
        RippleIcon(
          size: 18,
          padding: 11,
          background: theme.surfaceTertiary,
          borderRadius: BorderRadius.circular(6),
          iconWidget: PunkIcon(
            PunkGlyph.close,
            size: 18,
            color: theme.textColorPrimary,
          ),
          tooltip: _encoding
              ? context.l10n.cancelExport
              : MaterialLocalizations.of(context).closeButtonLabel,
          onTap: _encoding && _cancelling ? null : _close,
        ),
      ],
    );
  }

  Widget _encodingProgress(AppLocalizations l10n, ExportSession session) {
    final progress = session.progress;
    String status;
    if (_cancelling) {
      status = l10n.exportStopping;
    } else if (progress == null || session.stage != EncodeStage.encoding) {
      status = switch (session.stage) {
        EncodeStage.preparing => l10n.exportPreparing,
        EncodeStage.detectingHardware => l10n.exportCheckingGpu,
        EncodeStage.checkingStorage => l10n.exportCheckingStorage,
        EncodeStage.preparingLayers => l10n.exportRenderingLayers,
        EncodeStage.finalizing => l10n.exportFinalizing,
        EncodeStage.encoding => l10n.exportStarting,
      };
    } else {
      final retries = progress.attempt - 1;
      status = progress.plan?.encoder.isHardware ?? false
          ? l10n.encodingHardwareProgress(retries)
          : l10n.encodingProgress(progress.pass, progress.passCount, retries);
      if (progress.speed case final speed?) {
        status = l10n.encodingProgressWithSpeed(status, speed);
      }
    }
    return EncodingEffect(
      key: const ValueKey('progress'),
      aspectRatio: session.plan.isAudioOnly ? null : _aspectRatio,
      readFrame: session.readFrame,
      attempt: session.frameAttempt,
      attemptProgress: progress?.attemptFraction ?? 0,
      progress: progress?.overallFraction,
      percentage: progress == null
          ? null
          : l10n.estimatedExportPercentage(
              (progress.overallFraction * 100).floor(),
            ),
      status: status,
      semanticsLabel: l10n.conversionProgress,
      stopping: _cancelling,
    );
  }

  Widget _footer(AppLocalizations l10n, File? output) {
    final theme = Theme.of(context);
    final plan = _plan;
    final summary = plan != null
        ? ExportPlanSummary(plan: plan)
        : Text(
            formatExportDetails(
              l10n,
              widget.file!.sizeBytes,
              _savedVideo,
              audioFormat: widget.file!.audioFormat,
            ),
            style: theme.textTheme.bodySmall,
          );
    final openError = _openError;
    final usesCpuFallback =
        widget.session?.plan.encoder.isHardware == true &&
        plan?.encoder.isHardware == false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (usesCpuFallback)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  PunkIcon(
                    PunkGlyph.info,
                    size: 16,
                    color: theme.textColorSecondary,
                  ),
                  const Gap(8),
                  Expanded(
                    child: Text(
                      l10n.exportCpuFallback,
                      style: TextStyle(
                        color: theme.textColorSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (openError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                openError,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        if (output != null)
          _completedActions(l10n, output, summary)
        else
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 12,
            overflowSpacing: 8,
            children: [
              summary,
              if (_encoding)
                CustomButton(
                  style: CustomButtonStyle.secondary,
                  text: MaterialLocalizations.of(context).cancelButtonLabel,
                  onTap: _cancelling ? null : _close,
                ),
            ],
          ),
      ],
    );
  }

  Widget _completedActions(AppLocalizations l10n, File output, Widget summary) {
    final explorer = CustomButton(
      style: CustomButtonStyle.primary,
      prefixIcon: PunkGlyph.folderOpen,
      text: l10n.showInExplorer,
      loading: _opening == _FileAction.reveal,
      onTap: _opening == null
          ? () => _openFile(output, _FileAction.reveal)
          : null,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < ExportPreview.minOverlayWidth;
        final textSize = MediaQuery.textScalerOf(context)
            .scale(CustomButton.labelSize);
        final canSend =
            widget.sendToPhone != null &&
            (widget.session?.canSendToPhone ?? true);
        if (_audioOnly || canSend) {
          const gap = 8.0;
          final buttonWidth =
              CustomButton.beveledMinWidth * textSize / CustomButton.labelSize;
          final stack = narrow || box.maxWidth < 2 * buttonWidth + gap;
          final action = _audioOnly
              ? CustomButton(
                  style: CustomButtonStyle.outlined,
                  prefixIcon: PunkGlyph.play,
                  text: l10n.videoOpenDefaultPlayer,
                  loading: _opening == _FileAction.play,
                  onTap: _opening == null
                      ? () => _openFile(output, _FileAction.play)
                      : null,
                )
              : CustomButton(
                  style: CustomButtonStyle.outlined,
                  prefixIcon: PunkGlyph.phone,
                  text: l10n.sendToPhone,
                  loading: _sending && ModalRoute.isCurrentOf(context) == true,
                  onTap: _sending ? null : () => _send(output),
                );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              summary,
              const Gap(12),
              if (stack) ...[
                action,
                const Gap(gap),
                explorer,
              ] else
                Row(
                  children: [
                    Expanded(child: action),
                    const Gap(gap),
                    Expanded(child: explorer),
                  ],
                ),
            ],
          );
        }
        if (narrow || textSize > 16) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              summary,
              const Gap(8),
              Align(alignment: AlignmentDirectional.centerEnd, child: explorer),
            ],
          );
        }
        return Row(
          spacing: 12,
          children: [
            Expanded(child: summary),
            explorer,
          ],
        );
      },
    );
  }
}

class _ExportPlayer extends StatefulWidget {
  const _ExportPlayer({
    required this.output,
    required this.aspectRatio,
    this.onFirstFrame,
  });

  final File output;
  final double aspectRatio;
  final ValueChanged<VideoInfo>? onFirstFrame;

  @override
  State<_ExportPlayer> createState() => _ExportPlayerState();
}

class _ExportPlayerState extends State<_ExportPlayer> {
  final _focus = FocusNode(skipTraversal: true);
  late final _player = SourcePlayer(
    refineOnPause: false,
    onFirstFrame: widget.onFirstFrame,
  )..configure(longEdge: 1280, cacheBytes: 64 << 20);
  late final _video = _player.buildVideo();
  late final List<StreamSubscription<Object>> _updates;
  double _lastAudibleVolume = 100;
  bool _previewFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false && _player.isPlaying) {
      unawaited(_player.pause());
    }
  }

  @override
  void initState() {
    super.initState();
    _updates = [
      _player.errors.listen((_) => _previewUnavailable()),
      for (final stream in <Stream<Object>>[
        _player.playback,
        _player.positions,
        _player.durations,
        _player.volumes,
      ])
        stream.listen((_) => setState(() {})),
    ];
    // Transfer Space from the progress dialog to the completed preview.
    _focus.requestFocus();
    unawaited(_openPreview());
  }

  @override
  void dispose() {
    _focus.dispose();
    for (final update in _updates) {
      unawaited(update.cancel());
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _openPreview() async {
    try {
      await _player.open(widget.output.path, play: false);
    } catch (_) {
      _previewUnavailable();
    }
  }

  void _previewUnavailable() {
    if (mounted && !_previewFailed) {
      setState(() => _previewFailed = true);
    }
  }

  void _setVolume(double volume) {
    if (volume > 0) _lastAudibleVolume = volume;
    unawaited(_player.setVolume(volume));
  }

  void _toggleMute() {
    _setVolume(_player.volume == 0 ? _lastAudibleVolume : 0);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
      final delta = event.scrollDelta.dy < 0 ? 5 : -5;
      _setVolume((_player.volume + delta).clamp(0.0, 100.0));
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        if (!_previewFailed)
          const SingleActivator(LogicalKeyboardKey.space): _player.toggle,
      },
      child: Focus(focusNode: _focus, child: _preview(context)),
    );
  }

  Widget _preview(BuildContext context) {
    if (_previewFailed) {
      return ExportMediaFrame(
        child: Center(child: Text(context.l10n.exportPreviewUnavailable)),
      );
    }
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: ExportPreview(
        video: _video,
        aspectRatio: widget.aspectRatio,
        playing: _player.isPlaying,
        position: _player.position,
        duration: _player.duration,
        volume: _player.volume,
        onTogglePlayback: _player.toggle,
        onSeek: _player.seek,
        onVolumeChanged: _setVolume,
        onToggleMute: _toggleMute,
      ),
    );
  }
}
