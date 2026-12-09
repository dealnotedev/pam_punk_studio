import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../platform/windows/windows_explorer.dart';
import 'encoding_effect.dart';
import 'encoding_plan.dart';
import 'export_plan_summary.dart';
import 'export_session.dart';

Future<bool?> showExportSheet(
  BuildContext context, {
  required ExportSession session,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: false,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => _ExportSheet(session: session),
  );
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({required this.session});

  final ExportSession session;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  bool _revealing = false;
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
    final error = _session.error;
    final frameColor = output != null
        ? theme.positiveColor
        : error != null
        ? theme.colorScheme.error
        : theme.accentColor;
    final Widget media;
    if (output != null) {
      media = Center(
        key: const ValueKey('preview'),
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          ),
          child: AspectRatio(
            aspectRatio: _plan.width / _plan.height,
            child: ClipPath(
              clipper: const ShapeBorderClipper(
                shape: BeveledRectangleBorder(
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(8),
                    bottomRight: Radius.circular(12),
                  ),
                ),
              ),
              child: _ExportPreview(output: output),
            ),
          ),
        ),
      );
    } else if (error != null) {
      media = Center(
        key: const ValueKey('error'),
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SelectableText(
            localizedFailure(error, l10n),
            style: TextStyle(color: theme.colorScheme.error),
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
                  AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    child: media,
                  ),
                  const SizedBox(height: 12),
                  _footer(l10n, output),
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
        ? (l10n.encodingVideo, Icons.bolt_rounded, theme.accentColor)
        : output != null
        ? (l10n.exportComplete, Icons.check_circle_outline, theme.positiveColor)
        : (l10n.exportFailed, Icons.error_outline, theme.colorScheme.error);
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
            child: Icon(icon, color: color),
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
          iconWidget: Icon(
            Icons.close,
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
    final progress = _session.progress;
    String status;
    if (_cancelling) {
      status = l10n.stoppingFfmpeg;
    } else if (progress == null) {
      status = l10n.startingFfmpeg;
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
                  Icon(
                    Icons.info_outline_rounded,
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
                prefixIcon: Icons.folder_open_outlined,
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
  const _ExportPreview({required this.output});

  final File output;

  @override
  State<_ExportPreview> createState() => _ExportPreviewState();
}

class _ExportPreviewState extends State<_ExportPreview> {
  late final Player _player;
  late final VideoController _controller;
  late final StreamSubscription<String> _playerErrors;
  bool _previewFailed = false;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _playerErrors = _player.stream.error.listen((_) => _previewUnavailable());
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
      await _player.open(Media(widget.output.path), play: false);
    } catch (_) {
      _previewUnavailable();
    }
  }

  void _previewUnavailable() {
    if (mounted) setState(() => _previewFailed = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (_previewFailed) {
      return Center(child: Text(l10n.exportPreviewUnavailable));
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // media_kit_video's controls use Flutter's legacy Material types.
        // ignore: deprecated_member_use
        MaterialUiCompatibilityBridge(
          child: MaterialDesktopVideoControlsTheme(
            normal: MaterialDesktopVideoControlsThemeData(
              playAndPauseOnTap: true,
              toggleFullscreenOnDoublePress: false,
              keyboardShortcuts: {
                const SingleActivator(LogicalKeyboardKey.space):
                    _player.playOrPause,
              },
              bottomButtonBar: const [
                MaterialDesktopVolumeButton(),
                MaterialDesktopPositionIndicator(),
              ],
            ),
            fullscreen: kDefaultMaterialDesktopVideoControlsThemeDataFullscreen,
            child: Video(
              controller: _controller,
              controls: MaterialDesktopVideoControls,
            ),
          ),
        ),
        StreamBuilder<bool>(
          stream: _player.stream.playing,
          initialData: _player.state.playing,
          builder: (context, snapshot) {
            final playing = snapshot.data ?? false;
            return Center(
              child: RippleIcon(
                size: 24,
                padding: 10,
                background: const Color(0xDC15132D),
                borderRadius: BorderRadius.circular(12),
                tooltip: playing
                    ? l10n.pauseExportedVideo
                    : l10n.playExportedVideo,
                onTap: _player.playOrPause,
                iconWidget: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
