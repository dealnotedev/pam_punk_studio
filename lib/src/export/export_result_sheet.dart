import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/preview_seek_bar.dart';
import '../app/ui/preview_volume_control.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../editor/source_player.dart';
import '../media/video_engine.dart'
    show EncodeStage, VideoFailure, VideoEncodingFailure;
import '../platform/windows/windows_explorer.dart';
import 'encoding_effect.dart';
import 'encoding_plan.dart';
import 'export_plan_summary.dart';
import 'export_session.dart';

typedef PostBuilder = Widget Function(File output, VoidCallback close);

Future<bool?> showExportSheet(
  BuildContext context, {
  required ExportSession session,
  PostBuilder? postBuilder,
}) {
  assert(session.plan.isTikTok == (postBuilder != null));
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: false,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) =>
        _ExportSheet(session: session, postBuilder: postBuilder),
  );
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({required this.session, required this.postBuilder});

  final ExportSession session;
  final PostBuilder? postBuilder;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  bool _revealing = false;
  bool _showDetails = false;
  Object? _revealError;

  ExportSession get _session => widget.session;
  bool get _encoding => switch (_session.status) {
    ExportStatus.succeeded || ExportStatus.failed => false,
    _ => true,
  };
  bool get _cancelling => switch (_session.status) {
    ExportStatus.cancelling || ExportStatus.cancelled => true,
    _ => false,
  };
  ExportPlan get _plan => _session.progress?.plan ?? _session.plan;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSessionChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == true) _dismissIfCancelled();
  }

  @override
  void didUpdateWidget(_ExportSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == _session) return;
    oldWidget.session.removeListener(_onSessionChanged);
    _session.addListener(_onSessionChanged);
    _dismissIfCancelled();
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    setState(() {});
    _dismissIfCancelled();
  }

  void _dismissIfCancelled() {
    if (_session.status != ExportStatus.cancelled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _session.status == ExportStatus.cancelled &&
          ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop(true);
      }
    });
  }

  void _close() {
    if (!_encoding) {
      Navigator.of(context).pop();
      return;
    }
    if (_cancelling) return;
    unawaited(_session.cancel());
  }

  Future<void> _reveal(File output) async {
    setState(() {
      _revealing = true;
      _revealError = null;
    });
    try {
      await WindowsExplorer.revealFile(output.path);
    } catch (error) {
      if (mounted) setState(() => _revealError = error);
    } finally {
      if (mounted) setState(() => _revealing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final output = _session.output;
    final post = output == null
        ? null
        : widget.postBuilder?.call(output, _close);
    final error = _session.error;
    final frameColor = post != null
        ? theme.accentColor
        : output != null
        ? theme.positiveColor
        : error != null
        ? theme.colorScheme.error
        : theme.accentColor;
    final Widget media;
    if (post != null) {
      media = post;
    } else if (output != null) {
      final aspectRatio = _plan.width / _plan.height;
      media = Center(
        key: const ValueKey('preview'),
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).height * 0.55 * aspectRatio,
          ),
          child: _ExportPreview(output: output, aspectRatio: aspectRatio),
        ),
      );
    } else if (error != null) {
      final message = switch (error) {
        VideoFailure.fileSizeLimit ||
        VideoFailure.segmentTooLong when _plan.isTikTok => l10n.tiktokSizeLimit,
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
      media = _encodingProgress(l10n);
    }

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
              side: BorderSide(color: frameColor.withValues(alpha: 0.7)),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(l10n, output),
                  const SizedBox(height: 12),
                  if (post != null)
                    media
                  else ...[
                    AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      child: media,
                    ),
                    const SizedBox(height: 12),
                    _footer(l10n, output),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(AppLocalizations l10n, File? output) {
    final theme = Theme.of(context);
    final filename = output?.uri.pathSegments.last ?? _session.sourceName;
    final (title, icon, color) = _encoding
        ? (l10n.encodingVideo, PunkGlyph.lightning, theme.accentColor)
        : output != null && widget.postBuilder != null
        ? (l10n.exportTikTok, PunkGlyph.musicNote, theme.accentColor)
        : output != null
        ? (l10n.exportComplete, PunkGlyph.success, theme.positiveColor)
        : (l10n.exportFailed, PunkGlyph.error, theme.colorScheme.error);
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
        const SizedBox(width: 12),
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
              const SizedBox(height: 3),
              Text(
                filename,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.textColorSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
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
              ? l10n.cancelExport
              : MaterialLocalizations.of(context).closeButtonLabel,
          onTap: _encoding && _cancelling ? null : _close,
        ),
      ],
    );
  }

  Widget _encodingProgress(AppLocalizations l10n) {
    final progress = _session.stage == EncodeStage.encoding
        ? _session.progress
        : null;
    String status;
    if (_cancelling) {
      status = l10n.stoppingFfmpeg;
    } else if (progress == null) {
      status = switch (_session.stage) {
        EncodeStage.preparing => l10n.exportPreparing,
        EncodeStage.detectingHardware => l10n.exportCheckingGpu,
        EncodeStage.checkingStorage => l10n.exportCheckingStorage,
        EncodeStage.preparingLayers => l10n.exportRenderingLayers,
        EncodeStage.finalizing => l10n.exportFinalizing,
        EncodeStage.encoding => l10n.startingFfmpeg,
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
    final revealError = _revealError;
    final usesCpuFallback =
        _session.plan.encoder.isHardware && !_plan.encoder.isHardware;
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
                  const SizedBox(width: 8),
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
        if (revealError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                l10n.showInExplorerFailed(localizedFailure(revealError, l10n)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 12,
          overflowSpacing: 8,
          children: [
            ExportPlanSummary(plan: _plan),
            if (_encoding)
              CustomButton(
                style: CustomButtonStyle.secondary,
                text: MaterialLocalizations.of(context).cancelButtonLabel,
                onTap: _cancelling ? null : _close,
              ),
            if (output != null)
              CustomButton(
                style: CustomButtonStyle.primary,
                prefixIcon: PunkGlyph.folderOpen,
                text: l10n.showInExplorer,
                loading: _revealing,
                onTap: _revealing ? null : () => _reveal(output),
              ),
          ],
        ),
      ],
    );
  }
}

