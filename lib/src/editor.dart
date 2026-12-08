import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../l10n/app_localizations.dart';
import 'clip_timeline.dart';
import 'desktop_header.dart';
import 'highlights_gallery.dart';
import 'listener_ui/buttons.dart';
import 'listener_ui/menu.dart';
import 'listener_ui/ripple_icon.dart';
import 'listener_ui/themes.dart';
import 'localized_failure.dart';
import 'video_engine.dart';
import 'windows_sharing.dart';

const _timeStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

enum _SeekPlayback { pause, preserve, play }

enum _ShareStatus {
  discordOpened,
  fileCopied,
  dragFromFolder,
  attachFromFolder,
}

class ClipEditor extends StatefulWidget {
  const ClipEditor({
    super.key,
    this.initialSource,
    this.initialDiscordMode = false,
    this.customFrame = false,
  });

  final String? initialSource;
  final bool initialDiscordMode;
  final bool customFrame;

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
  EncodeProgress? _progress;
  File? _output;
  String? _lastSource;
  Object? _error;
  Object? _previewError;
  _ShareStatus? _shareStatus;
  String? _highlightsFolder;
  List<Uint8List?> _frames = const [];
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  ({Duration position, _SeekPlayback playback})? _requestedSeek;
  Future<void>? _seekWork;
  VideoCodec _codec = VideoCodec.hevc;
  bool _loading = false;
  bool _exporting = false;
  bool _openingShare = false;
  bool _cancelling = false;
  bool _dragging = false;
  bool _viaDiscord = false;
  bool _lastSourceViaDiscord = false;
  bool _menuEnabled = false;
  bool _changingSettings = false;
  bool _playPastOutPoint = false;

