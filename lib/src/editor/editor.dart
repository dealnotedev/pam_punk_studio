import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart' show PunkProgressBar;

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/app_settings.dart';
import '../app/preview_quality.dart';
import '../app/ui/buttons.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/preview_volume_control.dart';
import '../app/ui/punk_dialog.dart';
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
import '../export/frame_interpolation.dart';
import '../gallery/gallery_hover_playback.dart';
import '../gallery/gameplay_recording_library.dart';
import '../gallery/highlights_gallery.dart';
import '../gallery/highlights_gallery_controller.dart';
import '../gallery/library_history.dart';
import '../gallery/missing_clip_removal_dialog.dart';
import '../gallery/missing_clip_results_dialog.dart';
import '../gallery/missing_clip_search.dart';
import '../gallery/missing_clips_controller.dart';
import '../gallery/recording_move.dart';
import '../media/frame_grid.dart';
import '../media/video_engine.dart';
import '../phone_transfer/phone_transfer_dialog.dart';
import '../phone_transfer/phone_transfer_session.dart';
import '../platform/windows/windows_image_clipboard.dart';
import '../platform/windows/windows_recycle_bin.dart';
import '../tiktok/client.dart';
import '../tiktok/export_options.dart';
import 'clip_catalog_controller.dart';
import 'clip_playback_panel.dart';
import 'clip_rating_control.dart';
import 'clip_tag_bar.dart';
import 'control_letter.dart';
import 'clip_tags_dialog.dart';
import 'clip_timeline.dart';
import 'clip_workspace.dart';
import 'crop_controls.dart';
import 'crop_overlay.dart';
import 'effects/effect_drawer.dart';
import 'effects/effect_focus_overlay.dart';
import 'effects/effect_frame.dart';
import 'effects/effect_kind.dart';
import 'effects/effect_preview.dart';
import 'editing_timeline.dart';
import 'editing_workspace.dart';
import 'editor_shortcuts.dart';
import 'editor_view_model.dart';
import 'fun/fun_library.dart';
import 'fun/fun_preset.dart';
import 'library_failure.dart';
import 'missing_clip_operations.dart';
import 'preview_monitor.dart';
import 'preview_playback_controls.dart';
import 'preview_quality_control.dart';
import 'preview_speed_control.dart';
import 'preview_viewport.dart';
import 'project_dialogs.dart';
import 'project_export.dart';
import 'source_audio_button.dart';
import 'source_player.dart';
import 'sounds/sound_drawer.dart';
import 'sounds/sound_library.dart';
import 'sounds/sound_preview.dart';
import 'sounds/sound_source.dart';
import 'sounds/sound_track.dart';
import 'stickers/sticker_library.dart';
import 'stickers/sticker_pack.dart';
import 'stickers/sticker_source.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';
import 'text/caption_drawer.dart';
import 'text/caption_export.dart';
import 'text/caption_overlay.dart';
import 'text/caption_store.dart';
import 'text/caption_timeline.dart' show releaseLayerFocus;
import 'time/time_drawer.dart';
import 'time/time_edit.dart';
import 'time/time_edit_monitor.dart';
import 'time/time_insertion_notice.dart';
import 'time/time_map.dart';
import 'timeline_frame_reader.dart';
import 'timeline_header.dart';
import 'timeline_position.dart';
import 'timeline_timecodes.dart';
import 'trim_controls.dart';
import 'video_clock.dart';

const _timeStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

enum _MissingBatchStage { searching, relinking, deleting }

EditorTool _toolFor(Caption layer) => layer.isTime
    ? EditorTool.time
    : layer.isEffect
    ? EditorTool.effects
    : layer.isSound
    ? EditorTool.sounds
    : layer.isSticker
    ? EditorTool.stickers
    : EditorTool.text;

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

class _UnsavedVideoEdits implements Exception {
  const _UnsavedVideoEdits();
}

class _ClipEditorState extends State<ClipEditor> {
  final _catalogStore = ClipRatingStore();
  late final _libraryHistory = LibraryHistory(
    catalog: _catalogStore,
    exportDirectory: VideoEngine.exportDirectory,
    applyProjects: _projectStore.applySnapshot,
  );
  late final _catalog = ClipCatalogController(
    prepare: ClipRatingSource.fromVideo,
    readMetadata: _catalogStore.readMetadata,
    toggleRating: _catalogStore.toggleRating,
    saveTags: _catalogStore.saveTags,
  );
  final _galleryPreviewAudio = GalleryPreviewAudio();
  late final _settings = widget.settings;
  late final _recordingGallery = HighlightsGalleryController(
    loadInitialHistory: _libraryHistory.loadInitial,
    library: RecordingLibrary(
      exportDirectory: VideoEngine.exportDirectory,
      settings: _settings,
    ),
  );
  late final _missingClips = MissingClipsController(
    annotatedClips: _catalogStore.annotatedClips,
    projectSources: _projectStore.projectSources,
    scanUpdates: _recordingGallery.scanUpdates,
    clearRecycled: (clip) async {
      await _catalogStore.clearRecycled(clip);
      await _projectStore.refreshProjects(clip.key);
    },
    backfillCreationTimes: _catalogStore.backfillCreationTimes,
  );
  late final SourcePlayer _player;
  late final PreviewMonitor _monitor;
  late final EditorViewModel _viewModel;
  late final StreamSubscription<EditorState> _editorUpdates;
  late final AppLifecycleListener _lifecycle;

  VideoEngine? _engine;
  HardwareSupport? _hardware;
  ExportSession? _exportSession;
  PhoneTransferSession? _phoneTransfer;
  bool _sendingSavedExport = false;
  final _stickers = StickerLibrary(builtIns: stickerPack);
  final _fun = FunLibrary();
  SoundLibrary? _sounds;
  late final SoundPreview _audio;
  final _timeEdits = TimeEditMonitor();
  Stream<Duration> get _positions => _player.displayPositions;
  late final _timelinePositions = _positions.map(_resultPosition);
  Duration get _monitorPosition => _player.position;
  bool get _isPlaying => _player.isPlaying;
  List<Caption> get _visibleLayers => _player.editedLayers;
  Future<void>? _openingAudio;
  List<Caption> _soundLayers = const [];
  Map<String, SoundSource> get _sources => _sounds?.playable ?? const {};
  Set<String> _activeStickers = const {};
  late final _projectStore = CaptionStore(database: _catalogStore.database);
  ProjectLoadState _lastLoad = ProjectLoadState.closed;
  late final _captions =
      CaptionController(
          store: _projectStore,
          onFailure: _captionFailure,
          loadStickers: _restoreStickers,
          loadSounds: _restoreSounds,
        )
        ..addListener(_followSelection)
        ..addListener(_timingChanged)
        ..addListener(_syncStickerMedia)
        ..addListener(_syncFraming);
  bool _importing = false;
  final _textFocus = FocusNode();
  bool _editing = false;
  bool _previewExpanded = false;
  bool _exportOpen = false;
  EditorTool? _tool;
  bool _inspecting = false;
  bool _composingPreset = false;
  int? _typingLayer;
  int _toolRequest = 0;
  bool _warnedAboutEffects = false;
  bool _warnedAboutAudio = false;
  ExportProfile _profile = ExportProfile.discord;
  AudioFormat _audioFormat = AudioFormat.mp3;
  final _framing = CropController();
  VideoInfo? _draftSource;
  TikTokDraft _draft = TikTokDraft();
  int _postRevision = 0;
  bool _startingExport = false;
  bool _copyingFrame = false;
  Completer<void>? _gpuDetectionWait;
  bool _exiting = false;
  bool _dragging = false;
  Future<void>? _pendingFileOperation;
  bool _savingRecordingDetails = false;
  String? _movingFileName;
  List<CatalogClip> _busyMissingClips = const [];
  _MissingBatchStage? _missingBatchStage;
  late final _missingOperations = MissingClipOperations(
    catalog: _catalogStore,
    projects: _projectStore,
    hasUnsavedEdits: _captions.hasUnsavedEdits,
    isCancelled: () => !mounted || _exiting,
  );

  bool get _exporting => _exportSession != null;
  bool get _busy =>
      _viewModel.state.current.loading ||
      _importing ||
      _exporting ||
      _sendingSavedExport ||
      _startingExport ||
      _savingRecordingDetails ||
      _busyMissingClips.isNotEmpty ||
      _exiting;
  bool get _canEdit =>
      _viewModel.state.current.video != null && !_busy && !_captions.loading;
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

  ExportPlan? _exportPlan(VideoInfo video, TimeMap clock) => _profile.planFor(
    video,
    clock.duration,
    _plannedEncoder,
    crop: _framing.applied,
    audioFormat: _audioFormat,
    sourceMuted:
        _captions.sourceMuted ||
        (_profile == ExportProfile.audio &&
            clock.plan?.hasOriginalAudio == false),
    addedSound:
        _captions.ready &&
        _soundLayers.any((layer) => audible(layer) && clock.includes(layer)),
  );

  FrameInterpolation? _interpolationFor(
    VideoInfo video,
    TimeMap clock,
    ExportPlan? plan,
  ) {
    final timing = clock.plan;
    if (!_captions.ready ||
        plan == null ||
        plan.isAudioOnly ||
        timing == null ||
        video.requiresColorConversion ||
        !timing.canInterpolate(
          sourceFps: video.samplingFrameRate,
          outputFps: plan.frameRate,
        )) {
      return null;
    }
    return _settings.frameInterpolation.value;
  }

