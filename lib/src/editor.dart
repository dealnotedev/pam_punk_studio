import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../l10n/app_localizations.dart';
import 'clip_timeline.dart';
import 'export_result_sheet.dart';
import 'highlights_gallery.dart';
import 'listener_ui/buttons.dart';
import 'listener_ui/menu.dart';
import 'listener_ui/ripple_icon.dart';
import 'listener_ui/themes.dart';
import 'localized_failure.dart';
import 'video_engine.dart';

const _timeStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

enum _SeekPlayback { pause, preserve, play }

class ClipEditor extends StatefulWidget {
  const ClipEditor({super.key, this.initialSource});

  final String? initialSource;

  @override
  State<ClipEditor> createState() => _ClipEditorState();
}

class _ClipEditorState extends State<ClipEditor> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _selectedClip = ValueNotifier<String?>(null);
  late final Player _player;
  late final VideoController _controller;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<Duration> _positions;
  late final StreamSubscription<String> _playerErrors;

  VideoEngine? _engine;
  HighlightsGallery? _sidebarGallery;
  VideoInfo? _video;
  EncodeTask? _job;
  String? _lastSource;
  Object? _error;
  Object? _previewError;
  String? _highlightsFolder;
  List<Uint8List?> _frames = const [];
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  ({Duration position, _SeekPlayback playback})? _requestedSeek;
  Future<void>? _seekWork;
  VideoCodec _codec = VideoCodec.hevc;
  bool _loading = false;
  bool _exporting = false;
  bool _exiting = false;
  bool _dragging = false;
  bool _playPastOutPoint = false;

  bool get _busy => _loading || _exporting || _exiting;
  bool get _canEdit => _video != null && !_busy;
  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _positions = _player.stream.position.listen(_stopAtOutPoint);
    _playerErrors = _player.stream.error.listen((error) {
      if (mounted && _video != null && !_loading) {
        setState(() => _previewError = error);
      }
    });
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _exiting = true;
        final running = _job;
        if (running != null) {
          running.cancel();
          try {
            await running.result;
          } catch (_) {
            // Let FFmpeg exit and release the temporary files before closing.
          }
        }
        return AppExitResponse.exit;
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final source = widget.initialSource;
      if (mounted && source != null) {
        unawaited(_load(source));
      } else if (mounted) {
        unawaited(_findTools());
      }
    });
  }

  @override
  void dispose() {
    _job?.cancel();
    _selectedClip.dispose();
    _lifecycle.dispose();
    unawaited(_positions.cancel());
    unawaited(_playerErrors.cancel());
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _findTools() async {
    final previous = _engine;
    try {
      final engine = await VideoEngine.discover();
      if (mounted && _engine == previous && previous == null) {
        setState(() => _engine = engine);
      }
    } catch (_) {
      // A missing FFmpeg is reported when a video is opened.
    }
  }

  Future<void> _pickVideo() async {
    if (_busy) return;
    final source = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: _l10n.videoFileType,
          extensions: HighlightsGallery.videoExtensions,
        ),
      ],
    );
    if (source != null && mounted) await _load(source.path);
  }

  Future<void> _load(String path) async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _lastSource = path;
      _error = null;
      _dragging = false;
    });
    _selectedClip.value = File(path).absolute.path;
    _requestedSeek = null;
    try {
      await _seekWork;
      if (_player.state.playing) await _player.pause();
      final engine = _engine ?? await VideoEngine.discover();
      if (!mounted) return;
      final currentVideo = await engine.probe(path);
      if (!mounted) return;
      setState(() {
        _clearClip();
        _engine = engine;
        _video = currentVideo;
        _end = currentVideo.duration;
      });
      _selectedClip.value = currentVideo.path;
      unawaited(_loadFrames(engine, currentVideo));
      try {
        await _player.open(Media(currentVideo.path), play: false);
      } catch (error) {
        if (mounted) setState(() => _previewError = error);
      }
    } catch (error) {
      if (mounted) {
        _selectedClip.value = _video?.path;
        setState(() => _error = error);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _clearClip() {
    _video = null;
    _frames = const [];
    _error = null;
    _previewError = null;
    _dragging = false;
    _start = Duration.zero;
    _end = Duration.zero;
    _playPastOutPoint = false;
  }

  Future<void> _returnToGallery() async {
    if (!_canEdit) return;
    setState(() {
      _clearClip();
      _loading = true;
      _lastSource = null;
    });
    _selectedClip.value = null;
    _requestedSeek = null;
    try {
      await _seekWork;
      await _player.stop();
    } catch (error) {
      if (mounted) {
        final l10n = _l10n;
        _notify(l10n.previewStopFailed(localizedFailure(error, l10n)));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadFrames(VideoEngine engine, VideoInfo video) async {
    try {
      final frames = await engine.thumbnails(
        video,
        isCancelled: () => !mounted || _video != video,
      );
      if (mounted && _video == video) setState(() => _frames = frames);
    } catch (_) {
      // The timeline remains usable when thumbnails cannot be generated.
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _stopAtOutPoint(Duration position) {
    if (!_loading &&
        !_playPastOutPoint &&
        _seekWork == null &&
        _player.state.playing &&
        position >= _end) {
      _seekTo(_end);
    }
  }

  void _seekOnTimeline(Duration position) {
    // Seeking beyond the selected end previews the rest of the source.
    _playPastOutPoint = position >= _end;
    _seekTo(position, playback: _SeekPlayback.preserve);
  }

  void _seekTo(
    Duration position, {
    _SeekPlayback playback = _SeekPlayback.pause,
  }) {
    if (playback != _SeekPlayback.preserve) _playPastOutPoint = false;
    _requestedSeek = (
      position: position,
      playback:
          playback == _SeekPlayback.preserve &&
              _requestedSeek?.playback == _SeekPlayback.pause
          ? _SeekPlayback.pause
          : playback,
    );
    _seekWork ??= _drainSeeks();
  }

  Future<void> _drainSeeks() async {
    try {
      while (mounted && _requestedSeek != null) {
        final target = _requestedSeek!;
        _requestedSeek = null;
        if (target.playback == _SeekPlayback.pause && _player.state.playing) {
          await _player.pause();
        }
        if (!mounted) return;
        await _player.seek(target.position);
        if (target.playback == _SeekPlayback.play &&
            _requestedSeek == null &&
            mounted &&
            _canEdit &&
            _previewError == null &&
            !_player.state.playing) {
          await _player.play();
        }
      }
    } catch (error) {
      if (mounted) setState(() => _previewError = error);
    } finally {
      _seekWork = null;
    }
  }

  Future<void> _togglePlayback() async {
    if (!_canEdit || _previewError != null) return;
    try {
      await _seekWork;
      if (!mounted || !_canEdit || _previewError != null) return;
      if (_player.state.playing) {
        await _player.pause();
        return;
      }
      _playPastOutPoint = false;
      final position = _player.state.position;
      if (position < _start || position >= _end) await _player.seek(_start);
      await _player.play();
    } catch (error) {
      if (mounted) setState(() => _previewError = error);
    }
  }

  Duration get _minimumClip => Duration(
    milliseconds: (_video?.duration.inMilliseconds ?? 1).clamp(1, 100),
  );

  Duration _bounded(Duration position, Duration min, Duration max) {
    if (position < min) return min;
    if (position > max) return max;
    return position;
  }

  void _setStart(Duration value) {
    final start = _bounded(value, Duration.zero, _end - _minimumClip);
    setState(() => _start = start);
    _seekTo(start);
  }

  void _setEnd(Duration value) {
    final end = _bounded(value, _start + _minimumClip, _video!.duration);
    setState(() => _end = end);
    _seekTo(end);
  }

  void _previewTrimBoundary(Duration position) {
    if (!_canEdit || _previewError != null) return;
    _seekTo(position, playback: _SeekPlayback.play);
  }

  void _resetRange() {
    setState(() {
      _start = Duration.zero;
      _end = _video!.duration;
    });
    _seekTo(Duration.zero);
  }

  Future<String> _nextOutputPath(VideoInfo video) async {
    final home = Platform.environment['USERPROFILE'] ?? Directory.current.path;
    final directory = Directory('$home\\Videos\\Pam Punk Studio');
    await directory.create(recursive: true);
    final filename = File(video.path).uri.pathSegments.last;
    final dot = filename.lastIndexOf('.');
    final stem = (dot > 0 ? filename.substring(0, dot) : filename).replaceAll(
      RegExp(r'[. ]+$'),
      '',
    );
    final prefix = stem.characters.take(90).toString();
    final base =
        '${prefix.isEmpty ? 'clip' : prefix} - ${_start.inMilliseconds}-${_end.inMilliseconds}';
    var output = '${directory.path}\\$base.mp4';
    var suffix = 2;
    while (await FileSystemEntity.type(output, followLinks: false) !=
        FileSystemEntityType.notFound) {
      output = '${directory.path}\\$base (${suffix++}).mp4';
    }
    return output;
  }

  Future<void> _export() async {
    final video = _video;
    final engine = _engine;
    if (_busy || video == null || engine == null) return;
    final codec = _codec;
    setState(() {
      _exporting = true;
      _error = null;
    });
    try {
      final cancelled = await showExportSheet(
        context,
        sourceName: File(video.path).uri.pathSegments.last,
        codec: codec,
        startEncoding: (onProgress) async {
          await _seekWork;
          if (!mounted || _exiting) throw const EncodeCancelled();
          if (_player.state.playing) await _player.pause();
          final path = await _nextOutputPath(video);
          if (!mounted || _exiting) throw const EncodeCancelled();
          return _job = engine.encode(
            video: video,
            start: _start,
            end: _end,
            outputPath: path,
            codec: codec,
            onProgress: onProgress,
          );
        },
      );
      if (mounted && cancelled == true) _notify(_l10n.conversionCanceled);
    } finally {
      _job = null;
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
              unawaited(_pickVideo()),
          const SingleActivator(LogicalKeyboardKey.space): () =>
              unawaited(_togglePlayback()),
        },
        child: LayoutBuilder(
          builder: (context, layout) {
            final theme = Theme.of(context);
            final wide = layout.maxWidth >= 860;
            final video = _video;
            final openingPath = _loading ? _lastSource : null;
            final showEditor = video != null || openingPath != null;
            final showDrawer = !wide && showEditor;
            return Scaffold(
              key: _scaffold,
              endDrawer: showDrawer
                  ? Drawer(
                      backgroundColor: theme.gallerySurface,
                      child: SafeArea(child: _gallery()),
                    )
                  : null,
              body: DropTarget(
                enable: ModalRoute.isCurrentOf(context) ?? true,
                onDragEntered: (_) {
                  if (!_busy) setState(() => _dragging = true);
                },
                onDragExited: (_) => setState(() => _dragging = false),
                onDragDone: (details) {
                  setState(() => _dragging = false);
                  if (_busy) return;
                  final file = details.files
                      .where((file) => HighlightsGallery.accepts(file.path))
                      .firstOrNull;
                  if (file == null) {
                    _notify(_l10n.dropSupportedVideo);
                  } else {
                    unawaited(_load(file.path));
                  }
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Padding(
                      padding: EdgeInsets.all(wide ? 16 : 12),
                      child: !showEditor
                          ? _galleryHome()
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: RepaintBoundary(
                                    child: _editorWorkspace(
                                      video,
                                      openingPath: openingPath,
                                      showDrawer: showDrawer,
                                    ),
                                  ),
                                ),
                                if (wide) ...[
                                  const SizedBox(width: 14),
                                  SizedBox(
                                    width: 264,
                                    child: DecoratedBox(
                                      decoration: theme.cardDecoration.copyWith(
                                        color: theme.gallerySurface,
                                      ),
                                      child: _gallery(),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                    ),
                    if (_dragging && !_busy) _dropOverlay(),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _galleryHome() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 128),
            child: SingleChildScrollView(child: _errorPanel()),
          ),
          const SizedBox(height: 10),
        ],
        Expanded(
          child: DecoratedBox(
            decoration: theme.cardDecoration.copyWith(
              color: theme.gallerySurface,
            ),
            child: _gallery(showGrid: true),
          ),
        ),
      ],
    );
  }

  Widget _gallery({bool showGrid = false}) {
    final enabled = showGrid ? !_busy : !_exporting;
    final loadCover = _engine?.highlightCover;
    final sidebar = _sidebarGallery;
    if (!showGrid &&
        sidebar != null &&
        sidebar.enabled == enabled &&
        sidebar.initialFolder == _highlightsFolder &&
        sidebar.loadCover == loadCover) {
      return sidebar;
    }

    final gallery = HighlightsGallery(
      enabled: enabled,
      showGrid: showGrid,
      selection: _selectedClip,
      loadCover: loadCover,
      initialFolder: _highlightsFolder,
      onFolderChanged: (folder) => _highlightsFolder = folder,
      onPickVideo: showGrid ? _pickVideo : null,
      onOpen: (path) {
        if (_busy) return;
        if (_scaffold.currentState?.isEndDrawerOpen ?? false) {
          Navigator.of(context).pop();
        }
        unawaited(_load(path));
      },
    );
    if (!showGrid) _sidebarGallery = gallery;
    return gallery;
  }

  Widget _editorWorkspace(
    VideoInfo? video, {
    required String? openingPath,
    required bool showDrawer,
  }) {
    final path = openingPath ?? video!.path;
    final filename = File(path).uri.pathSegments.last;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 420;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _clipHeading(filename, compact: compact, showDrawer: showDrawer),
            SizedBox(height: compact ? 8 : 12),
            Expanded(
              child: openingPath != null
                  ? _openingEditor(openingPath)
                  : _editor(video!),
            ),
          ],
        );
      },
    );
  }

  Widget _openingEditor(String path) {
    final theme = Theme.of(context);
    final name = File(path).uri.pathSegments.lastOrNull ?? path;
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Semantics(
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(
                    color: theme.accentColor,
                    strokeWidth: 2,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _l10n.openingVideo(name),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.textColorSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editor(VideoInfo video) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = constraints.maxHeight < 420 ? 8.0 : 12.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _playerPane(video)),
            SizedBox(height: gap),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.45,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: _playbackPane(video),
              ),
            ),
            SizedBox(height: gap),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.40,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: _exportPanel(),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _playerPane(VideoInfo video) {
    final theme = Theme.of(context);
    const frame = BeveledRectangleBorder(
      borderRadius: BorderRadius.only(bottomRight: Radius.circular(12)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: ClipPath(
            clipper: const ShapeBorderClipper(shape: frame),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: ShapeDecoration(
                shape: frame.copyWith(
                  side: BorderSide(color: theme.border, width: 1),
                ),
              ),
              child: ColoredBox(
                color: _previewError != null
                    ? theme.inputBackground
                    : const Color(0xFF0D0D23),
                child: _preview(video),
              ),
            ),
          ),
        ),
        if (_error != null)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SingleChildScrollView(
                primary: false,
                child: _errorPanel(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _clipHeading(
    String filename, {
    required bool compact,
    required bool showDrawer,
  }) {
    final theme = Theme.of(context);
    final l10n = _l10n;
    final buttonRadius = BorderRadius.circular(7);
    return Row(
      children: [
        RippleIcon(
          size: 19,
          padding: 9,
          borderRadius: buttonRadius,
          background: theme.surfaceTertiary,
          tooltip: l10n.backToGallery,
          onTap: _canEdit ? _returnToGallery : null,
          iconWidget: Icon(
            Icons.arrow_back_rounded,
            size: 19,
            color: theme.textColorPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  l10n.clipEditor.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.accentColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
              ),
              Semantics(
                header: true,
                child: Tooltip(
                  message: filename,
                  child: Text(
                    filename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textColorPrimary,
                      fontWeight: FontWeight.w800,
                      fontStyle: FontStyle.italic,
                      fontSize: compact ? 17 : 22,
                      height: 1.15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showDrawer) ...[
          const SizedBox(width: 10),
          RippleIcon(
            size: 18,
            padding: 8,
            borderRadius: buttonRadius,
            background: theme.surfaceTertiary,
            tooltip: l10n.highlightsTitle,
            onTap: _busy ? null : () => _scaffold.currentState?.openEndDrawer(),
            iconWidget: Icon(
              Icons.video_library_outlined,
              size: 18,
              color: theme.textColorPrimary,
            ),
          ),
        ],
      ],
    );
  }

  Widget _playbackPane(VideoInfo video) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: StreamBuilder<Duration>(
          stream: _player.stream.position,
          initialData: _player.state.position,
          builder: (context, snapshot) {
            final position = _bounded(
              snapshot.data ?? Duration.zero,
              Duration.zero,
              video.duration,
            );
            return _timeline(video, position);
          },
        ),
      ),
    );
  }

  Widget _preview(VideoInfo video) {
    final theme = Theme.of(context);
    final l10n = _l10n;
    final frameSize = video.frameSize;
    final frameRate = video.averageFrameRate;
    final format = [
      if (frameSize != null)
        l10n.sourceFrameSize(frameSize.width, frameSize.height),
      if (frameRate != null)
        l10n.sourceFrameRate(
          NumberFormat('0.##', l10n.localeName).format(frameRate),
        ),
    ].join(' · ');
    final sourceFormat = format.isEmpty ? null : format;
    final error = _previewError;
    if (error == null) {
      return _previewWithControls(video, sourceFormat: sourceFormat);
    }
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.warning_amber_rounded,
              size: 26,
              color: theme.textColorSecondary,
            ),
            const SizedBox(height: 10),
            Text(l10n.previewUnavailable),
            const SizedBox(height: 6),
            Text(
              localizedFailure(error, l10n),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.textColorSecondary, fontSize: 12),
            ),
            if (sourceFormat != null) ...[
              const SizedBox(height: 10),
              Text(
                l10n.sourceVideoFormat(sourceFormat),
                textAlign: TextAlign.center,
                style: _timeStyle.copyWith(
                  color: theme.textColorSecondary,
                  fontSize: 11,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _previewWithControls(
    VideoInfo video, {
    required String? sourceFormat,
  }) {
    final l10n = _l10n;
    const overlay = Color(0xDC15132D);
    const foreground = Color(0xFFF5F4FF);
    const chipStyle = TextStyle(
      color: foreground,
      fontSize: 11,
      fontWeight: FontWeight.w700,
      height: 1.2,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    Widget chip(Widget label) => IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: overlay,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: label,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 105;
        final playbackIconSize = compact ? 20.0 : 26.0;
        final playbackPadding = compact ? 7.0 : 12.0;
        final textScaler = MediaQuery.textScalerOf(context);
        final showPreviewLabel =
            constraints.maxHeight >= textScaler.scale(30) + 70;
        final headingInset = compact ? 4.0 : 10.0;
        final headingHeight = textScaler.scale(11) * 1.2 + 8;
        final playbackRadius = playbackIconSize / 2 + playbackPadding;
        // Restrict the chip to the right of the controls when they share a row.
        final sourceSharesPlaybackRow =
            headingInset + headingHeight + 4 >
            constraints.maxHeight / 2 - playbackRadius;
        final sourceMaxWidth = sourceSharesPlaybackRow
            ? (constraints.maxWidth / 2 - playbackRadius - 20)
                  .clamp(0.0, double.infinity)
                  .toDouble()
            : double.infinity;
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: _canEdit ? _togglePlayback : null,
              child: Video(controller: _controller, controls: NoVideoControls),
            ),
            if (showPreviewLabel || sourceFormat != null)
              PositionedDirectional(
                top: headingInset,
                start: 10,
                end: 16,
                child: Wrap(
                  alignment: showPreviewLabel
                      ? WrapAlignment.spaceBetween
                      : WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (showPreviewLabel)
                      chip(
                        Text(
                          l10n.clipPreview.toUpperCase(),
                          style: chipStyle.copyWith(letterSpacing: 0.7),
                        ),
                      ),
                    if (sourceFormat != null)
                      Semantics(
                        label: l10n.sourceVideoFormat(sourceFormat),
                        excludeSemantics: true,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: sourceMaxWidth),
                          child: chip(
                            Text(
                              sourceFormat,
                              style: chipStyle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (constraints.maxHeight >= textScaler.scale(14) + 24)
              PositionedDirectional(
                end: 16,
                bottom: 10,
                child: chip(
                  StreamBuilder<Duration>(
                    stream: _player.stream.position,
                    initialData: _player.state.position,
                    builder: (context, snapshot) => Text(
                      l10n.playbackPosition(
                        timecode(
                          _bounded(
                            snapshot.data ?? Duration.zero,
                            Duration.zero,
                            video.duration,
                          ),
                        ),
                        timecode(video.duration),
                      ),
                      style: chipStyle,
                    ),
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
                    size: playbackIconSize,
                    padding: playbackPadding,
                    borderRadius: BorderRadius.circular(12),
                    background: overlay,
                    hoverColor: foreground.withValues(alpha: 0.16),
                    tooltip: playing
                        ? l10n.pausePlaybackShortcut
                        : l10n.playSegmentShortcut,
                    onTap: _canEdit ? _togglePlayback : null,
                    iconWidget: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: foreground,
                      size: playbackIconSize,
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _timeline(VideoInfo video, Duration position) {
    final theme = Theme.of(context);
    final l10n = _l10n;
    final buttonRadius = BorderRadius.circular(8);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            Text(
              l10n.clipTimeline,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (_previewError != null)
              Text(
                l10n.playbackPosition(
                  timecode(position),
                  timecode(video.duration),
                ),
                style: _timeStyle.copyWith(color: theme.textColorSecondary),
              ),
            Wrap(
              spacing: 4,
              children: [
                CustomButton(
                  style: CustomButtonStyle.secondary,
                  onTap: _canEdit ? () => _setStart(position) : null,
                  prefixIcon: Icons.first_page,
                  text: l10n.setStartHere,
                ),
                CustomButton(
                  style: CustomButtonStyle.secondary,
                  onTap: _canEdit ? () => _setEnd(position) : null,
                  prefixIcon: Icons.last_page,
                  text: l10n.setEndHere,
                ),
                RippleIcon(
                  size: 16,
                  borderRadius: buttonRadius,
                  tooltip: l10n.wholeClip,
                  onTap: _canEdit ? _resetRange : null,
                  iconWidget: Icon(
                    Icons.refresh,
                    size: 17,
                    color: theme.textColorPrimary,
                  ),
                ),
              ],
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 6, 9, 2),
          child: ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final tick in [
                  Duration.zero,
                  video.duration ~/ 2,
                  video.duration,
                ])
                  Flexible(
                    child: Text(
                      timecode(
                        tick,
                        showMilliseconds:
                            video.duration < const Duration(seconds: 3),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _timeStyle.copyWith(
                        color: theme.textColorSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ClipTimeline(
          duration: video.duration,
          minimumRange: _minimumClip,
          start: _start,
          end: _end,
          position: position,
          thumbnails: _frames,
          enabled: _canEdit,
          onStart: _setStart,
          onEnd: _setEnd,
          onSeek: _seekOnTimeline,
          onPreviewStart: () => _previewTrimBoundary(_start),
          onPreviewEnd: () => _previewTrimBoundary(
            _bounded(_end - const Duration(seconds: 2), _start, _end),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              Text(
                l10n.selectionRange(timecode(_start), timecode(_end)),
                style: _timeStyle.copyWith(color: theme.colorScheme.secondary),
              ),
              Text(
                l10n.segmentDuration(timecode(_end - _start)),
                style: _timeStyle.copyWith(color: theme.textColorSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _exportPanel() {
    final theme = Theme.of(context);
    final l10n = _l10n;
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 4,
                children: [
                  Text(
                    l10n.videoCodec,
                    style: TextStyle(
                      color: theme.textColorSecondary,
                      fontSize: 12,
                    ),
                  ),
                  ListenerMenu<VideoCodec>(
                    tooltip: l10n.videoCodec,
                    onSelected: _canEdit
                        ? (codec) => setState(() => _codec = codec)
                        : null,
                    items: [
                      ListenerMenuItem(
                        value: VideoCodec.hevc,
                        checked: _codec == VideoCodec.hevc,
                        label: l10n.hevcCodec,
                      ),
                      ListenerMenuItem(
                        value: VideoCodec.avc,
                        checked: _codec == VideoCodec.avc,
                        label: l10n.avcCodec,
                      ),
                    ],
                    label: _codec == VideoCodec.hevc
                        ? l10n.hevcCodec
                        : l10n.avcCodec,
                  ),
                  Text(
                    l10n.exportFileProfile,
                    style: TextStyle(
                      color: theme.textColorSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 190),
              child: CustomButton(
                style: CustomButtonStyle.primary,
                onTap: _canEdit ? _export : null,
                prefixIcon: Icons.bolt_rounded,
                text: l10n.exportClip,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorPanel() {
    final theme = Theme.of(context);
    final errorColor = theme.colorScheme.error;
    return DecoratedBox(
      decoration: theme.cardDecoration.copyWith(
        border: Border.all(color: errorColor.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SelectableText(
          localizedFailure(_error!, _l10n),
          style: TextStyle(color: errorColor),
        ),
      ),
    );
  }

  Widget _dropOverlay() {
    final theme = Theme.of(context);
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: DecoratedBox(
          decoration: theme.cardDecoration.copyWith(
            color: theme.surfaceSecondary.withValues(alpha: 0.96),
            border: Border.all(color: theme.borderActive),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.file_download_outlined,
                  color: theme.accentColor,
                  size: 44,
                ),
                const SizedBox(height: 9),
                Text(
                  _l10n.dropVideoHere,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
