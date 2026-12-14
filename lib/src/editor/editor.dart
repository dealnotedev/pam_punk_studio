import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/app_settings.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/preview_volume_control.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../app/ui/workspace_toolbar.dart';
import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../export/encoding_plan.dart';
import '../export/export_drawer.dart';
import '../export/export_panel.dart';
import '../export/export_result_sheet.dart';
import '../export/export_session.dart';
import '../export/export_speed.dart';
import '../gallery/gallery_hover_playback.dart';
import '../gallery/gameplay_recording_library.dart';
import '../gallery/highlights_gallery.dart';
import '../gallery/highlights_gallery_controller.dart';
import '../gallery/missing_clip_search.dart';
import '../gallery/missing_clip_search_dialog.dart';
import '../gallery/missing_clips_controller.dart';
import '../media/timeline_thumbnails.dart';
import '../media/video_engine.dart';
import '../platform/windows/windows_image_clipboard.dart';
import '../platform/windows/windows_recycle_bin.dart';
import '../tiktok/client.dart';
import '../tiktok/export_options.dart';
import 'clip_catalog_controller.dart';
import 'clip_rating_control.dart';
import 'clip_tag_bar.dart';
import 'clip_tags_dialog.dart';
import 'clip_timeline.dart';
import 'clip_workspace.dart';
import 'editor_view_model.dart';
import 'preview_playback_controls.dart';
import 'preview_speed_control.dart';
import 'preview_viewport.dart';
import 'timeline_timecodes.dart';
import 'trim_controls.dart';

const _timeStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

typedef _RelinkTarget = ({String path, ClipFileKey? expectedKey});

Duration _displayPosition(Duration position, Duration duration) {
  if (position.isNegative) return Duration.zero;
  if (position > duration) return duration;
  return position;
}

class ClipEditor extends StatefulWidget {
  const ClipEditor({super.key, required this.settings, this.initialSource});

  final AppSettings settings;
  final String? initialSource;

  @override
  State<ClipEditor> createState() => _ClipEditorState();
}

class _ClipEditorState extends State<ClipEditor> {
  final _selectedClip = ValueNotifier<String?>(null);
  final _catalogStore = ClipRatingStore();
  late final _catalog = ClipCatalogController(
    prepare: ClipRatingSource.fromVideo,
    readMetadata: _catalogStore.readMetadata,
    toggleRating: _catalogStore.toggleRating,
    saveTags: _catalogStore.saveTags,
  );
  final _galleryPreviewAudio = GalleryPreviewAudio();
  late final _settings = widget.settings;
  late final _recordingGallery = HighlightsGalleryController(
    library: RecordingLibrary(
      exportDirectory: VideoEngine.exportDirectory,
      settings: _settings,
    ),
  );
  late final _missingClips = MissingClipsController(
    annotatedClips: _catalogStore.annotatedClips,
    scanUpdates: _recordingGallery.scanUpdates,
    clearRecycled: _catalogStore.clearRecycled,
    backfillCreationTimes: _catalogStore.backfillCreationTimes,
  );
  late final Player _player;
  late final VideoController _controller;
  late final EditorViewModel _viewModel;
  late final StreamSubscription<EditorState> _editorUpdates;
  late final AppLifecycleListener _lifecycle;

  VideoEngine? _engine;
  HardwareSupport? _hardware;
  ExportSession? _exportSession;
  bool _exportOpen = false;
  ExportProfile _profile = ExportProfile.discord;
  TikTokCrop? _tikTokCrop;
  VideoInfo? _draftSource;
  TikTokDraft _draft = TikTokDraft();
  int _postRevision = 0;
  bool _startingExport = false;
  bool _copyingFrame = false;
  Completer<void>? _gpuDetectionWait;
  bool _exiting = false;
  bool _dragging = false;
  Future<bool>? _pendingRecycle;
  int? _busyMissingClipId;

  bool get _exporting => _exportSession != null;
  bool get _busy =>
      _viewModel.state.current.loading ||
      _exporting ||
      _startingExport ||
      _busyMissingClipId != null ||
      _exiting;
  bool get _canEdit => _viewModel.state.current.video != null && !_busy;
  bool get _gpuUnavailable => _hardware != null && _hardware?.encoder == null;
  ExportSpeed get _effectiveExportSpeed =>
      _gpuUnavailable ? ExportSpeed.quality : _settings.exportSpeed.value;
  bool get _gpuDetectionPending =>
      _effectiveExportSpeed == ExportSpeed.fast && _hardware == null;