class _ExportPreview extends StatefulWidget {
  const _ExportPreview({required this.output, required this.aspectRatio});

  final File output;
  final double aspectRatio;

  @override
  State<_ExportPreview> createState() => _ExportPreviewState();
}

class _ExportPreviewState extends State<_ExportPreview> {
  static const _overlay = Color(0xDC15132D);
  static const _foreground = Color(0xFFF5F4FF);

  final _player = SourcePlayer(refineOnPause: false)
    ..configure(longEdge: 1280, cacheBytes: 64 << 20);
  late final StreamSubscription<String> _playerErrors;
  double _lastAudibleVolume = 100;
  bool _previewFailed = false;

  @override
  void initState() {
    super.initState();
    _playerErrors = _player.errors.listen((_) => _previewUnavailable());
    unawaited(_openPreview());
  }

  @override
  void dispose() {
    unawaited(_playerErrors.cancel());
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
    final l10n = context.l10n;
    if (_previewFailed) {
      return AspectRatio(
        aspectRatio: widget.aspectRatio,
        child: Center(child: Text(l10n.exportPreviewUnavailable)),
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _player.toggle,
      },
      child: Focus(
        autofocus: true,
        child: StreamBuilder<Duration>(
          stream: _player.durations,
          initialData: _player.duration,
          builder: (context, durationSnapshot) => StreamBuilder<Duration>(
            stream: _player.positions,
            initialData: _player.position,
            builder: (context, positionSnapshot) {
              final duration = durationSnapshot.data ?? Duration.zero;
              final position = positionSnapshot.data ?? Duration.zero;
              return Stack(
                children: [
                  // Let the seek target straddle the bottom edge of the video.
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: PreviewSeekBar.hitHeight / 2,
                    ),
                    child: _video(context, position, duration),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: PreviewSeekBar.hitHeight,
                    child: PreviewSeekBar(
                      position: position,
                      duration: duration,
                      label: l10n.highlightsPreviewPosition,
                      onSeek: (position) => unawaited(_player.seek(position)),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _video(BuildContext context, Duration position, Duration duration) {
    final l10n = context.l10n;
    return AspectRatio(
      aspectRatio: widget.aspectRatio,
      child: ClipPath(
        clipper: const ShapeBorderClipper(
          shape: BeveledRectangleBorder(
            borderRadius: BorderRadius.only(
              topRight: Radius.circular(8),
              bottomLeft: Radius.circular(12),
            ),
          ),
        ),
        child: Listener(
          onPointerSignal: _onPointerSignal,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: _player.toggle,
                child: _player.buildVideo(),
              ),
              Center(
                child: StreamBuilder<bool>(
                  stream: _player.playback,
                  initialData: _player.isPlaying,
                  builder: (context, snapshot) {
                    final playing = snapshot.data ?? false;
                    return RippleIcon(
                      size: 24,
                      padding: 10,
                      background: _overlay,
                      borderRadius: BorderRadius.circular(12),
                      hoverColor: _foreground.withValues(alpha: 0.16),
                      onTap: _player.toggle,
                      iconWidget: PunkIcon(
                        playing ? PunkGlyph.pause : PunkGlyph.play,
                        color: _foreground,
                        size: 24,
                        semanticLabel: playing
                            ? l10n.pauseExportedVideo
                            : l10n.playExportedVideo,
                      ),
                    );
                  },
                ),
              ),
              PositionedDirectional(
                top: 8,
                start: 8,
                end: 8,
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: StreamBuilder<double>(
                      stream: _player.volumes,
                      initialData: _player.volume,
                      builder: (context, snapshot) => PreviewVolumeControl(
                        value: (snapshot.data ?? _player.volume).clamp(
                          0.0,
                          100.0,
                        ),
                        onChanged: _setVolume,
                        onToggleMute: _toggleMute,
                        background: _overlay,
                        foreground: _foreground,
                      ),
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                start: 10,
                end: 10,
                bottom: 10,
                child: Align(
                  alignment: AlignmentDirectional.bottomEnd,
                  child: IgnorePointer(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: _overlay,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            l10n.playbackPosition(
                              timecode(position, showMilliseconds: false),
                              timecode(duration, showMilliseconds: false),
                            ),
                            style: const TextStyle(
                              color: _foreground,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