  bool get _controlsLocked => _exporting || _openingShare || _changingSettings;
  bool get _busy => _loading || _controlsLocked;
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
    unawaited(_readExplorerSetting());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final source = widget.initialSource;
      if (mounted && source != null) {
        unawaited(_load(source, viaDiscord: widget.initialDiscordMode));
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

  Future<void> _readExplorerSetting() async {
    try {
      final enabled = await WindowsSharing.contextMenuEnabled();
      if (mounted && !_changingSettings) setState(() => _menuEnabled = enabled);
    } catch (_) {
      // The user can retry in Settings.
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

  Future<void> _load(String path, {bool viaDiscord = false}) async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _lastSource = path;
      _lastSourceViaDiscord = viaDiscord;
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
        _viaDiscord = viaDiscord;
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
    _output = null;
    _error = null;
    _previewError = null;
    _shareStatus = null;
    _progress = null;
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
      _lastSourceViaDiscord = false;
      _viaDiscord = false;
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

  Future<void> _selectTools() async {
    final directory = await getDirectoryPath(
      confirmButtonText: _l10n.chooseFfmpegFolder,
    );
    if (!mounted || directory == null || _busy) return;
    setState(() => _changingSettings = true);
    var retry = false;
    try {
      final engine = await VideoEngine.discover(directory: directory);
      if (!mounted) return;
      setState(() => _engine = engine);
      retry = _video == null && _lastSource != null;
      if (!retry) _notify(_l10n.ffmpegToolsFound);
    } catch (error) {
      if (mounted) _notify(localizedFailure(error, _l10n));
    } finally {
      if (mounted) setState(() => _changingSettings = false);
    }
    if (mounted && retry) {
      await _load(_lastSource!, viaDiscord: _lastSourceViaDiscord);
    }
  }

  Future<void> _toggleExplorerMenu() async {
    final choice = !_menuEnabled;
    setState(() => _changingSettings = true);
    try {
      await WindowsSharing.setContextMenuEnabled(
        choice,
        label: _l10n.sendViaDiscord,
      );
      if (!mounted) return;
      setState(() => _menuEnabled = choice);
      final l10n = _l10n;
      _notify(choice ? l10n.explorerMenuEnabled : l10n.explorerMenuDisabled);
    } catch (error) {
      if (mounted) {
        final l10n = _l10n;
        _notify(l10n.explorerMenuUpdateFailed(localizedFailure(error, l10n)));
      }
    } finally {
      if (mounted) setState(() => _changingSettings = false);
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
    final directory = Directory('$home\\Videos\\Lina');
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
    setState(() {
      _exporting = true;
      _cancelling = false;
      _output = null;
      _progress = null;
      _error = null;
      _shareStatus = null;
    });
    File? output;
    try {
      await _seekWork;
      if (!mounted) return;
      if (_player.state.playing) await _player.pause();
      final path = await _nextOutputPath(video);
      if (!mounted) return;
      if (_cancelling) throw const EncodeCancelled();
      final job = engine.encode(
        video: video,
        start: _start,
        end: _end,
        outputPath: path,
        codec: _codec,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      _job = job;
      output = await job.result;
      if (mounted) setState(() => _output = output);
    } on EncodeCancelled {
      if (mounted) _notify(_l10n.conversionCanceled);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      _job = null;
      if (mounted) {
        setState(() {
          _exporting = false;
          _cancelling = false;
        });
      }
    }
    if (mounted && output != null && _viaDiscord) await _share(output);
  }

  void _cancel() {
    setState(() => _cancelling = true);
    _job?.cancel();
  }

  Future<void> _share(File output) async {
    if (_busy) return;
    setState(() {
      _openingShare = true;
      _shareStatus = null;
    });
    try {
      final handoff = await WindowsSharing.prepareDiscordShare(output.path);
      if (!mounted) return;
      final _ShareStatus status;
      if (handoff.copiedFile) {
        status = handoff.openedDiscord
            ? _ShareStatus.discordOpened
            : _ShareStatus.fileCopied;
      } else {
        status = _ShareStatus.dragFromFolder;
      }
      setState(() => _shareStatus = status);
    } catch (_) {
      if (mounted) {
        setState(() {
          _shareStatus = _ShareStatus.attachFromFolder;
        });
      }
    } finally {
      if (mounted) setState(() => _openingShare = false);
    }
  }

  Future<void> _reveal(File output) async {
    try {
      await WindowsSharing.revealFile(output.path);
    } catch (error) {
      if (mounted) {
        final l10n = _l10n;
        _notify(l10n.outputFolderOpenFailed(localizedFailure(error, l10n)));
      }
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
                      backgroundColor: theme.surfaceSecondary,
                      child: SafeArea(child: _gallery()),
                    )
                  : null,
              body: DropTarget(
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
                    Column(
                      children: [
                        _toolbar(
                          showDrawer: showDrawer,
                          compact: layout.maxWidth < 540,
                        ),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.all(wide ? 16 : 12),
                            child: !showEditor
                                ? _galleryHome()
                                : Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (wide) ...[
                                        SizedBox(
                                          width: 288,
                                          child: DecoratedBox(
                                            decoration: theme.cardDecoration,
                                            child: _gallery(),
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                      ],
                                      Expanded(
                                        child: RepaintBoundary(
                                          child: openingPath != null
                                              ? _openingEditor(openingPath)
                                              : _editor(video!),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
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
            decoration: theme.cardDecoration,
            child: _gallery(showGrid: true),
          ),
        ),
      ],
    );
  }

  Widget _gallery({bool showGrid = false}) {
    final enabled = showGrid ? !_busy : !_controlsLocked;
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
      onPickVideo: showGrid && enabled ? _pickVideo : null,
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

  Widget _toolbar({required bool showDrawer, required bool compact}) {
    final theme = Theme.of(context);
    final l10n = _l10n;
    final radius = BorderRadius.circular(8);
    return DesktopHeader(
      customFrame: widget.customFrame,
      actions: [
        if (_video != null) ...[
          if (compact)
            RippleIcon(
              size: 16,
              borderRadius: radius,
              tooltip: l10n.backToGallery,
              onTap: _controlsLocked ? null : _returnToGallery,
              iconWidget: Icon(
                Icons.arrow_back,
                size: 16,
                color: theme.textColorPrimary,
              ),
            )
          else
            CustomButton(
              style: CustomButtonStyle.secondary,
              text: l10n.backToHighlights,
              prefixIcon: Icons.arrow_back,
              onTap: _controlsLocked ? null : _returnToGallery,
            ),
          const SizedBox(width: 6),
        ],
        if (showDrawer)
          RippleIcon(
            size: 16,
            borderRadius: radius,
            tooltip: l10n.highlightsTitle,
            onTap: () => _scaffold.currentState?.openEndDrawer(),
            iconWidget: Icon(
              Icons.video_library_outlined,
              size: 16,
              color: theme.textColorPrimary,
            ),
          ),
        if (compact)
          RippleIcon(
            size: 16,
            borderRadius: radius,
            tooltip: l10n.openVideoTooltip,
            onTap: _controlsLocked ? null : _pickVideo,
            iconWidget: Icon(
              Icons.folder_open_outlined,
              size: 16,
              color: theme.textColorPrimary,
            ),
          )
        else
          CustomButton(
            style: CustomButtonStyle.secondary,
            onTap: _controlsLocked ? null : _pickVideo,
            prefixIcon: Icons.folder_open_outlined,
            text: l10n.openVideo,
            tooltip: l10n.openVideoShortcut,
          ),
        const SizedBox(width: 6),
        ListenerMenu<String>(
          tooltip: l10n.settings,
          icon: Icons.settings_outlined,
          onSelected: _controlsLocked
              ? null
              : (item) {
                  if (_busy) return;
                  if (item == 'ffmpeg') {
                    unawaited(_selectTools());
                  } else if (item == 'explorer') {
                    unawaited(_toggleExplorerMenu());
                  }
                },
          items: [
            ListenerMenuItem(
              value: 'ffmpeg',
              label: l10n.chooseFfmpegFolderMenu,
            ),
            ListenerMenuItem(
              checked: _menuEnabled,
              value: 'explorer',
              label: l10n.explorerSendViaDiscord,
            ),
          ],
        ),
      ],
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
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (constraints.maxHeight >= 64) ...[
                  Text(
                    File(video.path).uri.pathSegments.last,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textColorPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Expanded(
                  flex: 3,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ColoredBox(
                      color: _previewError != null
                          ? theme.inputBackground
                          : const Color(0xFF101216),
                      child: _preview(),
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
          },
        ),
      ),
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

  Widget _preview() {
    final theme = Theme.of(context);
    final error = _previewError;
    if (error == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _canEdit ? _togglePlayback : null,
        child: Video(controller: _controller, controls: NoVideoControls),
      );
    }
    final l10n = _l10n;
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
          ],
        ),
      ),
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
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreamBuilder<bool>(
                  stream: _player.stream.playing,
                  initialData: _player.state.playing,
                  builder: (context, snapshot) {
                    final playing = snapshot.data ?? false;
                    return RippleIcon(
                      size: 16,
                      borderRadius: buttonRadius,
                      background: theme.accentSubtle,
                      tooltip: playing
                          ? l10n.pausePlaybackShortcut
                          : l10n.playSegmentShortcut,
                      onTap: _canEdit && _previewError == null
                          ? _togglePlayback
                          : null,
                      iconWidget: playing
                          ? Icon(
                              Icons.pause,
                              color: theme.accentColor,
                              size: 17,
                            )
                          : ImageIcon(
                              const AssetImage(
                                'assets/listener_ui/ic_play_white_16dp.png',
                              ),
                              color: theme.accentColor,
                              size: 16,
                            ),
                    );
                  },
                ),
                const SizedBox(width: 10),
                Text(
                  l10n.playbackPosition(
                    timecode(position),
                    timecode(video.duration),
                  ),
                  style: _timeStyle.copyWith(color: theme.textColorPrimary),
                ),
              ],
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
        const SizedBox(height: 4),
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
                style: _timeStyle.copyWith(color: theme.accentColor),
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
    final output = _output;
    final progress = _progress;
    final shareStatus = _shareStatus;
    return DecoratedBox(
      decoration: theme.cardDecoration,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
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
                    const SizedBox(width: 12),
                    Text(
                      l10n.exportFileProfile,
                      style: TextStyle(
                        color: theme.textColorSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                if (_exporting)
                  CustomButton(
                    style: CustomButtonStyle.secondary,
                    onTap: _cancelling ? null : _cancel,
                    prefixIcon: Icons.close,
                    text: l10n.cancel,
                  )
                else
                  CustomButton(
                    style: CustomButtonStyle.primary,
                    onTap: _canEdit ? _export : null,
                    prefixIcon: _viaDiscord
                        ? Icons.send_outlined
                        : Icons.save_outlined,
                    text: _viaDiscord ? l10n.convertForDiscord : l10n.convert,
                  ),
              ],
            ),
            if (_exporting) ...[
              const SizedBox(height: 9),
              LinearProgressIndicator(
                value: progress?.overallFraction,
                semanticsLabel: l10n.conversionProgress,
                backgroundColor: theme.accentSubtle,
                color: theme.accentColor,
                minHeight: 4,
                borderRadius: BorderRadius.circular(3),
              ),
              const SizedBox(height: 7),
              Text(
                _encodingStatus(l10n, progress),
                style: _timeStyle.copyWith(color: theme.textColorSecondary),
              ),
            ],
            if (!_exporting && output != null) ...[
              const SizedBox(height: 6),
              const Divider(),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    color: theme.positiveColor,
                    size: 17,
                  ),
                  Text(
                    File(output.path).uri.pathSegments.last,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  CustomButton(
                    style: CustomButtonStyle.secondary,
                    onTap: () => _reveal(output),
                    text: l10n.openFolder,
                  ),
                  CustomButton(
                    style: CustomButtonStyle.secondary,
                    loading: _openingShare,
                    onTap: _openingShare ? null : () => _share(output),
                    text: _openingShare
                        ? l10n.openingDiscord
                        : l10n.openDiscord,
                  ),
                ],
              ),
              if (shareStatus != null)
                Text(switch (shareStatus) {
                  _ShareStatus.discordOpened => l10n.discordFileCopied,
                  _ShareStatus.fileCopied => l10n.discordFileCopiedOpenChat,
                  _ShareStatus.dragFromFolder => l10n.discordDragExport,
                  _ShareStatus.attachFromFolder => l10n.discordAttachExport,
                }, style: TextStyle(color: theme.textColorSecondary)),
            ],
          ],
        ),
      ),
    );
  }

  String _encodingStatus(AppLocalizations l10n, EncodeProgress? progress) {
    if (_cancelling) return l10n.stoppingFfmpeg;
    if (progress == null) return l10n.startingFfmpeg;
    final summary = l10n.encodingProgress(
      progress.pass,
      (progress.overallFraction * 100).floor(),
      progress.attempt - 1,
    );
    final speed = progress.speed;
    return speed == null
        ? summary
        : l10n.encodingProgressWithSpeed(summary, speed);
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