  void _audioUnavailable() {
    if (!mounted || _exiting || _warnedAboutAudio) return;
    _warnedAboutAudio = true;
    final video = _draftSource;
    final l10n = context.l10n;
    _notify(
      switch (_player.audioFailure) {
        AudioFailure.decode => l10n.previewDecodeFailed,
        AudioFailure.worker => l10n.previewWorkerFailed,
        _ => l10n.previewDeviceFailed,
      },
      retry: () {
        if (!mounted || _exiting || !identical(video, _draftSource)) return;
        _warnedAboutAudio = false;
        _player.retryAudio();
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _framing.addListener(_cropChanged);
    _settings.exportSpeed.addListener(_onExportSettingChanged);
    _settings.frameInterpolation.addListener(_onExportSettingChanged);
    _player = SourcePlayer(
      loadEngine: _loadEngine,
      onFirstFrame: (video) => unawaited(_recordView(video)),
      onPressure: (slow) => _monitor.sample(slow),
      onChanged: () {
        if (mounted && !_exiting) setState(() {});
      },
      onAudioError: _audioUnavailable,
    );
    _audio = SoundPreview(_player, () {
      if (mounted && !_exiting) _notify(context.l10n.previewAudioUnavailable);
    });
    _monitor = PreviewMonitor(
      selection: _settings.previewQuality,
      player: _player,
    );
    _viewModel = EditorViewModel(
      playback: _player,
      openProject: _openProject,
      probe: (path) async {
        final engine = await _loadEngine();
        if (!mounted) throw StateError('The editor is closed.');
        return engine.probe(path);
      },
      readThumbnailBatch: (video, positions, cancellation) =>
          readTimelineFrames(
            video,
            positions,
            cancellation,
            ffmpeg: _engine!.ffmpegPath,
          ),
      readThumbnail: (video, position, cancellation) => _engine!.thumbnail(
        video.path,
        position: position,
        codec: video.videoCodec,
        cancellation: cancellation,
      ),
      isBlocked: () => _exporting || _exiting,
      confirmLeave: _leaveClip,
    );
    _editorUpdates = _viewModel.state.changes.listen((_) {
      if (!mounted) return;
      final editorState = _viewModel.state.current;
      _syncFraming();
      _catalog.select(editorState.video);
      setState(() {});
    });
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _missingClips.refresh();
        unawaited(_libraryHistory.refresh());
      },
      onExitRequested: _requestExit,
    );
    unawaited(_libraryHistory.refreshExports());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final source = widget.initialSource;
      if (mounted && source != null) {
        unawaited(_load(source));
      } else if (mounted) {
        unawaited(_warmUpGallery());
      }
    });
  }

  Future<AppExitResponse> _requestExit() async {
    if (_exiting || !mounted) return AppExitResponse.cancel;
    _captions.cancelGesture();
    setState(() => _exiting = true);
    var closing = false;
    try {
      final l10n = context.l10n;
      final transferring = _phoneTransfer?.value.active ?? false;
      if ((_exporting || transferring) &&
          !await confirmPunkAction(
            context,
            title: l10n.projectCancelJob,
            message: transferring
                ? l10n.projectCancelTransferPrompt
                : l10n.projectCancelJobPrompt,
            action: l10n.projectCloseAnyway,
            destructive: true,
          )) {
        return AppExitResponse.cancel;
      }
      if (!mounted || !await saveProjectsBeforeExit(context, _captions)) {
        return AppExitResponse.cancel;
      }
      _audio.stop();
      await _phoneTransfer?.cancel();
      await _player.stop();
      await _exportSession?.cancel();
      await _pendingFileOperation;
      await Future.wait([
        _catalog.pendingWrite,
        _catalogStore.pendingWrite,
        _settings.pendingWrite,
        _stickers.pendingWrite,
        if (_sounds != null) _sounds!.pendingWrite,
        _fun.pendingWrite,
      ]);
      closing = true;
      return AppExitResponse.exit;
    } finally {
      if (!closing && mounted) {
        setState(() => _exiting = false);
        _syncFraming();
      }
    }
  }

  @override
  void dispose() {
    _settings.exportSpeed.removeListener(_onExportSettingChanged);
    _settings.frameInterpolation.removeListener(_onExportSettingChanged);
    _phoneTransfer?.dispose();
    _phoneTransfer = null;
    final session = _exportSession;
    if (session != null) {
      // Notify the dialog outside the widget tree's disposal phase.
      scheduleMicrotask(() => unawaited(session.cancel()));
    }
    _framing.dispose();
    _textFocus.dispose();
    _audio.dispose();
    _monitor.dispose();
    _captions.dispose();
    _stickers.dispose();
    _draft.dispose();
    _catalog.dispose();
    _missingClips.dispose();
    _libraryHistory.dispose();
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
      await _pendingFileOperation;
      await _catalog.pendingWrite;
      await _captions.pendingWrite;
      await _catalogStore.close();
    } catch (error) {
      debugPrint('Could not close the clip catalog database: $error');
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

  Future<VideoInfo> _probeRecording(String path) async =>
      (await _loadEngine()).probe(path);

  /// A card can be a different file from the one in the editor. Resolve its
  /// version at save time, including after a long-lived tag dialog.
  Future<void> _saveRecordingDetails(
    GameplayRecordingClip clip,
    Future<void> Function(ClipRatingSource source) save, {
    bool reloadEditor = true,
  }) async {
    if (_busy) throw StateError('The editor is busy.');
    setState(() => _savingRecordingDetails = true);
    try {
      await _withPendingFileOperation(() async {
        await _catalog.pendingWrite;
        final current = _viewModel.state.current.video;
        final video = current != null && _captions.sourceKey == clip.fileKey
            ? current
            : await _probeRecording(clip.path);
        final source = await ClipRatingSource.fromVideo(video);
        if (source.fileKey != clip.fileKey) throw const RecordingChanged();
        await save(source);
        if (mounted && reloadEditor) {
          await _reloadSelectedCatalog({source.pathKey});
        }
      });
    } finally {
      if (mounted) setState(() => _savingRecordingDetails = false);
    }
  }

  Future<void> _editRecordingTags(GameplayRecordingClip clip) =>
      showClipTagsDialog(
        context,
        tags: _catalogStore.tags.value[clip.fileKey] ?? const [],
        loadSuggestions: _catalogStore.readTagSuggestions,
        onSave: (tags) => _saveRecordingDetails(clip, (source) async {
          await _catalogStore.saveTags(source, tags, markViewed: false);
        }),
      );

  Future<void> _setRecordingViewed(
    GameplayRecordingClip clip,
    bool viewed,
  ) async {
    try {
      await _saveRecordingDetails(
        clip,
        (source) => _libraryHistory.setViewed(source, viewed),
        reloadEditor: false,
      );
    } catch (error) {
      if (!mounted) return;
      _notify(
        error is RecordingChanged
            ? context.l10n.videoMoveChanged
            : context.l10n.videoHistoryFailed,
      );
    }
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

  void _onExportSettingChanged() {
    setState(() {});
    // Quality needs no GPU encoder, so a pending export can start right away.
    if (_settings.exportSpeed.value == ExportSpeed.quality) {
      final wait = _gpuDetectionWait;
      _gpuDetectionWait = null;
      wait?.complete();
    }
  }

  Future<void> _setPreviewQuality(PreviewQuality quality) async {
    try {
      await _settings.setPreviewQuality(quality);
    } catch (_) {
      if (!mounted || _exiting || _settings.previewQuality.value != quality) {
        return;
      }
      _notify(
        context.l10n.previewQualitySaveFailed,
        retry: () {
          if (mounted &&
              !_exiting &&
              _settings.previewQuality.value == quality) {
            unawaited(_setPreviewQuality(quality));
          }
        },
      );
    }
  }

  Future<void> _setExportSpeed(ExportSpeed speed) async {
    try {
      await _settings.setExportSpeed(speed);
    } catch (_) {
      // The choice still applies to this session if it cannot be saved.
    }
  }

  Future<void> _setInterpolation(FrameInterpolation value) async {
    try {
      await _settings.setFrameInterpolation(value);
    } catch (_) {
      // Like export speed, the choice still applies to this session.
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
        extensions: gameplayRecordingVideoExtensions,
      ),
    ],
  );

  Future<void> _locateMissingClip(CatalogClip clip) =>
      _updateMissingClips([clip], () async {
        final l10n = context.l10n;
        try {
          final file = await _selectVideoFile(
            confirmButtonText: l10n.highlightsLocateMissingClip,
          );
          if (file == null || !mounted || _exiting) return;
          final engine = await _loadEngine();
          final source = await ClipRatingSource.fromVideo(
            await engine.probe(file.path),
          );
          if (!mounted || _exiting) return;
          await Future.wait([_captions.flush(), _catalog.pendingWrite]);
          if (!mounted || _exiting) return;
          if (_captions.hasUnsavedEdits(clip.key) ||
              _captions.hasUnsavedEdits(source.fileKey)) {
            _notify(l10n.projectUnsaved);
            return;
          }
          await _withPendingFileOperation(() async {
            await _missingOperations.relink(clip, source);
            await _projectStore.refreshProjects();
          });
          await _refreshRelinkedClips({clip.key: source.fileKey});
          await _showMissingResults(
            total: 1,
            relinked: [(path: source.path, key: source.fileKey)],
          );
        } on FormatException {
          if (mounted && !_exiting) _notify(l10n.projectRelinkIncompatible);
        } catch (error) {
          debugPrint('Could not relink a missing clip: $error');
          if (mounted && !_exiting) {
            _notify(l10n.highlightsMissingClipRelinkError);
          }
        } finally {
          if (mounted && !_exiting) _missingClips.refresh();
        }
      });

  Future<bool> _searchMissingClips(List<CatalogClip> clips) async {
    var completed = false;
    await _updateMissingClips(clips, () async {
      final l10n = context.l10n;
      try {
        final folder = await getDirectoryPath(
          confirmButtonText: l10n.highlightsSearchMissingClipFolder,
        );
        if (folder == null || !mounted || _exiting) return;
        final directory = Directory(folder);
        setState(() => _missingBatchStage = _MissingBatchStage.searching);
        bool cancelled() =>
            !mounted ||
            _exiting ||
            _missingBatchStage != _MissingBatchStage.searching;
        final matches = await findMissingClipsInFolder(
          directory,
          clips,
          isCancelled: cancelled,
        );
        if (cancelled() || !mounted) return;
        setState(() => _missingBatchStage = _MissingBatchStage.relinking);
        final relinked = await _relinkMatches(clips, matches.automatic);
        await _showMissingResults(
          total: clips.length,
          relinked: relinked,
          choices: {for (final clip in clips) clip: ?matches.choices[clip.key]},
        );
        completed = true;
      } catch (error) {
        debugPrint('Could not search or relink missing clips: $error');
        if (!mounted || _exiting) return;
        _notify(
          _missingBatchStage == _MissingBatchStage.relinking
              ? l10n.highlightsMissingClipRelinkError
              : l10n.highlightsSearchMissingClipError,
        );
      } finally {
        if (mounted && !_exiting) _missingClips.refresh();
      }
    });
    return completed;
  }

  Future<List<MissingClipMatch>> _relinkMatches(
    List<CatalogClip> clips,
    Map<ClipFileKey, MissingClipMatch> matches,
  ) async {
    if (matches.isEmpty || !mounted || _exiting) return const [];
    await Future.wait([_captions.flush(), _catalog.pendingWrite]);
    if (!mounted || _exiting) return const [];
    final engine = await _loadEngine();
    if (!mounted || _exiting) return const [];
    final relinked = await _withPendingFileOperation(
      () => _missingOperations.relinkSelected(
        clips,
        matches,
        probe: engine.probe,
      ),
    );
    await _refreshRelinkedClips({
      for (final key in relinked) key: matches[key]!.key,
    });
    return [for (final key in relinked) matches[key]!];
  }

  Future<void> _showMissingResults({
    required int total,
    required List<MissingClipMatch> relinked,
    Map<CatalogClip, List<MissingClipMatch>> choices = const {},
  }) async {
    if (!mounted || _exiting) return;
    var projects = _projectStore.projects.value;
    if (choices.isNotEmpty) {
      try {
        projects = await _catalogStore.readProjects(
          choices.values.expand((files) => files.map((file) => file.key)),
        );
      } catch (error) {
        // Metadata is supplementary. The unique matches are already saved.
        debugPrint('Could not load project counts for search results: $error');
      }
    }
    if (!mounted || _exiting) return;
    await showMissingClipResults(
      context,
      total: total,
      relinked: relinked,
      choices: choices,
      tags: _catalogStore.tags.value,
      projects: projects,
      folderCoverage: _recordingGallery.folderCoverage,
      addFolder: _recordingGallery.addFolder,
      useFile: (clip, match) async {
        final applied = await _relinkMatches([clip], {clip.key: match});
        return applied.isNotEmpty;
      },
    );
  }

  Future<void> _removeMissingClips(List<CatalogClip> clips) =>
      _updateMissingClips(clips, () async {
        final l10n = context.l10n;
        try {
          final displayed = _projectStore.projects.value;
          final revisions = await _catalogStore.projectUpdatesForRemoval(
            clips,
            displayedProjects: displayed,
          );
          if (!mounted || _exiting) return;
          final confirmed = await confirmMissingClipsRemoval(
            context,
            clipCount: clips.length,
            projectsWithLayers: clips
                .where((clip) => displayed.containsKey(clip.key))
                .length,
            totalProjects: revisions.values.fold<int>(
              0,
              (n, entry) => n + entry.projects.length,
            ),
            hasMultipleProjects: revisions.values.any(
              (entry) => entry.projects.length > 1,
            ),
          );
          if (!confirmed || !mounted || _exiting) return;
          if (clips.length > 1) {
            setState(() => _missingBatchStage = _MissingBatchStage.deleting);
          }
          await Future.wait([_captions.flush(), _catalog.pendingWrite]);
          if (!mounted || _exiting) return;
          final removed = await _withPendingFileOperation(
            () => _missingOperations.removeSelected(clips, revisions),
          );
          if (!mounted || _exiting) return;
          await _reloadSelectedCatalog({
            for (final key in removed) key.pathKey,
          });
          if (!mounted || _exiting) return;
          final skipped = clips.length - removed.length;
          if (skipped > 0) {
            _missingClips.refresh();
            unawaited(_libraryHistory.refresh());
          }
          if (clips.length == 1) {
            _notify(
              removed.isNotEmpty
                  ? l10n.highlightsMissingClipRemoved
                  : _captions.hasUnsavedEdits(clips.single.key)
                  ? l10n.projectUnsaved
                  : l10n.highlightsMissingClipNotVerified,
            );
          } else {
            _notify(
              [
                l10n.missingDeletedCount(removed.length),
                if (skipped > 0) l10n.missingSkippedCount(skipped),
              ].join(' '),
            );
          }
        } catch (error) {
          debugPrint('Could not remove missing clips from the catalog: $error');
          if (mounted && !_exiting) {
            unawaited(_libraryHistory.refresh());
            _notify(l10n.highlightsMissingClipRemoveError);
          }
        }
      });

  Future<void> _updateMissingClips(
    List<CatalogClip> clips,
    Future<void> Function() update,
  ) async {
    if (_busy || clips.isEmpty) return;
    setState(() => _busyMissingClips = clips);
    try {
      await update();
    } finally {
      if (mounted) {
        setState(() {
          _busyMissingClips = const [];
          _missingBatchStage = null;
        });
      }
    }
  }

  Future<void> _refreshRelinkedClips(
    Map<ClipFileKey, ClipFileKey> moved,
  ) async {
    if (!mounted || _exiting || moved.isEmpty) return;
    if (moved.containsValue(_captions.sourceKey)) {
      await _captions.reloadIfChanged();
    }
    if (!mounted || _exiting) return;
    await _reloadSelectedCatalog({
      for (final key in moved.keys) key.pathKey,
      for (final key in moved.values) key.pathKey,
    });
  }

  Future<void> _reloadSelectedCatalog(Set<String> pathKeys) async {
    final path = _viewModel.state.current.video?.path;
    if (path != null && pathKeys.contains(clipPathKey(path))) {
      await _catalog.reload();
    }
  }

  Future<void> _recordView(VideoInfo video) async {
    final key = _captions.sourceKey;
    if (!mounted || key == null || !identical(video, _captions.source)) return;
    try {
      final source =
          await (_catalog.preparedSource(video) ??
              ClipRatingSource.fromVideo(video));
      if (mounted && source.fileKey == key) {
        await _libraryHistory.markViewed(source);
        final projectSource = _projectStore.projectSources.value[key];
        if (projectSource != null && projectSource.id == null) {
          await _projectStore.refreshProjects(key);
        }
      }
    } catch (error) {
      debugPrint('Could not identify the viewed recording: $error');
    }
  }

  Future<void> _load(String path) async {
    if (_busy) return;
    _dragging = false;
    await _viewModel.loadClip(path);
  }

  /// Every way out of the open clip, to another clip, the gallery or the
  /// Recycle Bin, first asks about changes that could not be saved. Then
  /// the preview leaves the edited clip.
  Future<bool> _leaveClip() async {
    if (!await confirmLeavingUnreadableChanges(context, _captions) ||
        !mounted) {
      return false;
    }
    _returnToSource(seek: false);
    return true;
  }

  Future<PreviewProject?> _openProject(VideoInfo? video) async {
    _timeEdits.reset();
    _draft.dispose();
    _draft = TikTokDraft();
    _draftSource = video;
    _monitor.open(video);
    _previewExpanded = false;
    _exportOpen = false;
    _setEditing(false);
    _warnedAboutAudio = false;
    _audio.stop();
    _activeStickers = const {};
    _stickers.retain(const {});
    _sounds?.retainArchived(const {});

    await _captions.open(video);
    if (!mounted) return null;
    final frame = _captions.framing;
    _framing.restore(frame.crop);
    if (!_captions.ready) return null;
    return PreviewProject(
      selection: _captions.timeMap,
      layers: _captions.layers,
      sounds: _sources,
      sourceMuted: _captions.sourceMuted,
    );
  }

  Future<void> _retryPreview(VideoInfo video) async {
    if (!_canEdit) return;
    final key = _captions.sourceKey;
    if (key == null) {
      await _load(video.path);
      return;
    }
    try {
      final current = await _projectStore.identify(video);
      if (!mounted || !_canEdit || !identical(video, _draftSource)) return;
      if (current != key || key != _captions.sourceKey) {
        _notify(context.l10n.projectSourceChanged);
        return;
      }
    } on FileSystemException {
      if (mounted && identical(video, _draftSource)) {
        _notify(context.l10n.previewReadError);
      }
      return;
    }
    await _viewModel.retryPreview();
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

  // Keep the catalog open until in-flight changes and notifications finish.
  Future<T> _withPendingFileOperation<T>(Future<T> Function() work) async {
    final done = Completer<void>();
    _pendingFileOperation = done.future;
    try {
      return await work();
    } finally {
      _pendingFileOperation = null;
      done.complete();
    }
  }

  // Suppress false Missing clips entries during the file move.
  Future<T> _whileMoving<T>(ClipFileKey key, Future<T> Function() work) async {
    _missingClips.beginMove(key);
    try {
      return await _withPendingFileOperation(work);
    } finally {
      if (mounted) _missingClips.finishMove(key);
    }
  }

  Future<RecordingLocation?> _moveVideo(
    RecordingLocation source,
    String folder,
    Future<void> Function() releasePreview,
  ) async {
    if (_busy) return null;
    final filename = File(source.path).uri.pathSegments.last;
    final l10n = context.l10n;
    RecordingLocation? moved;
    String? recoveryPath;
    Timer? progress;
    try {
      final completed = await _viewModel.moveClip(source.path, () async {
        await Future.wait([
          releasePreview(),
          _captions.flush(),
          _catalog.pendingWrite,
        ]);
        if (!mounted || _exiting) throw StateError('The editor is closed.');
        if (_captions.hasUnsavedEdits(source.key)) {
          throw const _UnsavedVideoEdits();
        }
        progress = Timer(const Duration(milliseconds: 400), () {
          if (!mounted || _exiting) return;
          setState(() => _movingFileName = filename);
        });
        await _whileMoving(source.key, () async {
          try {
            moved = await moveRecordingFile(source, folder, _catalogStore);
          } on RecordingRecoveryFailure catch (error) {
            // Neither location is safe to open with the original project.
            recoveryPath = error.path;
            debugPrint('Could not restore the recording: ${error.cause}');
          }
          await _refreshMovedVideo(source.path, moved?.path ?? recoveryPath!);
        });
        return moved?.path;
      });
      if (!completed || !mounted || _exiting) return null;
      if (recoveryPath case final path?) _notify(l10n.videoMoveRecovery(path));
      return moved;
    } catch (error) {
      if (!mounted || _exiting) return null;
      _updatePreviewLayers();
      _notify(switch (error) {
        PathExistsException() => l10n.videoMoveConflict(filename),
        CatalogRelinkConflict() => l10n.videoMoveCatalogConflict,
        RecordingChanged() => l10n.videoMoveChanged,
        _UnsavedVideoEdits() => l10n.videoMoveUnsaved,
        _ => l10n.videoMoveFailed(filename, localizedFailure(error, l10n)),
      });
      return null;
    } finally {
      progress?.cancel();
      if (mounted && _movingFileName != null) {
        setState(() => _movingFileName = null);
      }
    }
  }

  Future<void> _refreshMovedVideo(String source, String destination) async {
    if (!mounted) return;
    try {
      await Future.wait([
        _projectStore.refreshProjects(),
        _recordingGallery.refreshAfterMove(source, destination: destination),
        if (_isSavedExport(source) || _isSavedExport(destination))
          _libraryHistory.refreshExports(),
      ]);
    } catch (error) {
      // A failed scan must not make the editor reopen the old path.
      debugPrint('Could not refresh the gallery after moving a video: $error');
    }
  }

  bool _isSavedExport(String path) =>
      clipPathKey(File(path).parent.uri.toFilePath()) ==
      clipPathKey(_libraryHistory.exportDirectory.uri.toFilePath());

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
        catalogUpdateFailed = !await _whileMoving(
          key,
          () => _moveClipToRecycleBin(path, key),
        );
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
      // A failed file move can reopen the same recording without changing
      // the editor's selected video or triggering a project reload.
      _updatePreviewLayers();
      final l10n = context.l10n;
      _notify(l10n.videoRecycleFailed(filename, localizedFailure(error, l10n)));
    }
  }

  Future<bool> _moveClipToRecycleBin(String path, ClipFileKey key) async {
    await recycleVideoFile(path);
    if (mounted) {
      _recordingGallery.removeRecycledClip(path);
      if (_isSavedExport(path)) {
        unawaited(_libraryHistory.refreshExports());
      }
    }
    try {
      await _catalogStore.markRecycled(key);
      await _projectStore.refreshProjects(key);
      return true;
    } catch (error) {
      debugPrint('Could not mark the recycled clip in the catalog: $error');
      return false;
    }
  }

  void _notify(String message, {VoidCallback? retry}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: retry == null
              ? null
              : SnackBarAction(
                  label: context.l10n.clipTagsRetry,
                  onPressed: retry,
                ),
        ),
      );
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

  void _followSelection() {
    final layer = _captions.selected;
    if (_typingLayer != layer?.id) _typingLayer = null;
    if (!_inspecting || !mounted) return;
    if (_tool == EditorTool.fun && layer?.groupId != null) return;
    final tool = layer == null
        ? null
        : _captions.groupSelected
        ? EditorTool.fun
        : _toolFor(layer);
    if (_tool != tool) _showTool(tool, inspect: layer != null);
  }

  bool _missingSticker(Caption layer) =>
      layer.isSticker && !_stickers.sources.containsKey(layer.stickerId);

  bool _checkStickers({Duration? at}) {
    final missing = (at == null ? _captions.layers : _visibleLayers)
        .where(
          (layer) =>
              _missingSticker(layer) &&
              !layer.bypassed &&
              (at != null
                  ? layer.visibleAt(at)
                  : _selectionMap().includes(layer)),
        )
        .firstOrNull;
    if (missing == null) return true;
    _notify(context.l10n.mediaNeeded(layerName(context, missing)));
    return false;
  }

  // Undo keeps layer metadata, while full-resolution pixels are reloaded by
  // digest only when a sticker returns. An export or copy owns its painters.
  void _syncStickerMedia({bool force = false}) {
    if (!mounted ||
        _exiting ||
        !_captions.ready ||
        _copyingFrame ||
        _importing ||
        _exporting ||
        _startingExport) {
      return;
    }
    final ids = _captions.layers
        .map((l) => l.stickerId)
        .whereType<String>()
        .toSet();
    if (!force &&
        ids.length == _activeStickers.length &&
        ids.containsAll(_activeStickers)) {
      return;
    }
    final added = ids.difference(_activeStickers);
    _activeStickers = ids;
    _stickers.retain(ids);
    if (_lastLoad == ProjectLoadState.loading) return;
    if (added.isNotEmpty) unawaited(_restoreStickers(added, history: true));
  }

  Future<void> _restoreStickers(Set<String> ids, {bool history = false}) async {
    final video = _draftSource;
    var missing = false;
    // An earlier removal can still be queued behind an in-flight decode.
    if (history) await _stickers.pendingWrite;
    for (final id in ids) {
      if (!mounted || !identical(video, _draftSource)) return;
      if (history && !_activeStickers.contains(id)) continue;
      if (_stickers.sources.containsKey(id)) continue;
      try {
        await _stickers.load(id);
      } catch (error) {
        // Keep the layer editable so the user can re-import or remove it.
        missing = true;
        debugPrint('Could not restore a sticker: $error');
      }
    }
    if (mounted && identical(video, _draftSource)) {
      if (history) setState(() {});
      if (missing) _notify(context.l10n.stickerMissing);
    }
  }

  Future<void> _removeImport(String id, {required bool sound}) async {
    if (!_canEdit) return;
    final l10n = context.l10n;
    final label = sound ? _sounds?.sources[id]?.label : _stickers.labelFor(id);
    if (label == null) return;
    final approved = await confirmPunkAction(
      context,
      title: l10n.libraryRemoveTitle,
      item: PunkDialogItem(
        icon: sound ? PunkGlyph.soundFx : PunkGlyph.sticker,
        label: label,
      ),
      message: sound ? l10n.libraryClearSound : l10n.libraryClearSticker,
      action: l10n.removeAction,
      destructive: true,
    );
    if (!mounted || !approved || !_canEdit) return;
    setState(() => _importing = true);
    try {
      if (sound) {
        await _sounds!.removeImport(id);
        _sounds!.retainArchived(_captions.historySoundIds);
      } else {
        await _stickers.removeImport(id);
      }
    } on FormatException catch (error) {
      _libraryFailure(error, stickers: !sound);
    } catch (error) {
      if (mounted && !_exiting) _notify(l10n.libraryRemoveError);
    } finally {
      if (mounted) {
        setState(() => _importing = false);
        _syncStickerMedia(force: true);
      }
    }
  }

  Future<void> _updateLibrary(Future<void> operation) async {
    try {
      await operation;
    } catch (error) {
      debugPrint('Could not update sticker library: $error');
      if (mounted && !_exiting) _notify(context.l10n.stickerSaveFailed);
    }
  }

  Future<void> _addSticker({String? id}) async {
    if (!_canEdit || !_captions.ready) return;
    final video = _draftSource;
    final missing = _captions.layers.where(_missingSticker).toList();
    final l10n = context.l10n;
    setState(() => _importing = true);
    late final StickerSource source;
    try {
      if (id != null) {
        source = await _stickers.load(id);
      } else {
        final selected = await openFile(
          acceptedTypeGroups: [
            XTypeGroup(
              label: l10n.stickerTitle,
              extensions: const ['png', 'jpg', 'jpeg', 'gif', 'webp'],
            ),
          ],
        );
        if (selected == null || !mounted || _exiting) return;
        source = await _stickers.importFile(File(selected.path));
      }
    } catch (error) {
      if (mounted && !_exiting) {
        _notify(switch (error) {
          StickerImportFailure.unsupported => l10n.stickerUnsupported,
          StickerImportFailure.imageTooLarge => l10n.stickerImageTooLarge,
          StickerImportFailure.animationTooLarge =>
            l10n.stickerAnimationTooLarge,
          StickerImportFailure.fileTooLarge => l10n.stickerFileTooLarge(
            StickerLibrary.maxFileBytes >> 20,
          ),
          StickerImportFailure.memoryLimit => l10n.stickerMemoryLimit,
          StickerImportFailure.missing => l10n.stickerMissing,
          _ => l10n.stickerFailed,
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    if (!mounted || !_canEdit || !identical(video, _draftSource)) return;
    final restored = missing
        .where((layer) => layer.stickerId == source.id)
        .firstOrNull;
    if (restored != null) {
      _selectLayer(restored);
    } else {
      _addLayer(sticker: source);
    }
    _showTool(EditorTool.stickers, inspect: true);
    unawaited(_updateLibrary(_stickers.recordUse(source.id)));
  }

  Future<void> _openAudio() => _openingAudio ??= _readAudio();

  void _libraryFailure(Object error, {required bool stickers}) {
    if (!mounted || _exiting) return;
    final l10n = context.l10n;
    _notify(
      switch (error) {
        NewerLibraryException() => l10n.libraryNewer,
        FormatException() || TypeError() => l10n.libraryDamaged,
        _ => l10n.libraryReadError,
      },
      retry: () async {
        if (!mounted || _exiting) return;
        try {
          if (stickers) {
            await _stickers.open();
            if (mounted && _captions.ready) {
              await _restoreStickers(_activeStickers, history: true);
            }
          } else {
            await _openAudio();
            if (!mounted || !_captions.ready) return;
            final video = _draftSource;
            try {
              await _sounds?.restore(_captions.historySoundIds);
            } finally {
              if (mounted && !_exiting && identical(video, _draftSource)) {
                _updatePreviewLayers(force: true);
                setState(() {});
              }
            }
            return;
          }
          if (mounted) setState(() {});
        } catch (error) {
          _libraryFailure(error, stickers: stickers);
        }
      },
    );
  }

  Future<void> _readAudio() async {
    try {
      final engine = await _loadEngine();
      final library = _sounds ??= SoundLibrary(ffmpeg: engine.ffmpegPath);
      Object? failure;
      try {
        await library.open();
      } catch (error) {
        failure = error;
      }
      try {
        await _fun.open(library.sources);
      } catch (error) {
        failure ??= error;
      }
      if (failure != null) {
        _openingAudio = null;
        _libraryFailure(failure, stickers: false);
      }
    } catch (error) {
      _openingAudio = null;
      rethrow;
    }
  }

  Future<void> _restoreSounds(Set<String> ids) async {
    if (ids.isEmpty) return;
    final video = _draftSource;
    try {
      await _openAudio();
      if (mounted && identical(video, _draftSource)) {
        await _sounds?.restore(ids);
      }
    } catch (error) {
      debugPrint('Could not open sound library: $error');
      if (mounted && identical(video, _draftSource)) {
        _libraryFailure(error, stickers: false);
      }
      return;
    }
    if (mounted &&
        !_exiting &&
        identical(video, _draftSource) &&
        _openingAudio != null &&
        !ids.every(_sources.containsKey)) {
      _notify(context.l10n.soundMissing);
    }
  }

  Future<void> _importSound() async {
    if (!_canEdit || !_captions.ready) return;
    final video = _draftSource;
    final l10n = context.l10n;
    final missing = _soundLayers
        .where((l) => !_sources.containsKey(l.soundId))
        .toList();
    _audio.audition(null);
    setState(() => _importing = true);
    late final SoundSource sound;
    try {
      final chosen = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: l10n.soundTitle, extensions: const ['mp3', 'wav']),
        ],
      );
      if (chosen == null || !mounted || _exiting) return;
      await _openAudio();
      if (!mounted || _exiting) return;
      sound = await _sounds!.importFile(File(chosen.path));
    } catch (error) {
      if (mounted && !_exiting) {
        _notify(switch (error) {
          SoundImportFailure.size ||
          SoundImportFailure.duration => l10n.soundTooLarge(
            SoundLibrary.maxDuration.inSeconds,
            SoundLibrary.maxFileBytes >> 20,
          ),
          SoundImportFailure.capacity => l10n.soundLimit,
          NewerLibraryException() => l10n.libraryNewer,
          _ => l10n.soundImportFailed,
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    if (!mounted || !_canEdit || !identical(video, _draftSource)) return;
    final restored = missing.where((l) => l.soundId == sound.id).firstOrNull;
    if (restored == null) {
      _addSound(sound);
    } else {
      _updatePreviewLayers(force: true);
      _selectLayer(restored);
      _showTool(EditorTool.sounds, inspect: true);
    }
  }

  TimeMap _selectionMap() {
    final state = _viewModel.state.current;
    return _captions.timeMap.withCut(state.start, state.end);
  }

  Duration get _timelinePosition => _resultPosition(_monitorPosition);

  /// After the result plays to the end the preview rests on its last frame.
  /// Insert from the end of the cut there, so a new layer keeps its length.
  Duration _insertionPosition(TimeMap clock) =>
      _player.edited && _player.completed
      ? clock.timelineEnd
      : _timelinePosition;

  // A trim drag keeps the ruler it started with until release.
  Duration _resultPosition(Duration reported) {
    final clock = _player.editMap;
    final frozen = _trimClock;
    if (clock != null) {
      if (frozen == null || identical(frozen, clock)) {
        return clock.start + reported;
      }
      return frozen.timelinePosition(clock.sourceAt(reported));
    }
    return (frozen ?? _selectionMap()).timelinePosition(
      _textPosition(reported),
    );
  }

  Duration _timelineDuration(VideoInfo video) {
    final clock = _trimClock ?? _selectionMap();
    return clock.timelineDuration(video.duration);
  }

  void _returnToSource({bool seek = true}) {
    if (!_player.edited) return;
    final position = _position;
    _player.returnToSource(position);
    if (seek && _canEdit) _viewModel.seekPrecisely(position);
  }

  void _seekSource(Duration position) {
    _returnToSource(seek: false);
    _viewModel.seekPrecisely(position);
  }

  void _showResult(
    TimeMap clock, {
    required Duration position,
    bool play = true,
    bool adjust = false,
    Duration? until,
  }) {
    if (!_player.edited) _viewModel.enterEditedPreview();
    _player.showEdit(
      clock,
      position: position,
      play: play,
      adjust: adjust,
      until: until,
    );
  }

  void _seekLayer(Duration position, {bool preservePlayback = false}) {
    final clock = _selectionMap();
    final recording = _viewModel.state.current.video?.duration ?? clock.end;
    // The end of the cut starts the recording after it, so a playhead put
    // there rests exactly on it. Without one, the edited clip shows its last
    // frame there.
    if (!clock.showsEdit(position, duration: recording)) {
      final source = clock.timelineSource(position);
      if (preservePlayback) {
        _returnToSource(seek: false);
        _viewModel.seekOnTimeline(source);
      } else {
        _seekSource(source);
      }
      return;
    }
    final output = position - clock.start;
    if (identical(clock, _player.editMap)) {
      if (!preservePlayback) unawaited(_player.pause());
      unawaited(_player.seek(output));
    } else {
      _showResult(
        clock,
        position: output,
        play: preservePlayback && _isPlaying,
      );
    }
  }

  void _syncFraming() {
    if (!mounted || _exiting) return;
    if (_lastLoad != _captions.loadState) {
      setState(() {
        _lastLoad = _captions.loadState;
        // Recovery only allows an explicitly confirmed, local plain export.
        if (_lastLoad.failed) _profile = ExportProfile.discord;
      });
    }
    final state = _viewModel.state.current;
    final video = state.video;
    if (!_captions.ready ||
        state.loading ||
        video == null ||
        !identical(_captions.source, video)) {
      return;
    }
    final frame = _captions.framing;
    // A trim drag records its cut on release. Until then the new range lives
    // only in the view model.
    final trimming = _trimClock != null && _captions.gestureActive;
    if (!trimming && (frame.start != state.start || frame.end != state.end)) {
      _returnToSource(seek: false);
      _viewModel.restoreRange(video, frame.start, frame.end);
      _showTrimBoundary();
    }
    if (_framing.applied != frame.crop) _framing.restore(frame.crop);
  }

  void _recordFraming({Object? coalesceKey}) {
    final state = _viewModel.state.current;
    if (state.loading ||
        !_captions.ready ||
        !identical(_captions.source, state.video)) {
      return;
    }
    _captions.setFraming(
      start: state.start,
      end: state.end,
      crop: _framing.applied,
      coalesceKey: coalesceKey,
    );
  }

  TimeMap? _trimClock;

  void _showTrimBoundary() {
    if (_trimClock != null || !_canEdit || !_captions.ready) return;
    final clock = _selectionMap();
    final position = _viewModel.state.current.precisePosition;
    if (clock.plan != null && position != null) {
      _showResult(clock, position: clock.outputAt(position), play: false);
    }
  }

  /// Pointer, keyboard and precise fields all commit recording edges.
  /// A drag keeps the old ruler and publishes its cut only on release.
  void _applyTrim(
    TimelineTarget target,
    Duration source, {
    Object? coalesceKey,
  }) {
    assert(target != TimelineTarget.playhead);
    _returnToSource(seek: false);
    if (target == TimelineTarget.start) {
      _viewModel.setStart(source);
    } else {
      _viewModel.setEnd(source);
    }
    if (_trimClock != null) return;
    _recordFraming(coalesceKey: coalesceKey);
    _showTrimBoundary();
  }

  /// The recording time where a trim handle at [position] on the ruler sets
  /// [target]. A dragged handle shows there before the release. The
  /// shortest clip can stop it inside a hold or repeat. It goes to the side
  /// of that edit the clip allows instead.
  Duration _trimEdge(TimelineTarget target, Duration position) {
    final ruler = _trimClock ?? _selectionMap();
    final state = _viewModel.state.current;
    final video = state.video;
    if (video == null) {
      return ruler.trimSource(position, end: target == TimelineTarget.end);
    }
    return trimEdgeAt(
      target,
      position,
      ruler: ruler,
      duration: video.duration,
      minimumRange: state.minimumClip,
    );
  }

  /// Where a keyboard step moves a marker, as onStep moves it: a trim edge
  /// to a recording time, the playhead one frame from [playhead] on the
  /// ruler. Every trim step changes the edited clip, even across a hold.
  Duration? _keyStep(
    VideoInfo video,
    TimelineTarget target,
    int direction,
    Duration playhead,
  ) => timelineKeyStep(
    target,
    direction,
    ruler: _selectionMap(),
    duration: video.duration,
    minimumRange: _viewModel.state.current.minimumClip,
    playhead: playhead,
    frameRate: video.averageFrameRate,
  );

  void _resetTrim() {
    _returnToSource(seek: false);
    _viewModel.resetRange();
    _recordFraming();
    _showTrimBoundary();
  }

  void _addTime(TimeKind kind) {
    if (!_canEdit || !_captions.ready) return;
    final cursor = _timelinePosition;
    final (:start, :end) = _captions.timeInsertionRange(
      kind,
      _insertionPosition(_selectionMap()),
    );
    if (!_captions.addTime(
      timing: TimeEdit.defaults(kind),
      start: start,
      end: end,
    )) {
      _notifyTimeConflict(start, end, fallback: context.l10n.timeCollision);
      return;
    }
    _showTool(EditorTool.time, inspect: true);
    // Tell the creator when there was no room at the playhead, and show it.
    final bar = _captions.timelineSpan(_captions.selected!);
    final notice = timeInsertionNotice(
      context.l10n,
      kind: kind,
      length: end - start,
      start: bar.start,
      cursor: cursor,
      frame: framePeriod(timelineFrameRate(_captions.frameRate)),
      clock: VideoClock.of(_captions),
    );
    if (notice.moved) _seekLayer(bar.start);
    if (notice.message case final message?) _notify(message);
  }

  void _updatePreviewLayers({bool force = false}) => _player.updateLayers(
    _captions.layers,
    _sources,
    selection: _captions.timeMap,
    sourceMuted: _captions.sourceMuted,
    force: force,
  );

  void _timingChanged() {
    _soundLayers = _captions.layers.where((l) => l.isSound).toList();
    if (_viewModel.state.current.openingPath == null) {
      _updatePreviewLayers();
    }
    _timeEdits.update(
      _captions,
      enabled: mounted && !_exiting && _canEdit,
      editingTime: _tool == EditorTool.time,
      refresh: () {
        final clock = _captions.timeMap;
        final position = _position;
        // The margins play the recording itself. Never clamp a playhead
        // outside the cut to the first or last frame of the result.
        if (clock.plan == null ||
            !_player.edited &&
                (position < clock.start || position >= clock.end)) {
          _returnToSource();
          setState(() {});
        } else {
          // Stay on the same play of a repeated frame or the same moment
          // of a hold when another edit changes, is undone or is bypassed.
          _showResult(
            clock,
            position: clock.resumeOutput(
              _player.editMap,
              _monitorPosition,
              _position,
            ),
            play: false,
          );
        }
      },
      preview: (bar, play, adjust) {
        final clock = _captions.timeMap;
        _showResult(
          clock,
          position: bar.start - clock.start,
          until: bar.end - clock.start,
          play: play,
          adjust: adjust && play && _isPlaying,
        );
      },
    );
  }

  void _playTimed(TimeMap clock, {Duration position = Duration.zero}) {
    if (!_canEdit) return;
    _audio.audition(null);
    _showResult(clock, position: position);
  }

  Future<void> _togglePlayback() async {
    if (!_canEdit) return;
    if (_player.edited && !_player.completed) {
      await _player.toggle();
      return;
    }
    final clock = _selectionMap();
    if (clock.plan == null || _player.isPlaying) {
      _returnToSource();
      await _viewModel.togglePlayback();
      return;
    }
    final pos = _position;
    _playTimed(
      clock,
      position: !_player.edited && pos >= clock.start && pos < clock.end
          ? clock.outputAt(pos)
          : Duration.zero,
    );
  }

  void _addSound(SoundSource sound) {
    if (!_canEdit || !_captions.ready) return;
    _audio.audition(null);
    final map = _selectionMap();
    final (:start, :added) = _captions.addSoundAt(
      id: sound.id,
      label: sound.label,
      duration: sound.duration,
      at: _insertionPosition(map),
      map: map,
    );
    // A censor beep covers footage. On a still frame that ends the video,
    // none plays after the playhead. Late in a backward play that ends it,
    // the recording can start too soon before the playhead for the beep.
    if (!added && sound.id == SoundSource.censorId) {
      _notify(context.l10n.censorNoFootage);
      return;
    }
    _seekLayer(start);
    _showTool(EditorTool.sounds, inspect: true);
  }

  bool _notifyTimeConflict(Duration start, Duration end, {String? fallback}) {
    final other = _captions.timeConflict(start, end);
    if (other == null) {
      if (fallback != null) _notify(fallback);
      return false;
    }
    _notify(timeConflictLabel(context, _captions, other));
    return true;
  }

  Future<void> _insertPreset(FunPreset preset) async {
    if (!_canEdit || !_captions.ready) return;
    final video = _draftSource;
    final frame = _currentFrame;
    final l10n = context.l10n;
    final clock = _selectionMap();
    // Members of a timed preset follow its time edit on the source clock.
    final outputTime = !preset.hasTime;
    final cursor = _insertionPosition(clock);
    final PresetPlacement plan;
    try {
      plan = preset.place(timeline: clock, position: cursor);
    } on FormatException {
      _notify(l10n.funInvalid);
      return;
    }
    for (final layer in plan.layers.where((l) => l.isTime)) {
      if (_notifyTimeConflict(layer.start, layer.end)) return;
    }
    _audio.audition(null);
    final trimmed = plan.shortened.isNotEmpty || plan.omitted.isNotEmpty;
    if (trimmed || plan.shifted) {
      final approved = await confirmPunkAction(
        context,
        title: trimmed ? l10n.funTrimTitle : l10n.funShiftTitle,
        item: PunkDialogItem(icon: PunkGlyph.savedPreset, label: preset.name),
        message: trimmed
            ? [
                l10n.funTrimDetails(VideoClock(clock.start).format(plan.at)),
                for (final layer in plan.shortened)
                  '${l10n.funTrimmed} · ${layerName(context, layer)}',
                for (final layer in plan.omitted)
                  '${l10n.funOmitted} · ${layerName(context, layer)}',
              ].join('\n')
            : l10n.funShiftDetails(VideoClock(clock.start).format(plan.at)),
        action: trimmed ? l10n.funTrim : l10n.funShift,
      );
      if (!approved ||
          !mounted ||
          !_canEdit ||
          !identical(video, _draftSource) ||
          _currentFrame != frame) {
        return;
      }
    }
    setState(() => _importing = true);
    String? missing;
    try {
      for (final layer in plan.layers) {
        if (!mounted || _exiting || !identical(video, _draftSource)) return;
        missing = layerName(context, layer);
        if (layer.stickerId case final id?) await _stickers.load(id);
        if (layer.soundId case final id? when !_sources.containsKey(id)) {
          await _sounds?.restore({id});
          if (!_sources.containsKey(id)) {
            throw const FormatException('Missing sound');
          }
        }
      }
      if (!mounted ||
          _exiting ||
          !identical(video, _draftSource) ||
          frame != _currentFrame) {
        return;
      }
      if (!_captions.addPreset(
        preset.name,
        plan.layers,
        outputTime: outputTime,
      )) {
        _notify(l10n.funInvalid);
        return;
      }
    } on NewerLibraryException catch (error) {
      _libraryFailure(error, stickers: false);
      return;
    } catch (error) {
      if (mounted && !_exiting) {
        _notify(
          error == StickerImportFailure.memoryLimit
              ? l10n.stickerMemoryLimit
              : missing == null
              ? l10n.funMissing
              : l10n.funMissingLayer(preset.name, missing),
        );
      }
      return;
    } finally {
      if (mounted) {
        setState(() => _importing = false);
        _syncStickerMedia(force: true);
        _sounds?.retainArchived(_captions.historySoundIds);
      }
    }
    _showTool(EditorTool.fun, inspect: true);
    _previewLayer();
  }

  Future<bool> _savePreset(String name, List<Caption> layers) async {
    try {
      // A censor beep is saved under its title, where the video plays it.
      await _captions.savePreset(_fun, name, layers, map: _selectionMap());
      if (mounted) setState(() {});
      return true;
    } catch (error) {
      if (mounted && !_exiting) _notify(context.l10n.funSaveFailed);
      return false;
    }
  }

  Future<void> _deletePreset(FunPreset preset) async {
    if (!_canEdit || !preset.custom) return;
    final l10n = context.l10n;
    final confirmed = await confirmPunkAction(
      context,
      title: l10n.funConfirm,
      item: PunkDialogItem(icon: PunkGlyph.savedPreset, label: preset.name),
      message: l10n.funDeleteInfo,
      action: l10n.funDeleteAction,
      destructive: true,
    );
    if (!confirmed || !mounted || _exiting) return;
    try {
      await _fun.delete(preset.id);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted && !_exiting) _notify(l10n.funDeleteFailed);
    }
  }

  void _captionFailure(Object error) {
    debugPrint('Layer storage failed: $error');
    if (!mounted || _exiting) return;
    _notify(switch (error) {
      CaptionReadFailure() => projectProblem(context, _captions.loadState),
      UnreadableEditFailure() => context.l10n.projectChangeNotSaved,
      ProjectConflictException() => context.l10n.projectSaveConflict,
      _ => context.l10n.captionSaveFailed,
    });
  }

  Future<void> _handleProjectLoadError() async {
    if (!_canEdit) return;
    try {
      await showProjectLoadError(context, _captions, _projectStore);
    } catch (error) {
      debugPrint('Project reset failed: $error');
      if (mounted && !_exiting) _notify(context.l10n.projectResetFailed);
    }
  }

  Duration get _position => _sourcePosition(_monitorPosition);

  Duration _sourcePosition(Duration reported) => _player.edited
      ? _player.sourcePositionAt(reported)
      : _textPosition(reported);

  Duration _textPosition(Duration reported) {
    if (_player.edited) {
      return playerFramePosition(
        reported,
        _viewModel.state.current.video?.averageFrameRate,
      );
    }
    final state = _viewModel.state.current;
    return state.precisePosition ??
        playerFramePosition(reported, state.video?.averageFrameRate);
  }

  void _cropChanged() {
    if (_framing.editing) {
      if (_isPlaying) _seekLayer(_timelinePosition);
      _exportOpen = false;
      _dismissTool();
    } else {
      _recordFraming();
      setState(() {});
    }
  }

  CropControls _cropControls(VideoInfo video) => CropControls(
    controller: _framing,
    source: video.frameSize,
    enabled:
        _canEdit &&
        video.frameSize != null &&
        _viewModel.state.current.previewError == null,
  );

  Size _canvasSize(VideoInfo video) {
    final plan = _exportPlan(video, _selectionMap());
    if (plan != null && !plan.isAudioOnly) {
      return Size(plan.width.toDouble(), plan.height.toDouble());
    }
    final source = video.frameSize;
    final region = source == null
        ? null
        : _framing.applied?.sourceSize(source) ?? source;
    return region == null
        ? const Size(1920, 1080)
        : Size(region.width.toDouble(), region.height.toDouble());
  }

  Duration _insertionPreviewPosition(Caption layer) {
    final length = layer.end - layer.start;
    return layer.start +
        switch (layer.effect) {
          EffectKind.punchZoom || EffectKind.spin => length * .16,
          EffectKind.smoothZoom => length * .65,
          _ => Duration.zero,
        };
  }

  void _addLayer({StickerSource? sticker, EffectKind? effect}) {
    if (!_canEdit || !_captions.ready) return;
    final map = _selectionMap();
    final length = Caption.insertionDuration(sticker: sticker, effect: effect);
    final range = map.visualInsertionRange(_insertionPosition(map), length);
    _captions.add(
      start: range.start,
      end: range.end,
      outputTime: true,
      text: sticker?.label ?? context.l10n.captionDefault,
      stickerId: sticker?.id,
      effect: effect,
    );
    final added = _captions.selected;
    if (added == null) return;
    _seekLayer(_insertionPreviewPosition(added));
    _showTool(_toolFor(added), inspect: true, typeText: added.isText);
  }

  void _selectLayer(Caption layer) {
    _framing.apply();
    if (_tool != null && !_inspecting) _dismissTool();
    _captions.select(layer.id);
    _seekSelection();
  }

  void _selectGroup(Caption leader) {
    _framing.apply();
    if (_tool != null && !_inspecting) _dismissTool();
    _captions.selectGroup(leader.id);
    _seekSelection();
  }

  void _seekSelection() {
    if (_captions.selectionPosition(_timelinePosition) case final at?) {
      _seekLayer(at);
    }
  }

  /// **Save as preset** opens the Fun Presets editor with the checked
  /// layers or the selected group already ticked.
  Future<void> _composePreset() async {
    if (!_canEdit || !_captions.ready) return;
    if (_tool != EditorTool.fun || _inspecting) {
      await _openTool(EditorTool.fun);
      if (!mounted || _tool != EditorTool.fun || _inspecting) return;
    }
    setState(() => _composingPreset = true);
  }

  void _selectPreviewLayer(int id) {
    final layer = _captions.layers.where((l) => l.id == id).firstOrNull;
    if (layer == null) return;
    final position = _timelinePosition;
    final spans = _selectionMap().timelineSpans(layer);
    final index = spans.indexWhere((span) => span.visibleAt(position));
    _captions.select(id, spanIndex: index < 0 ? 0 : index);
  }

  void _inspectLayer(Caption layer) {
    if (!_canEdit) return;
    _selectLayer(layer);
    if (_typingLayer == layer.id) {
      _textFocus.requestFocus();
      return;
    }
    _showTool(_toolFor(layer), inspect: true, typeText: layer.isText);
  }

  void _setEditing(bool editing) {
    if (_editing == editing) return;
    _editing = editing;
    _previewExpanded = false;
    _exportOpen = false;
    _toolRequest++;
    _tool = null;
    _inspecting = false;
    _typingLayer = null;
    _textFocus.unfocus();
    _audio.audition(null);
  }

  Future<void> _enterEditing() async {
    if (!_canEdit || _captions.loading) return;
    final video = _draftSource;
    if (!_captions.ready) await _captions.open(video);
    if (!mounted ||
        !_canEdit ||
        !_captions.ready ||
        !identical(video, _draftSource)) {
      return;
    }
    if (_selectionMap().plan != null) _seekLayer(_timelinePosition);
    setState(() => _setEditing(true));
  }

  void _finishEditing() {
    if (!_canEdit) return;
    _framing.apply();
    unawaited(_player.pause());
    _captions.endGesture();
    setState(() => _setEditing(false));
    _captions.select(null);
  }

  void _showTool(
    EditorTool? tool, {
    bool inspect = false,
    bool typeText = false,
  }) {
    if (tool != null) _framing.apply();
    _textFocus.unfocus();
    _audio.audition(null);
    setState(() {
      if (tool != null) _setEditing(true);
      _toolRequest++;
      _tool = tool;
      _inspecting = inspect;
      // Only explicit insertion or inspection moves focus off the timeline.
      _typingLayer = typeText ? _captions.selected?.id : null;
    });
  }

  void _dismissTool() => _showTool(null);

  Future<void> _openTool(EditorTool tool) async {
    if (!_canEdit || !_captions.ready) return;
    if (_tool == tool && !_inspecting) {
      _dismissTool();
      return;
    }
    // Stop at the requested insertion point. Browsing never seeks to a
    // previously inserted layer, even when that layer is still selected.
    if (_isPlaying) _seekLayer(_timelinePosition);
    if (tool == EditorTool.text) {
      _addLayer();
      return;
    }
    _dismissTool();
    final request = _toolRequest;
    try {
      if (tool == EditorTool.sounds || tool == EditorTool.fun) {
        await _openAudio();
      } else if (tool == EditorTool.stickers) {
        await _stickers.open();
      }
    } catch (error) {
      if (!mounted || request != _toolRequest) return;
      if (tool != EditorTool.stickers) {
        _notify(context.l10n.soundLibraryFailed);
        return;
      }
      _libraryFailure(error, stickers: true);
    }
    if (mounted && _canEdit && _editing && request == _toolRequest) {
      _showTool(tool);
    }
  }

  void _previewLayer() {
    _textFocus.unfocus();
    _audio.audition(null);
    final bounds = _captions.selectionBounds(group: _tool == EditorTool.fun);
    if (bounds == null) return;
    final (:start, :end) = bounds;
    final clock = _selectionMap();
    if (clock.plan != null && end > clock.start && start < clock.timelineEnd) {
      _showResult(
        clock,
        position: start - clock.start,
        until: end - clock.start,
      );
    } else {
      _returnToSource();
      _viewModel.previewFrom(
        clock.timelineSource(start),
        until: clock.timelineSource(end),
      );
    }
  }

  Widget _layerTool(VideoInfo video) {
    if (_tool == EditorTool.trim) {
      return PunkScrollView(
        fadeExtent: 12,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(14),
          child: _positionBuilder(
            video,
            (time) => Column(
              spacing: 18,
              children: [
                _trimControls(video),
                _timecodes(video, time, layerEditor: true),
              ],
            ),
          ),
        ),
      );
    }
    final mode = _inspecting ? LayerToolMode.inspect : LayerToolMode.insert;
    return _tool == EditorTool.time
        ? ListenableBuilder(
            listenable: _captions,
            builder: (context, _) => TimeDrawer(
              mode: mode,
              controller: _captions,
              onAdd: _addTime,
              onSelect: _inspectLayer,
              onPreview: _previewLayer,
              onClose: _dismissTool,
              onSeek: _seekLayer,
              outputDuration: _selectionMap().duration,
            ),
          )
        : _tool == EditorTool.sounds || _tool == EditorTool.fun
        ? StreamBuilder<double>(
            stream: _player.volumes,
            initialData: _player.volume,
            builder: (context, volume) => SoundDrawer(
              muted: volume.data == 0,
              mode: mode,
              controller: _captions,
              fun: _tool == EditorTool.fun,
              onFunChanged: (fun) =>
                  _openTool(fun ? EditorTool.fun : EditorTool.sounds),
              sources: _sources,
              catalog: _sounds?.sources,
              onRemoveImport: (id) => _removeImport(id, sound: true),
              presets: _fun.presets,
              importing: _importing,
              onImport: _importSound,
              onAdd: _addSound,
              onAudition: _audio.audition,
              onInsert: _insertPreset,
              onSave: _savePreset,
              onDelete: _deletePreset,
              onSelect: _inspectLayer,
              onPreview: _previewLayer,
              onSeek: _seekLayer,
              onClose: _dismissTool,
              position: _timelinePosition,
              positions: _timelinePositions,
              composePreset: _composingPreset,
              onComposed: () => setState(() => _composingPreset = false),
            ),
          )
        : _tool == EditorTool.effects
        ? EffectDrawer(
            mode: mode,
            controller: _captions,
            onClose: _dismissTool,
            onAdd: (kind) => _addLayer(effect: kind),
            onSelect: _inspectLayer,
            onPreview: _previewLayer,
            onSeek: _seekLayer,
          )
        : CaptionDrawer(
            key: ValueKey((_tool, _inspecting ? _captions.selected?.id : null)),
            mode: mode,
            autofocus: _typingLayer != null,
            controller: _captions,
            settings: _settings,
            textFocus: _textFocus,
            onClose: _dismissTool,
            onAdd: _addLayer,
            onSelect: _inspectLayer,
            stickers: _tool == EditorTool.stickers,
            library: _stickers,
            importing: _importing,
            onSticker: (id) => _addSticker(id: id),
            onImport: _addSticker,
            onFavorite: (id) => _updateLibrary(_stickers.toggleFavorite(id)),
            onRemoveImport: (id) => _removeImport(id, sound: false),
            onSeek: _seekLayer,
            onPreview: _previewLayer,
          );
  }

  Future<void> _copyPreviewFrame() async {
    if (!_canEdit || _isPlaying || _copyingFrame) return;
    if (!_captions.ready ||
        !_checkStickers(at: _textPosition(_monitorPosition))) {
      return;
    }
    setState(() => _copyingFrame = true);
    try {
      final state = _viewModel.state.current;
      final layers = _visibleLayers;
      final position = _textPosition(_monitorPosition);
      final size = _canvasSize(state.video!);
      final crop = _framing.applied;
      final frame = await _viewModel.capturePausedFrame();
      if (!mounted || _exiting || frame == null) return;
      await WindowsImageClipboard.writePng(
        await captionedFrame(
          frame: frame,
          layers: layers,
          stickers: _stickers.sources,
          position: position,
          canvasSize: size,
          crop: crop,
        ),
      );
      if (mounted && !_exiting) _notify(context.l10n.previewFrameCopied);
    } catch (error) {
      debugPrint('Could not copy the current frame: $error');
      if (mounted && !_exiting) _notify(context.l10n.previewCopyFrameFailed);
    } finally {
      if (mounted && !_exiting) {
        setState(() => _copyingFrame = false);
        _syncStickerMedia();
      }
    }
  }

  void _openExport() {
    unawaited(_player.pause());
    _audio.audition(null);
    if (!_canEdit) return;
    _framing.apply();
    setState(() {
      _setEditing(false);
      _exportOpen = true;
    });
    _captions.select(null);
  }

  ProjectFraming get _currentFrame {
    final state = _viewModel.state.current;
    return (start: state.start, end: state.end, crop: _framing.applied);
  }

  Future<void> _export({
    TikTokSubmission? submission,
    bool withoutLayers = false,
  }) async {
    unawaited(_player.pause());
    final engine = _engine;
    final selection = _viewModel.state.current;
    final video = selection.video;
    if (_busy ||
        !_exportOpen ||
        video == null ||
        (withoutLayers && _profile != ExportProfile.discord) ||
        (_profile == ExportProfile.phone && !phoneTransferEnabled) ||
        (_profile == ExportProfile.tiktok) != (submission != null) ||
        engine == null) {
      return;
    }
    final profile = _profile;
    final audioOnly = profile == ExportProfile.audio;
    final snapshot = ProjectExport.capture(
      _captions,
      video,
      _currentFrame,
      withoutLayers: withoutLayers,
      posting: submission != null,
    );
    if (snapshot == null) return;
    if (!withoutLayers && !audioOnly && !_checkStickers()) return;
    if (!withoutLayers) {
      final missing = _soundLayers
          .where(
            (l) =>
                audible(l) &&
                snapshot.clock.includes(l) &&
                !_sources.containsKey(l.soundId),
          )
          .firstOrNull;
      if (missing != null) {
        _notify(context.l10n.mediaNeeded(layerName(context, missing)));
        return;
      }
    }
    final (:start, :end, :crop) = snapshot.frame;
    final clock = snapshot.clock;
    final layers = clock.project(audioOnly ? _soundLayers : snapshot.layers);
    final visualStart = clock.plan == null ? start : Duration.zero;
    final visualEnd = clock.plan == null ? end : clock.duration;
    final l10n = context.l10n;
    final ExportPlan plan;
    setState(() => _startingExport = true);
    try {
      if (withoutLayers) {
        final size = video.frameSize;
        var framing = l10n.cropOriginal;
        if (crop != null && size != null) {
          final rect = crop.sourceSize(size);
          final origin = crop.origin(size);
          framing =
              '${crop.aspectRatioLabel} (${rect.width} × ${rect.height}, x=${origin.x}, y=${origin.y})';
        }
        if (!await confirmPunkAction(
              context,
              title: l10n.projectExportPlain,
              message: l10n.projectExportDetails(
                editableTimecode(start),
                editableTimecode(end),
                framing,
              ),
              action: l10n.projectExportPlain,
            ) ||
            !mounted ||
            _exiting) {
          return;
        }
      }
      if (!audioOnly && _gpuDetectionPending) {
        final wait = _gpuDetectionWait = Completer<void>();
        final hardware = await Future.any<HardwareSupport?>([
          engine.hardware,
          wait.future.then((_) => null),
        ]);
        if (identical(_gpuDetectionWait, wait)) _gpuDetectionWait = null;
        if (!mounted || _exiting) return;
        _hardware ??= hardware;
      }
      final candidate = _exportPlan(video, clock);
      if (candidate == null) return;
      plan = candidate;
      final adjustments = audioOnly
          ? const <VisualFrameAdjustment>[]
          : visualFrameAdjustments(
              layers: layers,
              start: visualStart,
              end: visualEnd,
              plan: plan,
            );
      if (adjustments.isNotEmpty) {
        final approved = await confirmPunkAction(
          context,
          title: l10n.exportTitle,
          message: [
            l10n.projectFrameAdjustment,
            if (adjustments.any((change) => change.conflict))
              l10n.projectFrameConflict,
            for (final change in adjustments)
              '${editableTimecode(change.start)} – ${editableTimecode(change.end)}',
          ].join('\n'),
          action: l10n.exportTitle,
        );
        if (!approved || !mounted || _exiting) return;
      }
      final unchanged = await snapshot.verifySource(_projectStore);
      if (!mounted || _exiting) return;
      final state = _viewModel.state.current;
      if (!unchanged ||
          !snapshot.matches(_captions, state.video, _currentFrame)) {
        _notify(l10n.projectSourceChanged);
        return;
      }
      if (!_exportOpen ||
          _profile != profile ||
          (submission != null && state.previewError != null)) {
        return;
      }
    } finally {
      if (mounted) setState(() => _startingExport = false);
    }
    if (_busy) return;
    final session = ExportSession.forClip(
      engine: engine,
      video: video,
      start: start,
      end: end,
      plan: plan,
      outputDirectory: VideoEngine.exportDirectory,
      timing: clock.plan,
      interpolation:
          _interpolationFor(video, clock, plan) ?? FrameInterpolation.repeat,
      effects: audioOnly
          ? null
          : EffectFrame.track(layers, plan.width / plan.height),
      audio: withoutLayers
          ? null
          : soundTrack(layers, _sources, sourceMuted: snapshot.sourceMuted),
      overlays: audioOnly
          ? const []
          : captionOverlays(
              layers: layers,
              stickers: _stickers.sources,
              start: visualStart,
              end: visualEnd,
              plan: plan,
            ),
      prepare: _viewModel.prepareForExport,
    );
    _viewModel.clearError();
    setState(() => _exportSession = session);
    try {
      final dialog = showExportSheet(
        context,
        session: session,
        sendToPhone: phoneTransferEnabled ? _sendToPhone : null,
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
      await _phoneTransfer?.cancel();
      await session.cancel();
      if (mounted) {
        if (session.status == ExportStatus.succeeded) {
          unawaited(_libraryHistory.refreshExports());
        }
        setState(() {
          _exportSession = null;
          if (submission != null) _postRevision++;
        });
      }
      session.dispose();
    }
  }

  Future<TransferFailure?> _sendToPhone(BuildContext sheet, File output) async {
    final export = _exportSession;
    if (!mounted ||
        _exiting ||
        _phoneTransfer != null ||
        export == null ||
        !export.plan.canSendToPhone ||
        export.status != ExportStatus.succeeded ||
        export.output != output) {
      return null;
    }
    return _transferFile(sheet, output);
  }

  Future<TransferFailure?> _sendExportToPhone(
    BuildContext origin,
    GameplayRecordingClip clip,
  ) async {
    if (_busy ||
        _phoneTransfer != null ||
        !phoneTransferEnabled ||
        AudioFormat.fromPath(clip.path) != null) {
      return null;
    }
    setState(() => _sendingSavedExport = true);
    try {
      final file = File(clip.path);
      final current = await readGameplayRecordingClip(file);
      if (!mounted ||
          _exiting ||
          !origin.mounted ||
          ModalRoute.isCurrentOf(origin) != true) {
        return null;
      }
      if (current != clip) {
        unawaited(_libraryHistory.refreshExports());
        return current == null
            ? TransferFailure.fileMissing
            : TransferFailure.fileChanged;
      }
      if (clip.size > ExportProfile.phone.limitBytes) {
        return TransferFailure.tooLarge;
      }
      await _viewModel.prepareForExport();
      if (!mounted ||
          _exiting ||
          !origin.mounted ||
          ModalRoute.isCurrentOf(origin) != true) {
        return null;
      }
      return await _transferFile(origin, file);
    } on FileSystemException {
      return TransferFailure.fileMissing;
    } catch (_) {
      return TransferFailure.interrupted;
    } finally {
      if (mounted) setState(() => _sendingSavedExport = false);
    }
  }

  Future<TransferFailure?> _transferFile(
    BuildContext sheet,
    File output,
  ) async {
    final transfer = _phoneTransfer = PhoneTransferSession(output);
    try {
      return await showPhoneTransferDialog(sheet, transfer);
    } finally {
      await transfer.cancel();
      if (_phoneTransfer == transfer) {
        _phoneTransfer = null;
        transfer.dispose();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _viewModel.state.current;
    final video = state.video;
    final openingPath = state.openingPath;
    final showEditor = video != null || openingPath != null;
    final error = state.error;
    return EditorShortcuts(
      onPlayback: _togglePlayback,
      bindings: {
        const ControlLetter(
          LogicalKeyboardKey.keyO,
          PhysicalKeyboardKey.keyO,
        ): () =>
            unawaited(_pickVideo()),
        if (_previewExpanded)
          const SingleActivator(
            LogicalKeyboardKey.escape,
            includeRepeats: false,
          ): _togglePreviewSize
        else if (_framing.editing && _canEdit)
          const SingleActivator(
            LogicalKeyboardKey.escape,
            includeRepeats: false,
          ): _framing.cancel,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent:
            !_editing && !_framing.editing && _canEdit && _captions.ready
            ? (_, event) => handleProjectHistory(_captions, event)
            : null,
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
                  .where((file) => acceptsGameplayRecordingVideo(file.path))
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
                  editing: _editing,
                  previewExpanded: _previewExpanded,
                  exportOpen: _exportOpen && openingPath == null,
                  exportPanel: video == null || openingPath != null || _editing
                      ? null
                      : ListenableBuilder(
                          listenable: _captions,
                          builder: (context, _) => _exportDrawer(video),
                        ),
                  gallery: HighlightsGallery(
                    enabled: !_busy,
                    previewAudio: _galleryPreviewAudio,
                    homeNotice: !showEditor && error != null
                        ? _errorPanel(error)
                        : null,
                    selectedPath: state.selectedPath,
                    loadCover: _engine?.highlightCover,
                    ratings: _catalogStore.ratings,
                    onEditClipTags: _editRecordingTags,
                    onSetViewed: _setRecordingViewed,
                    probe: _probeRecording,
                    projects: _projectStore.projects,
                    catalogClipPaths: _catalogStore.catalogClipPaths,
                    tags: _catalogStore.tags,
                    missingClips: _missingClips,
                    onLocateMissingClip: (clip) =>
                        unawaited(_locateMissingClip(clip)),
                    onSearchMissingClip: (clip) => _searchMissingClips([clip]),
                    onRemoveMissingClip: (clip) =>
                        unawaited(_removeMissingClips([clip])),
                    onSearchMissingClips: (clips) =>
                        unawaited(_searchMissingClips(clips)),
                    onRemoveMissingClips: (clips) =>
                        unawaited(_removeMissingClips(clips)),
                    busyMissingClipKey: _busyMissingClips.singleOrNull?.key,
                    controller: _recordingGallery,
                    history: _libraryHistory,
                    onExportPreviewStart: () => unawaited(_player.pause()),
                    onSendExportToPhone: phoneTransferEnabled
                        ? _sendExportToPhone
                        : null,
                    onRecycleClip: Platform.isWindows && !_busy
                        ? _recycleVideo
                        : null,
                    onMoveClip: Platform.isWindows && !_busy
                        ? _moveVideo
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
                if (_movingFileName case final name?)
                  _operationProgress(context.l10n.videoMoving(name)),
                if (_missingBatchStage case final stage?
                    when ModalRoute.isCurrentOf(context) ?? true)
                  _operationProgress(
                    switch (stage) {
                      _MissingBatchStage.searching =>
                        context.l10n.missingSearching,
                      _MissingBatchStage.relinking =>
                        context.l10n.missingRelinking,
                      _MissingBatchStage.deleting =>
                        context.l10n.missingDeleting,
                    },
                    onCancel: stage == _MissingBatchStage.searching
                        ? () => setState(() => _missingBatchStage = null)
                        : null,
                  ),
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
    if (_editing && openingPath == null && video != null) {
      final timeline = EditingTimeline(
        controller: _captions,
        crop: _cropControls(video),
        onTool: _openTool,
        trimOpen: _tool == EditorTool.trim,
        filmstrip: _filmstrip(
          video,
          _displayPosition(_timelinePosition, _timelineDuration(video)),
        ),
        soundPeaks: _peaks,
        onSeek: _seekLayer,
        onScrub: (position) => _seekLayer(position, preservePlayback: true),
        onSelect: _selectLayer,
        onSelectGroup: _selectGroup,
        onInspect: _inspectLayer,
        onInspectGroup: () => _showTool(EditorTool.fun, inspect: true),
        onSavePreset: _composePreset,
      );
      return EditingWorkspace(
        filename: filename,
        controller: _captions,
        enabled: _canEdit,
        preview: _playerPane(video),
        previewAspectRatio: _canvasSize(video).aspectRatio,
        timeline: _positionBuilder(
          video,
          (position) => TimelinePlayhead(position: position, child: timeline),
        ),
        tool: _tool,
        inspecting: _inspecting,
        palette: _tool == null ? null : _layerTool(video),
        onDismiss: _dismissTool,
        onCancelCrop: _framing.editing ? _framing.cancel : null,
        onDone: _finishEditing,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 420;
        final editInHeading =
            !compact &&
            constraints.maxWidth >=
                MediaQuery.textScalerOf(context).scale(_exportOpen ? 760 : 872);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_previewExpanded)
              WorkspaceToolbar(
                child: ValueListenableBuilder<ClipCatalogState>(
                  valueListenable: _catalog,
                  builder: (context, state, _) => _clipHeading(
                    filename,
                    video: openingPath == null ? video : null,
                    compact: compact,
                    split: split,
                    state: state,
                    showEdit: editInHeading,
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
                    : _editor(video!, editInHeading: editInHeading),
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
    return PunkSurface(
      depth: PunkDepth.inset,
      radius: 20,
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
                  child: PunkActivityIndicator(
                    color: theme.accentColor,
                    strokeWidth: 2,
                  ),
                ),
                const Gap(12),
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

  void _togglePreviewSize() {
    setState(() => _previewExpanded = !_previewExpanded);
  }

  static const _previewInset = EdgeInsets.all(3);
  static const _editingInset = EdgeInsets.all(6);

  Widget _editor(VideoInfo video, {required bool editInHeading}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = constraints.maxHeight < 420 ? 8.0 : 12.0;
        final inline =
            !_framing.editing && _viewModel.state.current.previewError == null;
        // The compact transport stays below the picture. On short windows
        // let the timeline scroll before it can crowd the video out.
        final minimumPreviewHeight =
            PreviewSpeedControl.heightFor(MediaQuery.textScalerOf(context)) +
            _previewInset.vertical +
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
            Expanded(child: _playerPane(video, inline: inline)),
            Gap(gap),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: panelHeightBudget),
              child: PunkScrollView(
                fadeExtent: 8,
                child: SingleChildScrollView(
                  primary: false,
                  child: _previewExpanded
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: _inlineTransport(video),
                        )
                      : _playbackPane(
                          video,
                          showEdit: !editInHeading,
                          inline: inline,
                        ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _playerPane(VideoInfo video, {bool inline = false}) {
    final theme = Theme.of(context);
    final state = _viewModel.state.current;
    final picture = ColoredBox(
      color: state.previewError == null
          ? PreviewViewport.backgroundColor
          : theme.inputBackground,
      child: _preview(video, inline: inline),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          // Keep the complete crop frame and layer handles visible.
          child: _editing || _framing.editing
              ? ColoredBox(
                  color: PreviewViewport.backgroundColor,
                  child: Padding(
                    padding: _editingInset,
                    child: ClipRect(child: picture),
                  ),
                )
              : PunkSurface(
                  depth: PunkDepth.pressed,
                  padding: _previewInset,
                  radius: 17,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: picture,
                  ),
                ),
        ),
        if (state.error case final error?)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: PunkScrollView(
                fadeExtent: 10,
                child: SingleChildScrollView(
                  primary: false,
                  child: _errorPanel(error),
                ),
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
    required bool showEdit,
  }) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final buttonRadius = BorderRadius.circular(22);
    final title = Semantics(
      header: true,
      child: Text(
        filename,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: theme.textColorPrimary,
          fontWeight: FontWeight.w700,
          fontSize: compact
              ? 15
              : showEdit
              ? 22
              : 18,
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
            child: CustomButton(
              style: CustomButtonStyle.secondary,
              onTap: _canEdit ? _catalog.retry : null,
              text: l10n.clipCatalogRetry,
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
          padding: compact ? 9 : 12,
          borderRadius: buttonRadius,
          background: theme.surfacePrimary,
          tooltip: split ? l10n.closeEditor : l10n.backToGallery,
          onTap: _canEdit ? _returnToGallery : null,
          iconWidget: PunkIcon(
            PunkGlyph.arrowBack,
            size: 19,
            color: theme.textColorPrimary,
          ),
        ),
        const Gap(10),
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
                      children: [title, const Gap(2), tags],
                    );
                    if (inlineRating) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(child: details),
                          const Gap(12),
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
        if (video != null && showEdit) ...[
          const Gap(16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 244),
            child: ListenableBuilder(
              listenable: _captions,
              builder: (context, _) => EditVideoButton(
                layerCount: _captions.layers.length,
                outsideCount: _outsideCount(_viewModel.state.current),
                onEdit: _editAction,
                loading: _captions.loading,
                loadFailed: _captions.loadState.failed,
              ),
            ),
          ),
        ],
        if (video != null)
          Visibility(
            visible: !_exportOpen,
            maintainState: true,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: ExportButton(onTap: _canEdit ? _openExport : null),
            ),
          ),
      ],
    );
  }

  List<double>? _peaks(String id) => _sources[id]?.peaks;

  Widget _positionBuilder(VideoInfo video, Widget Function(Duration) build) =>
      StreamBuilder<Duration>(
        stream: _positions,
        builder: (context, _) => build(
          _displayPosition(_timelinePosition, _timelineDuration(video)),
        ),
      );

  VoidCallback? get _editAction => !_canEdit
      ? null
      : _captions.loadState.failed
      ? _handleProjectLoadError
      : _enterEditing;

  Widget _playbackPane(
    VideoInfo video, {
    required bool showEdit,
    required bool inline,
  }) {
    final state = _viewModel.state.current;
    return ListenableBuilder(
      listenable: _captions,
      // Only the filmstrip and precise time fields follow every position tick.
      child: _positionBuilder(
        video,
        (position) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _filmstrip(video, position),
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 8, 9, 0),
              child: _timecodes(video, position),
            ),
          ],
        ),
      ),
      builder: (context, timeline) => ClipPlaybackPanel(
        timeline: timeline!,
        buildTransport: inline
            ? (tools) => _inlineTransport(video, tools: tools)
            : null,
        header: TimelineHeader(
          loadFailed: _captions.loadState.failed,
          showEdit: showEdit,
          onEdit: _editAction,
          sourceAudio: video.hasAudio && _captions.ready
              ? SourceAudioButton(
                  muted: _captions.sourceMuted,
                  onChanged: _canEdit ? _captions.setSourceMuted : null,
                )
              : null,
          crop: _cropControls(video),
          loading: _captions.loading,
          layerCount: _captions.layers.length,
          outsideCount: _outsideCount(state),
          trimControls: _trimControls(video),
          position: state.previewError == null
              ? null
              : _positionBuilder(video, (position) {
                  final clock = _trimClock ?? _selectionMap();
                  return Text(
                    context.l10n.playbackPosition(
                      timecode(clock.timelineSource(position)),
                      timecode(video.duration),
                    ),
                    style: _timeStyle.copyWith(
                      color: Theme.of(context).textColorSecondary,
                    ),
                  );
                }),
        ),
      ),
    );
  }

  Widget _preview(VideoInfo video, {required bool inline}) {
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
      return ListenableBuilder(
        listenable: _captions,
        builder: (context, _) => _previewWithControls(
          video,
          sourceFormat: sourceFormat,
          inline: inline,
        ),
      );
    }
    return Center(
      child: PunkScrollView(
        background: theme.inputBackground,
        fadeExtent: 12,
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
              const Gap(10),
              Text(l10n.previewUnavailable),
              const Gap(6),
              Text(
                switch (_player.previewFailure) {
                  PreviewDecodeFailure.damaged => l10n.previewCorrupt,
                  PreviewDecodeFailure.input => l10n.previewReadError,
                  PreviewDecodeFailure.codec => l10n.previewCodecError,
                  PreviewDecodeFailure.device => l10n.previewDeviceError,
                  null => localizedFailure(error, l10n),
                },
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.textColorSecondary, fontSize: 12),
              ),
              const Gap(10),
              CustomButton(
                text: l10n.clipTagsRetry,
                style: CustomButtonStyle.secondary,
                onTap: _canEdit ? () => _retryPreview(video) : null,
              ),
              if (sourceFormat != null) ...[
                const Gap(10),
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
      ),
    );
  }

  /// The zoom center of the selected effect can be placed on the video.
  Widget? _effectFocus(VideoInfo video, bool playing) {
    final layer = _captions.selected;
    if (!_editing ||
        !_canEdit ||
        playing ||
        layer == null ||
        _captions.groupSelected ||
        layer.effect?.hasFocus != true) {
      return null;
    }
    void move(Offset point, {Object? coalesceKey}) {
      final current = _captions.selected;
      if (current == null || current.id != layer.id) return;
      _captions.update(
        current.copyWith(
          x: point.dx.clamp(0.0, 1.0),
          y: point.dy.clamp(0.0, 1.0),
        ),
        coalesceKey: coalesceKey,
      );
    }

    return Center(
      child: AspectRatio(
        aspectRatio: _canvasSize(video).aspectRatio,
        child: EffectFocusOverlay(
          key: ValueKey(('effect-focus', layer.id)),
          focus: Offset(layer.x, layer.y),
          onStart: _captions.beginGesture,
          onMove: move,
          onEnd: _captions.endGesture,
          onCancel: _captions.cancelGesture,
          tracking: () => _captions.gestureActive,
          onNudge: (delta) {
            final current = _captions.selected;
            if (current == null || current.id != layer.id) return;
            move(
              Offset(current.x, current.y) + delta,
              coalesceKey: ('effect-focus', layer.id),
            );
          },
        ),
      ),
    );
  }

  Widget _textPreview(VideoInfo video, bool playing) {
    final size = _canvasSize(video);
    return Center(
      child: AspectRatio(
        aspectRatio: size.aspectRatio,
        child: ClipRect(
          child: StreamBuilder<Duration>(
            stream: _positions,
            initialData: _monitorPosition,
            builder: (context, snapshot) => CaptionOverlay(
              captions: _visibleLayers
                  .where((layer) => layer.isForeground)
                  .toList(),
              stickers: _stickers.sources,
              position: _textPosition(snapshot.data ?? Duration.zero),
              canvasSize: size,
              selectedId: _captions.selected?.id,
              editing: _editing && _canEdit && !playing,
              onSelect: _selectPreviewLayer,
              onChanged: (layer) {
                // A pose comes from a projected pass. Keep the saved timing
                // and edit only the geometry of the original layer.
                final current = _captions.selected;
                if (!_captions.gestureActive || current?.id != layer.id) return;
                _captions.update(
                  current!.copyWith(
                    x: layer.x,
                    y: layer.y,
                    angle: layer.angle,
                    width: layer.width,
                    fontSize: layer.fontSize,
                  ),
                );
              },
              onEditStart: _captions.beginGesture,
              onEditEnd: _captions.endGesture,
              onEditCancel: _captions.cancelGesture,
              onDoubleTap: (id) {
                final layer = _captions.selected;
                if (layer != null && layer.id == id) _inspectLayer(layer);
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _previewClock(
    VideoInfo video,
    TextStyle style, {
    bool compact = false,
  }) => StreamBuilder<Duration>(
    stream: _positions,
    initialData: _monitorPosition,
    builder: (context, snapshot) {
      if (_editing) {
        // The layer editor shows video time, also in the margins. A trim
        // drag keeps the clock it started with, like the ruler.
        final clock = _trimClock ?? _selectionMap();
        return PreviewPosition(
          position: VideoClock(clock.start).show(
            _displayPosition(
              _resultPosition(snapshot.data ?? _monitorPosition),
              _timelineDuration(video),
            ),
          ),
          duration: clock.duration,
          edited: true,
          style: style,
        );
      }
      final duration = _player.editMap?.duration ?? video.duration;
      return PreviewPosition(
        position: _displayPosition(
          _textPosition(snapshot.data ?? _monitorPosition),
          duration,
        ),
        duration: duration,
        edited: _player.edited,
        compact: compact,
        style: style,
      );
    },
  );

  Widget _speedControl({
    required Color background,
    required Color foreground,
    bool inline = false,
  }) => StreamBuilder<double>(
    stream: _player.rates,
    initialData: _player.rate,
    builder: (context, snapshot) => PreviewSpeedControl(
      inline: inline,
      rate: snapshot.data ?? _player.rate,
      onChanged: _canEdit ? _changePreviewSpeed : null,
      background: background,
      foreground: foreground,
    ),
  );

  Widget _volumeControl({
    required Color background,
    required Color foreground,
    bool inline = false,
  }) => StreamBuilder<double>(
    stream: _player.volumes,
    initialData: _player.volume,
    builder: (context, snapshot) => PreviewVolumeControl(
      inline: inline,
      value: (snapshot.data ?? _player.volume).clamp(0.0, 100.0),
      onChanged: _canEdit ? _changePreviewVolume : null,
      onToggleMute: _canEdit ? _changePreviewVolume : null,
      background: background,
      foreground: foreground,
    ),
  );

  Widget _inlineTransport(VideoInfo video, {Widget? tools}) {
    final theme = Theme.of(context);
    final volume = _volumeControl(
      inline: true,
      background: Colors.transparent,
      foreground: theme.textColorSecondary,
    );
    final speed = _speedControl(
      inline: true,
      background: theme.surfacePrimary,
      foreground: theme.textColorPrimary,
    );
    final clock = _previewClock(
      video,
      _timeStyle.copyWith(
        color: theme.textColorPrimary,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
      compact: true,
    );
    return StreamBuilder<bool>(
      stream: _player.playback,
      initialData: _isPlaying,
      builder: (context, snapshot) => PreviewTransport(
        tools: tools,
        onExpand: _togglePreviewSize,
        expanded: _previewExpanded,
        volume: volume,
        speed: speed,
        clock: clock,
        playing: snapshot.data ?? false,
        onTogglePlayback: _canEdit ? _togglePlayback : null,
        onPreviousFrame: _canEdit
            ? () => _stepTimeline(video, TimelineTarget.playhead, -1)
            : null,
        onNextFrame: _canEdit
            ? () => _stepTimeline(video, TimelineTarget.playhead, 1)
            : null,
        onCopyFrame: _canEdit && !_copyingFrame ? _copyPreviewFrame : null,
      ),
    );
  }

  Widget _previewWithControls(
    VideoInfo video, {
    required bool inline,
    required String? sourceFormat,
  }) {
    final l10n = context.l10n;
    final effects = EffectFrame.track(
      _visibleLayers,
      _canvasSize(video).aspectRatio,
    );
    Widget filter(Widget child) => StreamBuilder<Duration>(
      stream: effects == null ? null : _positions,
      initialData: _monitorPosition,
      builder: (context, snapshot) => EffectPreview(
        frame: effects?.sample(
          _textPosition(snapshot.data ?? _monitorPosition),
        ),
        onUnsupported: () {
          if (!mounted || _warnedAboutEffects) return;
          _warnedAboutEffects = true;
          _notify(l10n.effectPreviewUnavailable);
        },
        child: child,
      ),
    );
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
        final size = video.frameSize;
        final adjusting = _framing.editing && size != null;
        final applied = adjusting ? null : _framing.applied;
        if (size != null) {
          final crop = applied?.sourceSize(size) ?? size;
          final scale = math.min(
            constraints.maxWidth / crop.width,
            constraints.maxHeight / crop.height,
          );
          _monitor.layout(
            math.max(size.width, size.height) *
                scale *
                MediaQuery.devicePixelRatioOf(context),
          );
        } else {
          _monitor.layout(960);
        }
        final viewport = PreviewViewport(
          available: constraints.biggest,
          sourceSize: size,
          crop: applied,
          filter: adjusting ? null : filter,
          child: _player.buildVideo(),
        );
        if (adjusting) {
          return Stack(
            fit: StackFit.expand,
            children: [
              viewport,
              ValueListenableBuilder(
                valueListenable: _framing.draft,
                builder: (context, draft, _) => draft == null
                    ? const SizedBox.shrink()
                    : CropOverlay(
                        source: size,
                        crop: draft,
                        onChanged: _framing.move,
                        label: l10n.cropFrame,
                      ),
              ),
            ],
          );
        }
        final settingsWidth = headingSharesPlaybackRow
            ? headingMaxWidth
            : math.max(headingMaxWidth, constraints.maxWidth * .62 - 18);
        final infoWidth = math.max(
          0.0,
          constraints.maxWidth - settingsWidth - 36,
        );
        Widget preview(bool playing) => Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: _canEdit ? _togglePlayback : null,
              child: viewport,
            ),
            ?_effectFocus(video, playing),
            if (_visibleLayers.any((layer) => layer.isForeground))
              _textPreview(video, playing),
            PositionedDirectional(
              top: headingInset,
              start: 10,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: settingsWidth),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!inline) ...[
                        _speedControl(
                          background: overlay,
                          foreground: foreground,
                        ),
                        const Gap(6),
                      ],
                      ListenableBuilder(
                        listenable: _monitor,
                        builder: (context, _) => PreviewQualityControl(
                          quality: _monitor.quality,
                          source: video.frameSize,
                          activeHeight: _monitor.activeHeight(playing),
                          compact: settingsWidth < 285,
                          onChanged: _canEdit ? _setPreviewQuality : null,
                          background: overlay,
                          foreground: foreground,
                        ),
                      ),
                    ],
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
                    constraints: BoxConstraints(
                      maxWidth: math.min(headingMaxWidth, infoWidth),
                    ),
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
            if (!inline)
              PositionedDirectional(
                start: 10,
                end: 16,
                bottom: compact ? 4 : 10,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_editing) ...[
                      RippleIcon(
                        size: 16,
                        padding: 6,
                        borderRadius: BorderRadius.circular(6),
                        background: overlay,
                        hoverColor: foreground.withValues(alpha: .16),
                        tooltip: playing
                            ? l10n.pausePlaybackShortcut
                            : l10n.playSegmentShortcut,
                        onTap: _canEdit ? _togglePlayback : null,
                        iconWidget: PunkIcon(
                          playing ? PunkGlyph.pause : PunkGlyph.play,
                          size: 16,
                          color: foreground,
                        ),
                      ),
                      const Gap(6),
                    ],
                    _volumeControl(background: overlay, foreground: foreground),
                    if (_canEdit)
                      PreviewCopyFrameButton(
                        playing: playing,
                        onCopyFrame: _copyingFrame ? null : _copyPreviewFrame,
                        background: overlay,
                        foreground: foreground,
                      ),
                    if (constraints.maxHeight >= textScaler.scale(14) + 24)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(start: 6),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerEnd,
                            child: chip(_previewClock(video, chipStyle)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
        return StreamBuilder<bool>(
          key: ValueKey(_player.edited),
          stream: _player.playback,
          initialData: _isPlaying,
          builder: (context, snapshot) {
            final playing = snapshot.data ?? false;
            final picture = Listener(
              onPointerDown: (_) => releaseLayerFocus(),
              child: preview(playing),
            );
            if (inline) return picture;
            return PreviewPlaybackControls(
              playing: playing,
              layerEditor: _editing,
              hasLayers: _visibleLayers.isNotEmpty,
              onTogglePlayback: _canEdit ? _togglePlayback : null,
              iconSize: playbackIconSize,
              padding: playbackPadding,
              background: overlay,
              foreground: foreground,
              child: picture,
            );
          },
        );
      },
    );
  }

  /// The transport and arrow keys share the same frame grid and time edits.
  void _stepTimeline(VideoInfo video, TimelineTarget target, int direction) {
    final duration = _timelineDuration(video);
    final next = _keyStep(
      video,
      target,
      direction,
      _displayPosition(_timelinePosition, duration),
    );
    if (target == TimelineTarget.playhead) {
      if (_selectionMap().plan != null) {
        if (next != null) _seekLayer(_displayPosition(next, duration));
      } else {
        _returnToSource(seek: false);
        _viewModel.stepTimelinePosition(target, direction);
      }
    } else if (next != null) {
      // Holding an arrow key on a trim handle is one undo step.
      _applyTrim(target, next, coalesceKey: ('trim', target));
    }
  }

  ClipTimeline _filmstrip(VideoInfo video, Duration position) {
    final state = _viewModel.state.current;
    // During a trim drag, show the new cut on the ruler the drag started on.
    final frozen = _trimClock;
    final map = frozen ?? _selectionMap();
    final duration = _timelineDuration(video);
    return ClipTimeline(
      key: ObjectKey(video),
      duration: duration,
      timeMap: map,
      frameSize: video.frameSize,
      frameRate: video.averageFrameRate,
      minimumRange: state.minimumClip,
      start: frozen?.timelinePosition(state.start) ?? state.start,
      end: frozen?.timelinePosition(state.end) ?? map.timelineEnd,
      clockOrigin: map.start,
      position: position,
      thumbnails: state.frames,
      frameWindow: state.frameWindow,
      framePositions: state.framePositions,
      onEditedThumbnailsRequested: _viewModel.setEditedThumbnails,
      onThumbnailsRequested: _viewModel.setThumbnailCount,
      enabled: _canEdit,
      onTrimBegin: () {
        _trimClock = map;
        _captions.beginGesture();
      },
      onTrimEnd: () {
        _trimClock = null;
        if (_captions.gestureActive) {
          _recordFraming();
          _captions.endGesture();
        } else {
          // Undo ended the gesture during the drag. Keep what it restored.
          _syncFraming();
        }
        _showTrimBoundary();
      },
      onTrimCancel: () {
        _trimClock = null;
        if (!mounted || !identical(video, _captions.source)) return;
        if (_captions.loadState.failed) {
          // A temporary recovery selection has no writable project history.
          _viewModel.restoreRange(video, state.start, state.end);
        } else {
          _captions.cancelGesture();
        }
      },
      onStart: (value) {
        if (_captions.gestureActive || _captions.loadState.failed) {
          _applyTrim(TimelineTarget.start, value);
        }
      },
      onEnd: (value) {
        if (_captions.gestureActive || _captions.loadState.failed) {
          _applyTrim(TimelineTarget.end, value);
        }
      },
      onSeek: (position) => _seekLayer(position, preservePlayback: true),
      stepPreview: (target, direction, playhead) =>
          _keyStep(video, target, direction, playhead),
      onStep: (target, direction) => _stepTimeline(video, target, direction),
      onPreviewStart: () {
        final clock = _selectionMap();
        if (clock.plan != null) {
          _playTimed(clock);
        } else {
          _returnToSource();
          _viewModel.previewStart();
        }
      },
      onPreviewEnd: () {
        final clock = _selectionMap();
        if (clock.plan != null) {
          final last = clock.duration - const Duration(seconds: 2);
          _playTimed(clock, position: last.isNegative ? Duration.zero : last);
        } else {
          _returnToSource();
          _viewModel.previewEnd();
        }
      },
    );
  }

  TrimControls _trimControls(VideoInfo video) {
    // Resolve the playhead on activation so the toolbar can stay mounted
    // while playback advances or a time edit changes the timeline.
    void setEdge(TimelineTarget target) {
      final position = _displayPosition(
        _timelinePosition,
        _timelineDuration(video),
      );
      _applyTrim(target, _trimEdge(target, position));
    }

    return TrimControls(
      onSetStart: _canEdit ? () => setEdge(TimelineTarget.start) : null,
      onSetEnd: _canEdit ? () => setEdge(TimelineTarget.end) : null,
      onReset: _canEdit ? _resetTrim : null,
    );
  }

  /// Start and End always use recording time. The playhead uses video time
  /// in the layer editor and recording time in the simple trim view.
  Widget _timecodes(
    VideoInfo video,
    Duration position, {
    bool layerEditor = false,
  }) {
    return ListenableBuilder(
      listenable: _captions,
      builder: (context, _) {
        final state = _viewModel.state.current;
        // A trim drag keeps the clock it started with, like the ruler.
        final live = _selectionMap();
        final playhead = timecodePlayhead(
          layerEditor: layerEditor,
          map: _trimClock ?? live,
          timeline: position,
          recording: _position,
          seekVideo: _seekLayer,
          seekRecording: _seekSource,
        );
        return TimelineTimecodes(
          key: ValueKey(video.path),
          outputDuration: live.plan?.duration,
          duration: video.duration,
          minimumRange: state.minimumClip,
          start: state.start,
          end: state.end,
          position: playhead.position,
          playheadDuration: layerEditor ? _timelineDuration(video) : null,
          clock: playhead.clock,
          layerEditor: layerEditor,
          enabled: _canEdit,
          onStart: (source) => _applyTrim(TimelineTarget.start, source),
          onEnd: (source) => _applyTrim(TimelineTarget.end, source),
          onSeek: playhead.onSeek,
        );
      },
    );
  }

  (List<Caption>, Duration, Duration)? _countedSelection;
  int _excludedLayers = 0;

  // The simple timeline rebuilds on every playback tick. Count only when
  // the immutable layer list or the half-open trim interval changes.
  int _outsideCount(EditorState state) {
    final layers = _captions.layers;
    final selection = (layers, state.start, state.end);
    if (selection != _countedSelection) {
      _countedSelection = selection;
      final map = _selectionMap();
      _excludedLayers = layers.where((layer) => !map.includes(layer)).length;
    }
    return _excludedLayers;
  }

  Widget _exportDrawer(VideoInfo video) {
    final state = _viewModel.state.current;
    final clock = _selectionMap();
    final duration = clock.duration;
    final client = TikTokClient.shared;
    final plan = _exportPlan(video, clock);
    final recovery = _captions.loadState.failed;
    return ExportDrawer(
      video: video,
      frames: state.exportFrames(clock),
      start: state.start,
      end: state.end,
      outputDuration: duration,
      outsideCount: recovery ? 0 : _outsideCount(state),
      profile: _profile,
      phoneAvailable: phoneTransferEnabled && !recovery,
      audioAvailable: !recovery,
      tikTokAvailable: client != null && !recovery,
      onProfileChanged: _canEdit
          ? (profile) => setState(() => _profile = profile)
          : null,
      onClose: _canEdit ? () => setState(() => _exportOpen = false) : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (recovery)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(projectProblem(context, _captions.loadState)),
            ),
          ExportPanel(
            withoutLayers: recovery,
            profile: _profile,
            audioFormat: _audioFormat,
            onAudioFormatChanged: _canEdit
                ? (format) => setState(() => _audioFormat = format)
                : null,
            plan: plan,
            speed: _effectiveExportSpeed,
            interpolation: _interpolationFor(video, clock, plan),
            onInterpolationChanged: _canEdit ? _setInterpolation : null,
            encoderLabel: _gpuDetectionPending
                ? context.l10n.exportEncoderPending
                : null,
            fastUnavailableReason: _fastUnavailableReason(context.l10n),
            onSpeedChanged: _exporting ? null : _setExportSpeed,
            onExport:
                _canEdit &&
                    (_captions.ready || _captions.canExportWithoutLayers)
                ? () => _export(withoutLayers: recovery)
                : null,
            starting: _startingExport,
            postOptionsBuilder: !recovery && _profile == ExportProfile.tiktok
                ? (enabled) => AbsorbPointer(
                    absorbing: _startingExport || _exporting,
                    child: TikTokExportOptions(
                      key: ValueKey(_postRevision),
                      settings: _settings,
                      client: client!,
                      draft: _draft,
                      duration: duration,
                      onPost:
                          enabled &&
                              _canEdit &&
                              _captions.ready &&
                              state.previewError == null
                          ? (submission) => _export(submission: submission)
                          : null,
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Widget _errorPanel(Object error) {
    final theme = Theme.of(context);
    final errorColor = theme.colorScheme.error;
    return PunkSurface(
      depth: PunkDepth.inset,
      padding: const EdgeInsets.all(12),
      child: SelectableText(
        localizedFailure(error, context.l10n),
        style: TextStyle(color: errorColor),
      ),
    );
  }

  Widget _operationProgress(String message, {VoidCallback? onCancel}) =>
      Positioned(
        left: 16,
        right: 16,
        bottom: 16,
        child: Center(
          child: SizedBox(
            width: 320,
            child: PunkSurface(
              depth: PunkDepth.floating,
              radius: 18,
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          message,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (onCancel != null) ...[
                        const Gap(8),
                        CustomButton(
                          text: MaterialLocalizations.of(context)
                              .cancelButtonLabel,
                          style: CustomButtonStyle.secondary,
                          onTap: onCancel,
                        ),
                      ],
                    ],
                  ),
                  const Gap(8),
                  const PunkProgressBar(),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _dropOverlay() {
    final theme = Theme.of(context);
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: PunkSurface(
          depth: PunkDepth.inset,
          radius: 24,
          color: theme.surfaceSecondary.withValues(alpha: .96),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PunkIcon(
                  PunkGlyph.download,
                  color: theme.accentColor,
                  size: 44,
                ),
                const Gap(9),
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