  /// Hardware encoders share rate control, so a fast plan made before
  /// detection finishes uses NVENC as a stand-in. The engine encodes with
  /// the detected encoder.
  HevcEncoder get _plannedEncoder => switch (_effectiveExportSpeed) {
    ExportSpeed.quality => HevcEncoder.x265,
    ExportSpeed.fast => _hardware?.encoder ?? HevcEncoder.nvenc,
  };

  ExportPlan? _exportPlan(VideoInfo video, Duration duration) =>
      _profile.planFor(video, duration, _plannedEncoder, crop: _tikTokCrop);

  @override
  void initState() {
    super.initState();
    _settings.exportSpeed.addListener(_onExportSpeedChanged);
    _player = Player();
    _controller = VideoController(_player);
    _viewModel = EditorViewModel(
      playback: _MediaKitEditorPlayback(_player),
      probe: (path) async {
        final engine = await _loadEngine();
        if (!mounted) throw StateError('The editor is closed.');
        return engine.probe(path);
      },
      loadThumbnails:
          (
            video, {
            required cancellation,
            required previousFrames,
            required onFrames,
          }) async {
            final engine = await _loadEngine();
            await loadTimelineThumbnails(
              video.duration,
              cancellation: cancellation,
              previousFrames: previousFrames,
              readFrame: (position) => engine.thumbnail(
                video.path,
                position: position,
                codec: video.videoCodec,
                cancellation: cancellation,
              ),
              onFrames: onFrames,
            );
          },
      isBlocked: () => _exporting || _exiting,
    );
    _editorUpdates = _viewModel.state.changes.listen((_) {
      if (!mounted) return;
      final editorState = _viewModel.state.current;
      if (!identical(_draftSource, editorState.video)) {
        _draft.dispose();
        _draft = TikTokDraft();
        _draftSource = editorState.video;
        _exportOpen = false;
      }
      _selectedClip.value = editorState.selectedPath;
      _catalog.select(editorState.video);
      setState(() {});
    });
    _lifecycle = AppLifecycleListener(
      onResume: _missingClips.refresh,
      onExitRequested: () async {
        _exiting = true;
        await _exportSession?.cancel();
        await _pendingRecycle?.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        );
        await Future.wait([
          _catalog.pendingWrite,
          _catalogStore.pendingWrite,
          _settings.pendingWrite,
        ]);
        return AppExitResponse.exit;
      },
    );
    unawaited(_loadCatalogRatings());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final source = widget.initialSource;
      if (mounted && source != null) {
        unawaited(_load(source));
      } else if (mounted) {
        unawaited(_warmUpGallery());
      }
    });
  }

  @override
  void dispose() {
    _settings.exportSpeed.removeListener(_onExportSpeedChanged);
    final session = _exportSession;
    if (session != null) {
      // Notify the dialog outside the widget tree's disposal phase.
      scheduleMicrotask(() => unawaited(session.cancel()));
    }
    _selectedClip.dispose();
    _draft.dispose();
    _catalog.dispose();
    _missingClips.dispose();
    unawaited(_closeCatalogStore());
    _galleryPreviewAudio.dispose();
    _recordingGallery.dispose();
    _lifecycle.dispose();
    unawaited(_editorUpdates.cancel());
    _viewModel.dispose();
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _closeCatalogStore() async {
    try {
      await _catalog.pendingWrite;
      await _catalogStore.close();
    } catch (error) {
      debugPrint('Could not close the clip catalog database: $error');
    }
  }

  Future<void> _loadCatalogRatings() async {
    try {
      await _catalogStore.ensureOpen();
    } catch (error) {
      if (mounted && !_exiting) {
        debugPrint('Could not load clip catalog ratings: $error');
      }
    }
  }

  Future<void> _rateClip(int stars) async {
    if (!_canEdit) return;
    final saved = await _catalog.rate(stars);
    if (mounted && !saved) _notify(context.l10n.clipRatingSaveFailed);
  }

  Future<void> _editClipTags(VideoInfo video) async {
    if (!_canEdit || !identical(video, _viewModel.state.current.video)) return;
    final state = _catalog.value;
    if (state.loading || state.saving || state.loadFailed) return;
    await showClipTagsDialog(
      context,
      tags: state.tags,
      loadSuggestions: _catalogStore.readTagSuggestions,
      onSave: (tags) => _catalog.saveTags(video, tags),
    );
  }

  Future<VideoEngine> _loadEngine() async {
    if (_engine case final engine?) return engine;
    final engine = await VideoEngine.discover();
    if (mounted && _engine == null) {
      setState(() => _engine = engine);
      unawaited(_detectHardware(engine));
    }
    return _engine ?? engine;
  }

  Future<void> _detectHardware(VideoEngine engine) async {
    final hardware = await engine.hardware;
    if (mounted) setState(() => _hardware = hardware);
  }

  void _onExportSpeedChanged() {
    setState(() {});
    // Quality needs no GPU encoder, so a pending export can start right away.
    if (_settings.exportSpeed.value == ExportSpeed.quality) {
      final wait = _gpuDetectionWait;
      _gpuDetectionWait = null;
      wait?.complete();
    }
  }

  Future<void> _setExportSpeed(ExportSpeed speed) async {
    try {
      await _settings.setExportSpeed(speed);
    } catch (_) {
      // The choice still applies to this session if it cannot be saved.
    }
  }

  String? _fastUnavailableReason(AppLocalizations l10n) {
    final hardware = _hardware;
    if (hardware == null || hardware.encoder != null) return null;
    return hardware.issue == HardwareIssue.nvidiaDriverOutdated
        ? l10n.exportSpeedDriverOutdated
        : l10n.exportSpeedNoGpu;
  }

  Future<void> _warmUpGallery() async {
    try {
      await _loadEngine();
    } catch (_) {
      // A missing FFmpeg is reported when a video is opened.
    }
  }

  Future<void> _pickVideo() async {
    if (_busy) return;
    final source = await _selectVideoFile();
    if (source != null && mounted) await _load(source.path);
  }

  Future<XFile?> _selectVideoFile({String? confirmButtonText}) => openFile(
    confirmButtonText: confirmButtonText,
    acceptedTypeGroups: [
      XTypeGroup(
        label: context.l10n.videoFileType,
        extensions: HighlightsGallery.videoExtensions,
      ),
    ],
  );

  Future<void> _locateMissingClip(CatalogClip clip) =>
      _relinkMissingClip(clip, () async {
        final file = await _selectVideoFile(
          confirmButtonText: context.l10n.highlightsLocateMissingClip,
        );
        return file == null ? null : (path: file.path, expectedKey: null);
      });

  Future<void> _searchMissingClip(CatalogClip clip) => _relinkMissingClip(
    clip,
    () async {
      final match = await _findMissingClipInFolder(clip);
      return match == null ? null : (path: match.path, expectedKey: match.key);
    },
  );

  Future<MissingClipMatch?> _findMissingClipInFolder(CatalogClip clip) async {
    final l10n = context.l10n;
    try {
      final folder = await getDirectoryPath(
        confirmButtonText: l10n.highlightsSearchMissingClipFolder,
      );
      if (folder == null || !mounted || _exiting) return null;
      final directory = Directory(folder);
      final matches = await searchMissingClipFolder(
        directory,
        clip,
        isCancelled: () => !mounted || _exiting,
      );
      if (!mounted || _exiting) return null;
      if (matches.isEmpty) {
        _notify(l10n.highlightsSearchMissingClipNoMatches);
        return null;
      }
      final strongMatches = matches
          .where((match) => match.sameName && match.sameModifiedTime)
          .toList(growable: false);
      if (strongMatches.length == 1) return strongMatches.single;
      return await chooseMissingClipMatch(context, directory, matches);
    } catch (error) {
      debugPrint('Could not search for a missing clip: $error');
      if (mounted && !_exiting) _notify(l10n.highlightsSearchMissingClipError);
      return null;
    }
  }

  Future<void> _relinkMissingClip(
    CatalogClip clip,
    Future<_RelinkTarget?> Function() selectTarget,
  ) => _updateMissingClip(clip, () async {
    final l10n = context.l10n;
    try {
      final target = await selectTarget();
      if (target == null || !mounted || _exiting) return;
      final engine = await _loadEngine();
      final source = await ClipRatingSource.fromVideo(
        await engine.probe(target.path),
      );
      if (!mounted || _exiting) return;
      if (target.expectedKey case final expected?
          when expected != source.fileKey) {
        _notify(l10n.highlightsSearchMissingClipChanged);
        return;
      }
      await _catalogStore.relink(clip, source);
      if (!mounted || _exiting) return;
      await _reloadSelectedCatalog({clip.key.pathKey, source.pathKey});
      if (mounted && !_exiting) _notify(l10n.highlightsMissingClipRelinked);
    } on CatalogRelinkConflict {
      if (mounted && !_exiting) {
        _notify(l10n.highlightsMissingClipRelinkConflict);
      }
    } catch (error) {
      debugPrint('Could not relink a missing clip: $error');
      if (mounted && !_exiting) {
        _notify(l10n.highlightsMissingClipRelinkError);
      }
    } finally {
      if (mounted && !_exiting) _missingClips.refresh();
    }
  });

  Future<void> _removeMissingClip(
    CatalogClip clip,
  ) => _updateMissingClip(clip, () async {
    final l10n = context.l10n;
    final name = File(clip.path).uri.pathSegments.last;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.highlightsRemoveMissingClipTitle),
        content: Text(l10n.highlightsRemoveMissingClipPrompt(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.highlightsRemoveMissingClip),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _exiting) return;
    try {
      await _catalogStore.removeFromCatalog(clip);
      if (!mounted || _exiting) return;
      await _reloadSelectedCatalog({clip.key.pathKey});
      if (mounted && !_exiting) _notify(l10n.highlightsMissingClipRemoved);
    } catch (error) {
      debugPrint('Could not remove a missing clip from the catalog: $error');
      if (mounted && !_exiting) _notify(l10n.highlightsMissingClipRemoveError);
    }
  });

  Future<void> _updateMissingClip(
    CatalogClip clip,
    Future<void> Function() update,
  ) async {
    if (_busy) return;
    setState(() => _busyMissingClipId = clip.id);
    try {
      await update();
    } finally {
      if (mounted) setState(() => _busyMissingClipId = null);
    }
  }

  Future<void> _reloadSelectedCatalog(Set<String> pathKeys) async {
    final path = _viewModel.state.current.video?.path;
    if (path != null && pathKeys.contains(clipPathKey(path))) {
      await _catalog.reload();
    }
  }

  Future<void> _load(String path) async {
    if (_busy) return;
    _dragging = false;
    await _viewModel.loadClip(path);
  }

  Future<void> _returnToGallery() async {
    if (!_canEdit) return;
    _dragging = false;
    final error = await _viewModel.returnToGallery();
    if (mounted && error != null) {
      final l10n = context.l10n;
      _notify(l10n.previewStopFailed(localizedFailure(error, l10n)));
    }
  }

  Future<void> _recycleVideo(
    String path,
    Future<void> Function() releasePreview, {
    String? replacementPath,
  }) async {
    if (_busy) return;
    final filename = File(path).uri.pathSegments.last;
    var catalogUpdateFailed = false;
    try {
      final recycled = await _viewModel.recycleClip(path, () async {
        await releasePreview();
        if (!mounted || _exiting) {
          throw StateError('The editor is closed.');
        }
        final stat = await File(path).stat();
        if (!mounted || _exiting) throw StateError('The editor is closed.');
        final key = clipFileKey(path, stat.size, stat.modified);
        _missingClips.beginRecycle(key);
        final pending = _pendingRecycle = _moveClipToRecycleBin(path, key);
        try {
          catalogUpdateFailed = !await pending;
        } finally {
          _pendingRecycle = null;
          if (mounted) _missingClips.finishRecycle(key);
        }
      }, replacementPath: replacementPath);
      if (mounted && !_exiting && recycled) {
        final l10n = context.l10n;
        _notify(
          catalogUpdateFailed
              ? l10n.highlightsRecycleCatalogError
              : l10n.videoRecycled(filename),
        );
      }
    } catch (error) {
      if (!mounted || _exiting) return;
      final l10n = context.l10n;
      _notify(l10n.videoRecycleFailed(filename, localizedFailure(error, l10n)));
    }
  }

  Future<bool> _moveClipToRecycleBin(String path, ClipFileKey key) async {
    await recycleVideoFile(path);
    if (mounted) _recordingGallery.removeRecycledClip(path);
    try {
      await _catalogStore.markRecycled(key);
      return true;
    } catch (error) {
      debugPrint('Could not mark the recycled clip in the catalog: $error');
      return false;
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changePreviewVolume([double? volume]) async {
    final error = await (volume == null
        ? _viewModel.toggleMute()
        : _viewModel.setVolume(volume));
    if (mounted && error != null) {
      final l10n = context.l10n;
      _notify(l10n.previewVolumeChangeFailed(localizedFailure(error, l10n)));
    }
  }

  Future<void> _changePreviewSpeed(double rate) async {
    final error = await _viewModel.setPlaybackRate(rate);
    if (mounted && error != null) {
      final l10n = context.l10n;
      _notify(
        l10n.previewPlaybackSpeedChangeFailed(localizedFailure(error, l10n)),
      );
    }
  }

  Future<void> _copyPreviewFrame() async {
    if (!_canEdit || _player.state.playing || _copyingFrame) return;
    setState(() => _copyingFrame = true);
    try {
      final frame = await _viewModel.capturePausedFrame();
      if (!mounted || _exiting || frame == null) return;
      await WindowsImageClipboard.writePng(frame);
      if (mounted && !_exiting) _notify(context.l10n.previewFrameCopied);
    } catch (error) {
      debugPrint('Could not copy the current frame: $error');
      if (mounted && !_exiting) _notify(context.l10n.previewCopyFrameFailed);
    } finally {
      if (mounted && !_exiting) setState(() => _copyingFrame = false);
    }
  }

  void _setExportOpen(bool open) {
    if (!_canEdit) return;
    setState(() => _exportOpen = open);
  }

  Future<void> _export([TikTokSubmission? submission]) async {
    final engine = _engine;
    final selection = _viewModel.state.current;
    if (_busy ||
        !_exportOpen ||
        selection.video == null ||
        (_profile == ExportProfile.tiktok) != (submission != null) ||
        engine == null) {
      return;
    }
    final profile = _profile;
    final crop = _tikTokCrop;
    if (_gpuDetectionPending) {
      // GPU detection normally finishes during startup. Wait for it rather
      // than encoding a fast export on the CPU. Choosing Quality ends the
      // wait.
      final wait = _gpuDetectionWait = Completer<void>();
      setState(() => _startingExport = true);
      final hardware = await Future.any<HardwareSupport?>([
        engine.hardware,
        wait.future.then((_) => null),
      ]);
      if (identical(_gpuDetectionWait, wait)) _gpuDetectionWait = null;
      if (!mounted) return;
      setState(() {
        _hardware ??= hardware;
        _startingExport = false;
      });
    }
    final state = _viewModel.state.current;
    final video = state.video;
    if (_busy || video == null || _profile != profile) return;
    // Never apply a post request to a different selection after GPU detection.
    if (submission != null &&
        (!identical(video, selection.video) ||
            _tikTokCrop != crop ||
            state.start != selection.start ||
            state.end != selection.end ||
            state.previewError != null)) {
      return;
    }
    final start = state.start;
    final end = state.end;
    final plan = _exportPlan(video, end - start);
    if (plan == null) return;
    final session = ExportSession.forClip(
      engine: engine,
      video: video,
      start: start,
      end: end,
      plan: plan,
      outputDirectory: VideoEngine.exportDirectory,
      prepare: _viewModel.prepareForExport,
    );
    _viewModel.clearError();
    setState(() => _exportSession = session);
    try {
      final dialog = showExportSheet(
        context,
        session: session,
        postBuilder: submission == null
            ? null
            : (file, close) => TikTokPostPanel.upload(
                submission: submission,
                file: file,
                onBack: close,
              ),
      );
      unawaited(session.start());
      final cancelled = await dialog;
      if (mounted && cancelled == true) {
        _notify(context.l10n.conversionCanceled);
      }
    } finally {
      await session.cancel();
      if (mounted) {
        setState(() {
          _exportSession = null;
          if (submission != null) _postRevision++;
        });
      }
      session.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _viewModel.state.current;
    final video = state.video;
    final openingPath = state.openingPath;
    final showEditor = video != null || openingPath != null;
    final error = state.error;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
            unawaited(_pickVideo()),
        const SingleActivator(LogicalKeyboardKey.space): () =>
            unawaited(_viewModel.togglePlayback()),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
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
                _notify(context.l10n.dropSupportedVideo);
              } else {
                unawaited(_load(file.path));
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipWorkspace(
                  exportOpen: _exportOpen && openingPath == null,
                  exportPanel: video == null || openingPath != null
                      ? null
                      : _exportDrawer(video),
                  gallery: HighlightsGallery(
                    enabled: !_busy,
                    showRatedSort: !showEditor,
                    showMissingClipActions: !showEditor,
                    previewAudio: _galleryPreviewAudio,
                    homeNotice: !showEditor && error != null
                        ? _errorPanel(error)
                        : null,
                    selection: _selectedClip,
                    loadCover: _engine?.highlightCover,
                    ratings: _catalogStore.ratings,
                    catalogClipPaths: _catalogStore.catalogClipPaths,
                    tags: _catalogStore.tags,
                    missingClips: _missingClips,
                    onLocateMissingClip: (clip) =>
                        unawaited(_locateMissingClip(clip)),
                    onSearchMissingClip: (clip) =>
                        unawaited(_searchMissingClip(clip)),
                    onRemoveMissingClip: (clip) =>
                        unawaited(_removeMissingClip(clip)),
                    busyMissingClipId: _busyMissingClipId,
                    controller: _recordingGallery,
                    onRecycleClip: Platform.isWindows && !_busy
                        ? _recycleVideo
                        : null,
                    onPickVideo: _pickVideo,
                    onOpen: (path) => unawaited(_load(path)),
                  ),
                  editorBuilder: showEditor
                      ? (split) => _editorWorkspace(
                          video,
                          openingPath: openingPath,
                          split: split,
                        )
                      : null,
                ),
                if (_dragging && !_busy) _dropOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editorWorkspace(
    VideoInfo? video, {
    required String? openingPath,
    required bool split,
  }) {
    final path = openingPath ?? video!.path;
    final filename = File(path).uri.pathSegments.last;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 420;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WorkspaceToolbar(
              child: ValueListenableBuilder<ClipCatalogState>(
                valueListenable: _catalog,
                builder: (context, state, _) => _clipHeading(
                  filename,
                  video: openingPath == null ? video : null,
                  compact: compact,
                  split: split,
                  state: state,
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  16,
                  compact ? 8 : 12,
                  12,
                  12,
                ),
                child: openingPath != null
                    ? _openingEditor(openingPath)
                    : _editor(video!),
              ),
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
                  context.l10n.openingVideo(name),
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
        // Leave room for the speed and volume rows in a short preview.
        final minimumPreviewHeight =
            PreviewSpeedControl.heightFor(MediaQuery.textScalerOf(context)) +
            28 +
            16;
        final minimumPlayerHeight = _viewModel.state.current.error == null
            ? minimumPreviewHeight
            : minimumPreviewHeight * 4 / 3;
        final panelHeightBudget =
            (constraints.maxHeight - minimumPlayerHeight - gap).clamp(
              0.0,
              constraints.maxHeight,
            );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _playerPane(video)),
            SizedBox(height: gap),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: panelHeightBudget),
              child: SingleChildScrollView(
                primary: false,
                child: _playbackPane(video),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _playerPane(VideoInfo video) {
    final theme = Theme.of(context);
    final state = _viewModel.state.current;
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
                color: state.previewError != null
                    ? theme.inputBackground
                    : const Color(0xFF0D0D23),
                child: _preview(video),
              ),
            ),
          ),
        ),
        if (state.error case final error?)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SingleChildScrollView(
                primary: false,
                child: _errorPanel(error),
              ),
            ),
          ),
      ],
    );
  }

  Widget _clipHeading(
    String filename, {
    required VideoInfo? video,
    required bool compact,
    required bool split,
    required ClipCatalogState state,
  }) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final buttonRadius = BorderRadius.circular(7);
    final title = Semantics(
      header: true,
      child: Text(
        filename,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: theme.textColorPrimary,
          fontWeight: FontWeight.w800,
          fontStyle: FontStyle.italic,
          fontSize: compact ? 15 : 18,
          height: 1.15,
        ),
      ),
    );
    final canEditMetadata =
        _canEdit && !state.loading && !state.saving && !state.loadFailed;
    final rating = state.loadFailed
        ? Align(
            widthFactor: 1,
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _canEdit ? _catalog.retry : null,
              child: Text(l10n.clipCatalogRetry),
            ),
          )
        : ClipRatingControl(
            key: ValueKey(video),
            rating: state.rating,
            loading: state.loading,
            onRate: canEditMetadata ? _rateClip : null,
          );
    return Row(
      children: [
        RippleIcon(
          size: 19,
          padding: 9,
          borderRadius: buttonRadius,
          background: theme.surfaceTertiary,
          tooltip: split ? null : l10n.backToGallery,
          onTap: _canEdit ? _returnToGallery : null,
          iconWidget: PunkIcon(
            split ? PunkGlyph.close : PunkGlyph.arrowBack,
            semanticLabel: split ? l10n.closeEditor : null,
            size: 19,
            color: theme.textColorPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: video == null
              ? title
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final inlineRating =
                        constraints.maxWidth >= 380 &&
                        MediaQuery.textScalerOf(context).scale(14) <= 19;
                    final tags = ClipTagBar(
                      key: ValueKey(video),
                      tags: state.tags,
                      onEdit: canEditMetadata
                          ? () => unawaited(_editClipTags(video))
                          : null,
                    );
                    final details = Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [title, const SizedBox(height: 2), tags],
                    );
                    if (inlineRating) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(child: details),
                          const SizedBox(width: 12),
                          rating,
                        ],
                      );
                    }
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [details, rating],
                    );
                  },
                ),
        ),
        if (video != null && !_exportOpen) ...[
          const SizedBox(width: 12),
          ExportButton(onTap: _canEdit ? () => _setExportOpen(true) : null),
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
            final position = _displayPosition(
              _viewModel.state.current.precisePosition ??
                  snapshot.data ??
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
    final l10n = context.l10n;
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
    final error = _viewModel.state.current.previewError;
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
            PunkIcon(
              PunkGlyph.warning,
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
    final l10n = context.l10n;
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
        final headingInset = compact ? 4.0 : 10.0;
        final headingHeight = PreviewSpeedControl.heightFor(textScaler);
        final playbackRadius = playbackIconSize / 2 + playbackPadding;
        // Leave space in the middle when the play button shares this row.
        final headingSharesPlaybackRow =
            headingInset + headingHeight + 4 >
            constraints.maxHeight / 2 - playbackRadius;
        final headingMaxWidth = math.max(
          0.0,
          constraints.maxWidth / 2 -
              20 -
              (headingSharesPlaybackRow ? playbackRadius : 0),
        );
        Widget preview(bool playing) => Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: _canEdit ? _viewModel.togglePlayback : null,
              child: PreviewViewport(
                available: constraints.biggest,
                sourceSize: video.frameSize,
                crop: _exportOpen && _profile == ExportProfile.tiktok
                    ? _tikTokCrop
                    : null,
                child: Video(
                  controller: _controller,
                  controls: NoVideoControls,
                ),
              ),
            ),
            PositionedDirectional(
              top: headingInset,
              start: 10,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: headingMaxWidth),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: StreamBuilder<double>(
                    stream: _player.stream.rate,
                    initialData: _player.state.rate,
                    builder: (context, snapshot) => PreviewSpeedControl(
                      rate: snapshot.data ?? _player.state.rate,
                      onChanged: _canEdit ? _changePreviewSpeed : null,
                      background: overlay,
                      foreground: foreground,
                    ),
                  ),
                ),
              ),
            ),
            if (sourceFormat != null)
              PositionedDirectional(
                top: headingInset,
                end: 16,
                child: Semantics(
                  label: l10n.sourceVideoFormat(sourceFormat),
                  excludeSemantics: true,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: headingMaxWidth),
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
                          _displayPosition(
                            _viewModel.state.current.precisePosition ??
                                snapshot.data ??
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
            PositionedDirectional(
              start: 10,
              bottom: compact ? 4 : 10,
              child: StreamBuilder<double>(
                stream: _player.stream.volume,
                initialData: _player.state.volume,
                builder: (context, snapshot) {
                  final volume = (snapshot.data ?? _player.state.volume).clamp(
                    0.0,
                    100.0,
                  );
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PreviewVolumeControl(
                        value: volume,
                        onChanged: _canEdit ? _changePreviewVolume : null,
                        onToggleMute: _canEdit ? _changePreviewVolume : null,
                        background: overlay,
                        foreground: foreground,
                      ),
                      if (_canEdit)
                        PreviewCopyFrameButton(
                          playing: playing,
                          onCopyFrame: _copyingFrame ? null : _copyPreviewFrame,
                          background: overlay,
                          foreground: foreground,
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
        return StreamBuilder<bool>(
          stream: _player.stream.playing,
          initialData: _player.state.playing,
          builder: (context, snapshot) => PreviewPlaybackControls(
            playing: snapshot.data ?? false,
            onTogglePlayback: _canEdit ? _viewModel.togglePlayback : null,
            iconSize: playbackIconSize,
            padding: playbackPadding,
            background: overlay,
            foreground: foreground,
            child: preview(snapshot.data ?? false),
          ),
        );
      },
    );
  }

  Widget _timeline(VideoInfo video, Duration position) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final state = _viewModel.state.current;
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
            if (state.previewError != null)
              Text(
                l10n.playbackPosition(
                  timecode(position),
                  timecode(video.duration),
                ),
                style: _timeStyle.copyWith(color: theme.textColorSecondary),
              ),
            TrimControls(
              onSetStart: _canEdit ? () => _viewModel.setStart(position) : null,
              onSetEnd: _canEdit ? () => _viewModel.setEnd(position) : null,
              onReset: _canEdit ? _viewModel.resetRange : null,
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
          key: ValueKey(video.path),
          duration: video.duration,
          frameRate: video.averageFrameRate,
          minimumRange: state.minimumClip,
          start: state.start,
          end: state.end,
          position: position,
          thumbnails: state.frames,
          enabled: _canEdit,
          onStart: _viewModel.setStart,
          onEnd: _viewModel.setEnd,
          onSeek: _viewModel.seekOnTimeline,
          onStep: _viewModel.stepTimelinePosition,
          onPreviewStart: _viewModel.previewStart,
          onPreviewEnd: _viewModel.previewEnd,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 12, 9, 0),
          child: TimelineTimecodes(
            key: ValueKey(video.path),
            duration: video.duration,
            minimumRange: state.minimumClip,
            start: state.start,
            end: state.end,
            position: position,
            enabled: _canEdit,
            onStart: _viewModel.setStart,
            onEnd: _viewModel.setEnd,
            onSeek: _viewModel.seekPrecisely,
          ),
        ),
      ],
    );
  }

  Widget _exportDrawer(VideoInfo video) {
    final state = _viewModel.state.current;
    final duration = state.end - state.start;
    final client = TikTokClient.shared;
    final plan = _exportPlan(video, duration);
    return ExportDrawer(
      video: video,
      frames: state.frames,
      start: state.start,
      end: state.end,
      profile: _profile,
      tikTokAvailable: client != null,
      tikTokCrop: _tikTokCrop,
      onTikTokCropChanged: _canEdit
          ? (crop) => setState(() => _tikTokCrop = crop)
          : null,
      onProfileChanged: _canEdit
          ? (profile) => setState(() => _profile = profile)
          : null,
      onClose: _canEdit ? () => _setExportOpen(false) : null,
      child: ExportPanel(
        plan: plan,
        speed: _effectiveExportSpeed,
        encoderLabel: _gpuDetectionPending
            ? context.l10n.exportEncoderPending
            : null,
        fastUnavailableReason: _fastUnavailableReason(context.l10n),
        onSpeedChanged: _exporting ? null : _setExportSpeed,
        onExport: _canEdit ? _export : null,
        starting: _startingExport,
        postOptionsBuilder: _profile == ExportProfile.tiktok
            ? (enabled) => AbsorbPointer(
                absorbing: _startingExport || _exporting,
                child: TikTokExportOptions(
                  key: ValueKey(_postRevision),
                  settings: _settings,
                  client: client!,
                  draft: _draft,
                  duration: duration,
                  onPost: enabled && _canEdit && state.previewError == null
                      ? _export
                      : null,
                ),
              )
            : null,
      ),
    );
  }

  Widget _errorPanel(Object error) {
    final theme = Theme.of(context);
    final errorColor = theme.colorScheme.error;
    return DecoratedBox(
      decoration: theme.cardDecoration.copyWith(
        border: Border.all(color: errorColor.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SelectableText(
          localizedFailure(error, context.l10n),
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
                PunkIcon(
                  PunkGlyph.download,
                  color: theme.accentColor,
                  size: 44,
                ),
                const SizedBox(height: 9),
                Text(
                  context.l10n.dropVideoHere,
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

final class _MediaKitEditorPlayback implements EditorPlayback {
  const _MediaKitEditorPlayback(this._player);

  final Player _player;

  @override
  Duration get position => _player.state.position;

  @override
  Stream<Duration> get positions => _player.stream.position;

  @override
  Stream<String> get errors => _player.stream.error;

  @override
  bool get isPlaying => _player.state.playing;

  @override
  double get volume => _player.state.volume;

  @override
  Future<Uint8List?> captureFrame() async {
    if (isPlaying) return null;
    if (_player.platform case final NativePlayer backend) {
      // mpv reports a settled frame after opening the source or seeking.
      final wait = Stopwatch()..start();
      while (await backend.getProperty('seeking') != 'no') {
        if (isPlaying || wait.elapsed >= const Duration(seconds: 2)) {
          return null;
        }
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    }
    if (isPlaying) return null;
    return _player.screenshot(format: 'image/png');
  }

  @override
  Future<void> open(String path) => _player.open(Media(path), play: true);

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);
}
