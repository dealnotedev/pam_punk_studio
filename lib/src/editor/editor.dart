import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/app_settings.dart';
import '../app/preview_quality.dart';
import '../app/ui/buttons.dart';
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
import 'effects/effect_drawer.dart';
import 'effects/effect_frame.dart';
import 'effects/effect_kind.dart';
import 'effects/effect_preview.dart';
import 'editor_view_model.dart';
import 'fun/fun_library.dart';
import 'fun/fun_preset.dart';
import 'preview_monitor.dart';
import 'preview_playback_controls.dart';
import 'preview_quality_control.dart';
import 'preview_speed_control.dart';
import 'preview_viewport.dart';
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
import 'text/caption_timeline.dart';
import 'time/time_drawer.dart';
import 'time/time_edit.dart';
import 'time/time_map.dart';
import 'time/time_preview.dart';
import 'timeline_position.dart';
import 'timeline_timecodes.dart';
import 'trim_controls.dart';

const _timeStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

typedef _RelinkTarget = ({String path, ClipFileKey? expectedKey});

enum _EditorPanel { text, stickers, effects, time, sounds, fun, export }

_EditorPanel _panelFor(Caption layer) => layer.isTime
    ? _EditorPanel.time
    : layer.isEffect
    ? _EditorPanel.effects
    : layer.isSound
    ? _EditorPanel.sounds
    : layer.isSticker
    ? _EditorPanel.stickers
    : _EditorPanel.text;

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
  late final PreviewMonitor _monitor;
  late final EditorViewModel _viewModel;
  late final StreamSubscription<EditorState> _editorUpdates;
  late final AppLifecycleListener _lifecycle;

  VideoEngine? _engine;
  HardwareSupport? _hardware;
  ExportSession? _exportSession;
  final _stickers = StickerLibrary(builtIns: stickerPack);
  final _fun = FunLibrary();
  SoundLibrary? _sounds;
  late final SoundPreview _audio;
  late final TimePreview _timed = TimePreview(
    onPressure: (slow) => _monitor.timedSample(slow),
    onChanged: () {
      if (mounted && !_exiting) {
        setState(() {});
      }
    },
    onAudioError: _audioUnavailable,
    onError: () {
      if (mounted && !_exiting) _notify(context.l10n.timePreviewFailed);
    },
  );
  List<Caption> _previousTiming = const [];
  Stream<Duration> get _positions =>
      _timed.active ? _timed.positions : _player.stream.position;
  Duration get _monitorPosition =>
      _timed.active ? _timed.position : _player.state.position;
  bool get _isPlaying => _timed.active ? _timed.playing : _player.state.playing;
  List<Caption> get _visibleLayers =>
      _timed.active ? _timed.layers : _captions.layers;
  Future<void>? _openingAudio;
  List<Caption> _soundLayers = const [];
  Map<String, SoundSource> get _sources => _sounds?.sources ?? const {};
  late final _captions =
      CaptionController(
          onFailure: _captionFailure,
          loadStickers: _restoreStickers,
          loadSounds: _restoreSounds,
        )
        ..addListener(_followSelection)
        ..addListener(_syncAudio)
        ..addListener(_timingChanged);
  static const _stickerExtensions = ['png', 'jpg', 'jpeg', 'gif', 'webp'];
  bool _importing = false;
  final _textFocus = FocusNode();
  _EditorPanel _panel = _EditorPanel.export;
  bool _warnedAboutEffects = false;
  bool _warnedAboutAudio = false;
  bool _panelOpen = false;
  bool get _exportOpen => _panelOpen && _panel == _EditorPanel.export;
  bool get _layersOpen => _panelOpen && !_exportOpen;
  bool get _soundPanelOpen =>
      _layersOpen &&
      (_panel == _EditorPanel.sounds || _panel == _EditorPanel.fun);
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
      _importing ||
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
      _profile.planFor(
        video,
        duration,
        _plannedEncoder,
        crop: _tikTokCrop,
        addedSound: _soundLayers.any(
          (layer) =>
              audible(layer) &&
              layer.start < _viewModel.state.current.end &&
              layer.end > _viewModel.state.current.start,
        ),
      );

  void _audioUnavailable() {
    if (!mounted || _exiting || _warnedAboutAudio) return;
    _warnedAboutAudio = true;
    _notify(context.l10n.previewAudioUnavailable);
  }

  @override
  void initState() {
    super.initState();
    _settings.exportSpeed.addListener(_onExportSpeedChanged);
    _player = Player();
    _audio = SoundPreview(_player, _audioUnavailable);
    _controller = VideoController(_player);
    _monitor = PreviewMonitor(
      selection: _settings.previewQuality,
      controller: _controller,
      timed: _timed,
    );
    _viewModel = EditorViewModel(
      playback: _MediaKitEditorPlayback(_player),
      onAudioUnavailable: _audioUnavailable,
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
        unawaited(_timed.clear());
        _cachedTiming = null;
        _previousTiming = const [];
        _draft.dispose();
        _draft = TikTokDraft();
        _draftSource = editorState.video;
        _monitor.open(_draftSource);
        _panelOpen = false;
        _panel = _EditorPanel.export;
        _warnedAboutAudio = false;
        _audio.stop();
        _stickers.retain(const {});
        unawaited(_captions.open(editorState.video));
      }
      _selectedClip.value = editorState.selectedPath;
      _catalog.select(editorState.video);
      setState(() {});
    });
    _lifecycle = AppLifecycleListener(
      onResume: _missingClips.refresh,
      onExitRequested: () async {
        _exiting = true;
        _audio.stop();
        await _timed.clear();
        await _exportSession?.cancel();
        await _pendingRecycle?.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        );
        await Future.wait([
          _catalog.pendingWrite,
          _catalogStore.pendingWrite,
          _settings.pendingWrite,
          _captions.flush(),
          _stickers.pendingWrite,
          if (_sounds != null) _sounds!.pendingWrite,
          _fun.pendingWrite,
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
    _textFocus.dispose();
    _audio.dispose();
    _monitor.dispose();
    unawaited(_timed.dispose());
    _captions.dispose();
    _stickers.dispose();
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

  Future<void> _setPreviewQuality(PreviewQuality quality) async {
    try {
      await _settings.setPreviewQuality(quality);
    } catch (_) {
      if (mounted && !_exiting) _notify(context.l10n.previewQualitySaveFailed);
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
    _returnToSource(seek: false);
    _dragging = false;
    await _viewModel.loadClip(path);
  }

  Future<void> _returnToGallery() async {
    if (!_canEdit) return;
    _returnToSource(seek: false);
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
        if (mounted &&
            _draftSource != null &&
            clipPathKey(path) == clipPathKey(_draftSource!.path)) {
          await _timed.clear();
        }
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
    if (mounted) _timed.changeVolume(_player.state.volume);
    if (mounted && error != null) {
      final l10n = context.l10n;
      _notify(l10n.previewVolumeChangeFailed(localizedFailure(error, l10n)));
    }
  }

  Future<void> _changePreviewSpeed(double rate) async {
    final error = await _viewModel.setPlaybackRate(rate);
    if (mounted && error == null) _timed.changeRate(rate);
    if (mounted && error != null) {
      final l10n = context.l10n;
      _notify(
        l10n.previewPlaybackSpeedChangeFailed(localizedFailure(error, l10n)),
      );
    }
  }

  void _followSelection() {
    final layer = _captions.selected;
    if (!_layersOpen || layer == null || !mounted) return;
    if (_panel == _EditorPanel.fun && layer.groupId != null) return;
    final panel = _panelFor(layer);
    if (_panel == panel) return;
    _textFocus.unfocus();
    setState(() => _panel = panel);
  }

  bool _missingSticker(Caption layer) =>
      layer.isSticker && !_stickers.sources.containsKey(layer.stickerId);

  bool _checkStickers({Duration? at}) {
    final state = _viewModel.state.current;
    final missing = _captions.layers.any(
      (layer) =>
          _missingSticker(layer) &&
          (at != null
              ? layer.visibleAt(at)
              : layer.start < state.end && layer.end > state.start),
    );
    if (missing) _notify(context.l10n.stickerMissing);
    return !missing;
  }

  Future<void> _restoreStickers(Set<String> ids) async {
    final video = _draftSource;
    var missing = false;
    for (final id in ids) {
      if (!mounted || !identical(video, _draftSource)) return;
      try {
        await _stickers.load(id);
      } catch (error) {
        // Keep the layer editable so the user can re-import or remove it.
        missing = true;
        debugPrint('Could not restore a sticker: $error');
      }
    }
    if (missing && mounted && identical(video, _draftSource)) {
      _notify(context.l10n.stickerMissing);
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

  Future<void> _addSticker({String? id, File? file}) async {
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
        if (file == null) {
          final selected = await openFile(
            acceptedTypeGroups: [
              XTypeGroup(
                label: l10n.stickerTitle,
                extensions: _stickerExtensions,
              ),
            ],
          );
          if (selected == null || !mounted || _exiting) return;
          file = File(selected.path);
        }
        source = await _stickers.importFile(file);
      }
    } catch (error) {
      if (mounted && !_exiting) {
        _notify(switch (error) {
          StickerImportFailure.unsupported => l10n.stickerUnsupported,
          StickerImportFailure.imageTooLarge => l10n.stickerImageTooLarge,
          StickerImportFailure.animationTooLarge =>
            l10n.stickerAnimationTooLarge,
          StickerImportFailure.fileTooLarge => l10n.stickerFileTooLarge,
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
    setState(() {
      _panel = _EditorPanel.stickers;
      _panelOpen = true;
    });
    unawaited(_updateLibrary(_stickers.recordUse(source.id)));
  }

  static const _soundExtensions = ['mp3', 'wav'];

  Future<void> _openAudio() => _openingAudio ??= _readAudio();

  Future<void> _readAudio() async {
    try {
      final engine = await _loadEngine();
      final library = SoundLibrary(ffmpeg: engine.ffmpegPath);
      await library.open();
      _sounds = library;
      try {
        await _fun.open(library.sources);
      } catch (error) {
        if (mounted && !_exiting) _notify(context.l10n.funLibraryFailed);
      }
    } catch (error) {
      _openingAudio = null;
      rethrow;
    }
  }

  void _syncAudio({bool force = false}) {
    final layers = _captions.layers.where((l) => l.isSound).toList();
    if (!force && listEquals(layers, _soundLayers)) return;
    _soundLayers = layers;
    _audio.update(soundTrack(layers, _sources));
  }

  Future<void> _restoreSounds(Set<String> ids) async {
    if (ids.isEmpty) return;
    final video = _draftSource;
    try {
      await _openAudio();
    } catch (error) {
      debugPrint('Could not open sound library: $error');
    }
    if (mounted &&
        !_exiting &&
        identical(video, _draftSource) &&
        !ids.every(_sources.containsKey)) {
      _notify(context.l10n.soundMissing);
    }
  }

  Future<void> _importSound({File? file}) async {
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
      if (file == null) {
        final chosen = await openFile(
          acceptedTypeGroups: [
            XTypeGroup(label: l10n.soundTitle, extensions: _soundExtensions),
          ],
        );
        if (chosen == null || !mounted || _exiting) return;
        file = File(chosen.path);
      }
      await _openAudio();
      if (!mounted || _exiting) return;
      sound = await _sounds!.importFile(file);
    } catch (error) {
      if (mounted && !_exiting) {
        _notify(switch (error) {
          SoundImportFailure.size ||
          SoundImportFailure.duration => l10n.soundTooLarge,
          SoundImportFailure.capacity => l10n.soundLimit,
          _ => l10n.soundImportFailed,
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    if (!mounted || !_canEdit || !identical(video, _draftSource)) return;
    final restored = missing.where((l) => l.soundId == sound.id).firstOrNull;
    setState(() {
      _panel = _EditorPanel.sounds;
      _panelOpen = true;
    });
    if (restored == null) {
      _addSound(sound);
    } else {
      _syncAudio(force: true);
      _selectLayer(restored);
    }
  }

  Duration _insertionTime(Duration length) {
    final state = _viewModel.state.current;
    var from = _position;
    if (from < state.start) from = state.start;
    if (from > state.end) from = state.end;
    if (state.end - from < const Duration(milliseconds: 100)) {
      from = state.end - length;
      if (from < state.start) from = state.start;
    }
    return from;
  }

  TimeMap? _cachedTiming;

  TimeMap _selectionMap() {
    final state = _viewModel.state.current;
    final cached = _cachedTiming;
    if (cached != null &&
        cached.start == state.start &&
        cached.end == state.end) {
      return cached;
    }
    return _cachedTiming = TimeMap(
      layers: _captions.layers,
      start: state.start,
      end: state.end,
    );
  }

  void _returnToSource({bool seek = true}) {
    if (!_timed.active) return;
    final position = _position;
    _timed.hide();
    if (seek && _canEdit) _viewModel.seekPrecisely(position);
    if (mounted && !_exiting) setState(() {});
  }

  void _seekSource(Duration position) {
    _returnToSource(seek: false);
    _viewModel.seekPrecisely(position);
    _warmPreview(position);
  }

  void _warmPreview(Duration position, {bool opening = false}) {
    final video = _viewModel.state.current.video;
    final engine = _engine;
    if (video == null || engine == null || _timed.active) return;
    if (!opening &&
        _panel != _EditorPanel.time &&
        _panel != _EditorPanel.fun &&
        _previousTiming.isEmpty) {
      return;
    }
    _timed.prepare(video: video, ffmpeg: engine.ffmpegPath, position: position);
  }

  void _seekLayer(Duration position) {
    final clock = _timed.clock;
    if (clock != null &&
        _captions.selected?.isTime == true &&
        position >= clock.start &&
        position < clock.end) {
      _timed.seek(clock.outputAt(position));
    } else {
      _seekSource(position);
    }
  }

  void _trimStart(Duration position) {
    _returnToSource();
    _viewModel.setStart(position);
  }

  void _trimEnd(Duration position) {
    _returnToSource();
    _viewModel.setEnd(position);
  }

  void _resetTrim() {
    _returnToSource();
    _viewModel.resetRange();
  }

  void _addTime(TimeKind kind) {
    if (!_canEdit || !_captions.ready) return;
    final start = _insertionTime(kind.duration);
    final end = _viewModel.state.current.end;
    final next = _captions.layers
        .where((l) => l.isTime && l.start > start)
        .firstOrNull
        ?.start;
    final last = next != null && next < end ? next : end;
    if (!_captions.addTime(
      timing: TimeEdit.defaults(kind),
      start: start,
      end: start + kind.duration > last ? last : start + kind.duration,
    )) {
      _notify(context.l10n.timeCollision);
      return;
    }
  }

  void _timingChanged() {
    final edits = _captions.layers.where((l) => l.isTime).toList();
    if (listEquals(_previousTiming, edits)) {
      _timed.update(_captions.layers, _sources);
      return;
    }
    final previous = _previousTiming;
    _cachedTiming = null;
    _previousTiming = edits;
    if (!_canEdit || !_captions.ready || !mounted || _exiting) return;
    final layer = _captions.selected;
    if (layer != null &&
        layer.isTime &&
        !layer.bypassed &&
        _panel == _EditorPanel.time &&
        !previous.contains(layer)) {
      _playTimed(
        TimeMap(layers: _captions.layers, start: layer.start, end: layer.end),
        adjust: previous.any((old) => old.id == layer.id),
      );
    } else {
      _returnToSource();
      if (edits.any((l) => !l.bypassed)) _warmPreview(_position);
    }
  }

  void _playTimed(
    TimeMap clock, {
    Duration position = Duration.zero,
    bool adjust = false,
  }) {
    final video = _viewModel.state.current.video;
    final engine = _engine;
    if (video == null || engine == null || !_canEdit) return;
    _audio.audition(null);
    if (!_timed.active) unawaited(_pauseSource(video));
    _timed.show(
      video: video,
      ffmpeg: engine.ffmpegPath,
      map: clock,
      layers: _captions.layers,
      sources: _sources,
      rate: _player.state.rate,
      volume: _player.state.volume,
      position: position,
      adjust: adjust,
    );
  }

  Future<void> _pauseSource(VideoInfo video) async {
    try {
      await _viewModel.prepareForExport();
    } catch (error) {
      debugPrint('Could not pause source playback: $error');
      if (!mounted || _exiting || video != _draftSource || !_timed.active) {
        return;
      }
      _returnToSource(seek: false);
      _notify(context.l10n.timePreviewFailed);
    }
  }

  Future<void> _togglePlayback() async {
    if (!_canEdit) return;
    if (_timed.active && !_timed.completed) {
      _timed.toggle();
      return;
    }
    final clock = _selectionMap();
    if (clock.plan == null || _player.state.playing) {
      _returnToSource();
      await _viewModel.togglePlayback();
      return;
    }
    final pos = _position;
    _playTimed(
      clock,
      position: !_timed.active && pos >= clock.start && pos < clock.end
          ? clock.outputAt(pos)
          : Duration.zero,
    );
  }

  void _addSound(SoundSource sound) {
    if (!_canEdit || !_captions.ready) return;
    _audio.audition(null);
    final start = _insertionTime(sound.duration);
    final end = _viewModel.state.current.end;
    final to = start + sound.duration;
    _captions.addSound(
      id: sound.id,
      label: sound.label,
      start: start,
      end: to < end ? to : end,
      duration: sound.duration,
    );
    _seekSource(start);
  }

  Future<void> _insertPreset(FunPreset preset) async {
    if (!_canEdit || !_captions.ready) return;
    final video = _draftSource;
    final start = _insertionTime(preset.duration);
    final end = _viewModel.state.current.end;
    final layers = <Caption>[];
    _audio.audition(null);
    setState(() => _importing = true);
    try {
      for (final original in preset.layers) {
        final from = start + original.start;
        if (from >= end) continue;
        if (original.stickerId case final id?) {
          await _stickers.load(id);
        }
        if (original.isSound && !_sources.containsKey(original.soundId)) {
          throw const FormatException('Missing sound');
        }
        final layer = original.copyWith(start: from, end: start + original.end);
        layers.add(layer.end > end ? layer.trimTo(from, end) : layer);
      }
    } catch (error) {
      if (mounted && !_exiting) _notify(context.l10n.funMissing);
      return;
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    if (!mounted ||
        !_canEdit ||
        !identical(video, _draftSource) ||
        layers.isEmpty) {
      return;
    }
    if (!_captions.addPreset(preset.name, layers)) {
      _notify(context.l10n.timeCollision);
      return;
    }
    _previewLayer();
  }

  Future<bool> _savePreset(String name, List<Caption> layers) async {
    try {
      await _fun.save(name, layers);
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.funConfirm),
        content: Text('${preset.name}\n\n${l10n.funDeleteInfo}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.funDeleteAction),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _exiting) return;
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
    _notify(
      error is CaptionReadFailure
          ? context.l10n.captionReadFailed
          : context.l10n.captionSaveFailed,
    );
  }

  Duration get _position => _sourcePosition(_monitorPosition);

  Duration _sourcePosition(Duration reported) =>
      _timed.clock?.sourceAt(reported) ?? _textPosition(reported);

  Duration _textPosition(Duration reported) {
    if (_timed.active) {
      return playerFramePosition(
        reported,
        _viewModel.state.current.video?.averageFrameRate,
      );
    }
    final state = _viewModel.state.current;
    return state.precisePosition ??
        playerFramePosition(reported, state.video?.averageFrameRate);
  }

  TikTokCrop? get _previewCrop =>
      _profile == ExportProfile.tiktok &&
          (_panelOpen || _captions.layers.isNotEmpty)
      ? _tikTokCrop
      : null;

  Size _canvasSize(VideoInfo video) {
    final plan = _exportPlan(video, _selectionMap().duration);
    final source = video.frameSize;
    final region = source == null
        ? null
        : _previewCrop?.sourceSize(source) ?? source;
    if (plan != null && plan.crop == _previewCrop) {
      return Size(plan.width.toDouble(), plan.height.toDouble());
    }
    return region == null
        ? const Size(1920, 1080)
        : Size(region.width.toDouble(), region.height.toDouble());
  }

  Duration _samplePosition(Caption layer) {
    final length = layer.end - layer.start;
    return layer.start +
        switch (layer.effect) {
          EffectKind.punchZoom || EffectKind.spin => length * .16,
          EffectKind.smoothZoom => length * .65,
          null => Duration(microseconds: layer.motionMicroseconds),
          _ => Duration.zero,
        };
  }

  void _addLayer({StickerSource? sticker, EffectKind? effect}) {
    _returnToSource();
    if (!_canEdit || !_captions.ready) return;
    final state = _viewModel.state.current;
    final length = effect?.duration ?? const Duration(seconds: 2);
    final from = _insertionTime(length);
    final to = from + length;
    _captions.add(
      start: from,
      end: to < state.end ? to : state.end,
      text: sticker?.label ?? context.l10n.captionDefault,
      stickerId: sticker?.id,
      effect: effect,
    );
    final added = _captions.selected;
    _viewModel.seekPrecisely(
      effect != null && added != null ? _samplePosition(added) : from,
    );
  }

  void _selectLayer(Caption layer) {
    _returnToSource();
    if (_layersOpen && _panel != _panelFor(layer)) {
      _textFocus.unfocus();
      setState(() => _panel = _panelFor(layer));
    }
    _captions.select(layer.id);
    final time = _position;
    final inside = layer.visibleAt(time) && layer.motionAt(time).opacity > 0;
    _viewModel.seekPrecisely(inside ? time : _samplePosition(layer));
    if (layer.isTime) _warmPreview(layer.start);
  }

  Future<void> _openLayers(_EditorPanel panel) async {
    if (!_canEdit || _captions.loading) return;
    _returnToSource();
    final video = _viewModel.state.current.video;
    if (!_captions.ready) await _captions.open(video);
    if (!mounted ||
        !_canEdit ||
        !_captions.ready ||
        video != _viewModel.state.current.video) {
      return;
    }
    if (panel == _EditorPanel.time || panel == _EditorPanel.fun) {
      _warmPreview(_position, opening: true);
    }
    final stickers = panel == _EditorPanel.stickers;
    if (panel == _EditorPanel.sounds || panel == _EditorPanel.fun) {
      try {
        await _openAudio();
      } catch (error) {
        if (mounted) _notify(context.l10n.soundLibraryFailed);
        return;
      }
      if (!mounted || !_canEdit || !identical(video, _draftSource)) return;
    }
    _audio.audition(null);
    if (panel == _EditorPanel.fun) {
      _textFocus.unfocus();
      setState(() {
        _panel = panel;
        _panelOpen = true;
      });
      if (_captions.selected?.groupId == null) {
        _captions.select(
          _captions.layers
              .where((l) => l.groupId != null && l.visibleAt(_position))
              .firstOrNull
              ?.id,
        );
      }
      return;
    }
    if (stickers) {
      try {
        await _stickers.open();
      } catch (error) {
        if (mounted) _notify(context.l10n.stickerLibraryFailed);
      }
      if (!mounted || !_canEdit || !identical(video, _draftSource)) return;
    }
    final matching = _captions.layers.reversed.where(
      (l) => _panelFor(l) == panel,
    );
    if (matching.isNotEmpty) {
      final time = _position;
      final current = _captions.selected;
      final visible = matching.where((l) => l.visibleAt(time)).firstOrNull;
      // Opening the effects library between intervals must preserve the
      // intended insertion point for the next effect.
      if (panel == _EditorPanel.effects ||
          panel == _EditorPanel.sounds ||
          panel == _EditorPanel.time) {
        _captions.select(
          current != null &&
                  _panelFor(current) == panel &&
                  current.visibleAt(time)
              ? current.id
              : visible?.id,
        );
      } else {
        _selectLayer(
          current != null && _panelFor(current) == panel
              ? current
              : visible ?? matching.first,
        );
      }
    } else {
      _captions.select(null);
    }
    setState(() {
      _panel = panel;
      _panelOpen = true;
    });
  }

  void _closePanel() {
    _returnToSource();
    _audio.audition(null);
    _textFocus.unfocus();
    _captions.select(null);
    setState(() => _panelOpen = false);
  }

  void _previewLayer() {
    _textFocus.unfocus();
    _audio.audition(null);
    final group = _panel == _EditorPanel.fun && _captions.groupStart != null;
    final layer = _captions.selected;
    if (!group && layer == null) return;
    final start = group ? _captions.groupStart! : layer!.start;
    final end = group ? _captions.groupEnd! : layer!.end;
    final clock = TimeMap(layers: _captions.layers, start: start, end: end);
    if (clock.plan != null) {
      _playTimed(clock);
    } else {
      _returnToSource();
      _viewModel.previewFrom(start, until: end);
    }
  }

  Widget _layerDrawer() => _panel == _EditorPanel.time
      ? ListenableBuilder(
          listenable: _captions,
          builder: (context, _) => TimeDrawer(
            controller: _captions,
            onAdd: _addTime,
            onSelect: _selectLayer,
            onPreview: _previewLayer,
            onClose: _closePanel,
            onSeek: _seekLayer,
            outputDuration: _selectionMap().duration,
          ),
        )
      : _panel == _EditorPanel.sounds || _panel == _EditorPanel.fun
      ? SoundDrawer(
          controller: _captions,
          fun: _panel == _EditorPanel.fun,
          onFunChanged: (fun) =>
              _openLayers(fun ? _EditorPanel.fun : _EditorPanel.sounds),
          sources: _sources,
          presets: _fun.presets,
          importing: _importing,
          onImport: _importSound,
          onAdd: _addSound,
          onAudition: _audio.audition,
          onInsert: _insertPreset,
          onSave: _savePreset,
          onDelete: _deletePreset,
          onSelect: _selectLayer,
          onPreview: _previewLayer,
          onSeek: _seekSource,
          onClose: _closePanel,
          position: _position,
          positions: _positions.map(_sourcePosition),
        )
      : _panel == _EditorPanel.effects
      ? EffectDrawer(
          controller: _captions,
          onClose: _closePanel,
          onAdd: (kind) => _addLayer(effect: kind),
          onSelect: _selectLayer,
          onPreview: _previewLayer,
          onSeek: _seekSource,
        )
      : CaptionDrawer(
          onTime: () => _openLayers(_EditorPanel.time),
          controller: _captions,
          settings: _settings,
          textFocus: _textFocus,
          onClose: _closePanel,
          onAdd: _addLayer,
          onSelect: _selectLayer,
          stickers: _panel == _EditorPanel.stickers,
          library: _stickers,
          importing: _importing,
          onSticker: (id) => _addSticker(id: id),
          onImport: _addSticker,
          onFavorite: (id) => _updateLibrary(_stickers.toggleFavorite(id)),
          onSeek: _seekSource,
          onPreview: _previewLayer,
        );

  Future<void> _copyPreviewFrame() async {
    if (!_canEdit || _isPlaying || _copyingFrame) return;
    if (!_captions.ready || !_checkStickers(at: _position)) return;
    setState(() => _copyingFrame = true);
    try {
      final state = _viewModel.state.current;
      final layers = _visibleLayers;
      final position = _textPosition(_monitorPosition);
      final size = _canvasSize(state.video!);
      final crop = _previewCrop;
      final frame = _timed.active
          ? await _timed.screenshot()
          : await _viewModel.capturePausedFrame();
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
      if (mounted && !_exiting) setState(() => _copyingFrame = false);
    }
  }

  void _openExport() {
    _returnToSource();
    _audio.audition(null);
    if (!_canEdit) return;
    _textFocus.unfocus();
    _captions.select(null);
    setState(() {
      _panel = _EditorPanel.export;
      _panelOpen = true;
    });
  }

  Future<void> _export([TikTokSubmission? submission]) async {
    _returnToSource();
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
    if (!_checkStickers()) return;
    if (_soundLayers.any(
      (l) =>
          audible(l) &&
          l.start < selection.end &&
          l.end > selection.start &&
          !_sources.containsKey(l.soundId),
    )) {
      _notify(context.l10n.soundMissing);
      return;
    }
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
    if (_busy || video == null || _profile != profile || !_captions.ready) {
      return;
    }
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
    final clock = _selectionMap();
    final layers = clock.project(_captions.layers);
    final plan = _exportPlan(video, clock.duration);
    if (plan == null) return;
    final session = ExportSession.forClip(
      engine: engine,
      video: video,
      start: start,
      end: end,
      plan: plan,
      outputDirectory: VideoEngine.exportDirectory,
      timing: clock.plan,
      effects: EffectFrame.track(layers, plan.width / plan.height),
      audio: soundTrack(layers, _sources),
      overlays: captionOverlays(
        layers: layers,
        stickers: _stickers.sources,
        start: clock.plan == null ? start : Duration.zero,
        end: clock.plan == null ? end : clock.duration,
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
            unawaited(_togglePlayback()),
        if (_layersOpen) ...{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
              _captions.undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true):
              _captions.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): _captions.redo,
        },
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
              if (video != null &&
                  _captions.ready &&
                  details.files.length == 1) {
                final file = details.files.single;
                if (_soundExtensions.contains(
                  file.name.split('.').last.toLowerCase(),
                )) {
                  unawaited(_importSound(file: File(file.path)));
                  return;
                }
                if (_stickerExtensions.contains(
                  file.name.split('.').last.toLowerCase(),
                )) {
                  unawaited(_addSticker(file: File(file.path)));
                  return;
                }
              }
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
                  exportOpen: _panelOpen && openingPath == null,
                  exportPanel: video == null || openingPath != null
                      ? null
                      : _panel != _EditorPanel.export
                      ? _layerDrawer()
                      : ListenableBuilder(
                          listenable: _captions,
                          builder: (context, _) => _exportDrawer(video),
                        ),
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
                  combineAudio: constraints.maxWidth < 640,
                  compactTools:
                      compact ||
                      constraints.maxWidth < (_layersOpen ? 910 : 1000),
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
    required bool compactTools,
    required bool combineAudio,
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
        if (video != null)
          for (final (panel, icon, label) in [
            (_EditorPanel.text, PunkGlyph.text, l10n.captionTitle),
            (_EditorPanel.stickers, PunkGlyph.sticker, l10n.stickerTitle),
            (_EditorPanel.effects, PunkGlyph.effects, l10n.effectTitle),
            (_EditorPanel.time, PunkGlyph.speedTime, l10n.timeTitle),
            if (!_soundPanelOpen)
              (
                _EditorPanel.sounds,
                PunkGlyph.soundFx,
                combineAudio ? l10n.soundAndFun : l10n.soundTitle,
              ),
            if (!_soundPanelOpen && !combineAudio)
              (_EditorPanel.fun, PunkGlyph.fun, l10n.funTitle),
          ])
            if (!_panelOpen || _panel != panel) ...[
              const SizedBox(width: 8),
              ListenableBuilder(
                listenable: _captions,
                builder: (context, _) {
                  final enabled = _canEdit && !_captions.loading;
                  final hint = _captions.loading ? l10n.captionLoading : label;
                  if (compactTools ||
                      MediaQuery.textScalerOf(context).scale(14) > 19) {
                    return RippleIcon(
                      size: 19,
                      padding: 9,
                      borderRadius: buttonRadius,
                      background: theme.surfaceTertiary,
                      tooltip: hint,
                      onTap: enabled ? () => _openLayers(panel) : null,
                      iconWidget: PunkIcon(
                        icon,
                        size: 19,
                        color: theme.textColorPrimary,
                      ),
                    );
                  }
                  return CustomButton(
                    text: label,
                    prefixIcon: icon,
                    style: CustomButtonStyle.secondary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    tooltip: _captions.loading ? hint : null,
                    onTap: enabled ? () => _openLayers(panel) : null,
                  );
                },
              ),
            ],
        if (video != null && !_exportOpen) ...[
          const SizedBox(width: 12),
          ExportButton(onTap: _canEdit ? _openExport : null),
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
          key: ValueKey(_timed.active),
          stream: _positions,
          initialData: _monitorPosition,
          builder: (context, snapshot) {
            final position = _displayPosition(
              _sourcePosition(snapshot.data ?? Duration.zero),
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
      return ListenableBuilder(
        listenable: _captions,
        builder: (context, _) =>
            _previewWithControls(video, sourceFormat: sourceFormat),
      );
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
              editing: _canEdit && !playing && !_exportOpen && !_timed.active,
              onSelect: _captions.select,
              onChanged: _captions.update,
              onEditStart: _captions.beginGesture,
              onEditEnd: _captions.endGesture,
              onDoubleTap: (id) async {
                _captions.select(id);
                final sticker = _captions.selected?.isSticker ?? false;
                if (!_layersOpen) {
                  await _openLayers(
                    sticker ? _EditorPanel.stickers : _EditorPanel.text,
                  );
                }
                if (mounted && _layersOpen && !sticker) {
                  _textFocus.requestFocus();
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _previewWithControls(
    VideoInfo video, {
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
        if (size != null) {
          final crop = _previewCrop?.sourceSize(size) ?? size;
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
              child: PreviewViewport(
                available: constraints.biggest,
                sourceSize: video.frameSize,
                crop: _previewCrop,
                filter: filter,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Video(controller: _controller, controls: NoVideoControls),
                    if (_timed.active)
                      ValueListenableBuilder(
                        valueListenable: _timed.texture,
                        builder: (context, id, child) => id == null
                            ? child!
                            : Texture(
                                textureId: id,
                                filterQuality: FilterQuality.low,
                              ),
                        child: ValueListenableBuilder(
                          valueListenable: _timed.image,
                          builder: (context, frame, _) => RawImage(
                            image: frame,
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.low,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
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
                      StreamBuilder<double>(
                        stream: _player.stream.rate,
                        initialData: _player.state.rate,
                        builder: (context, snapshot) => PreviewSpeedControl(
                          rate: snapshot.data ?? _player.state.rate,
                          onChanged: _canEdit ? _changePreviewSpeed : null,
                          background: overlay,
                          foreground: foreground,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ListenableBuilder(
                        listenable: _monitor,
                        builder: (context, _) => PreviewQualityControl(
                          quality: _monitor.quality,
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
            if (_timed.active)
              PositionedDirectional(
                top: headingInset,
                end: 10,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.min(headingMaxWidth, infoWidth),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        chip(Text(l10n.timeMonitor, style: chipStyle)),
                        const SizedBox(width: 6),
                        RippleIcon(
                          size: 16,
                          padding: 6,
                          borderRadius: BorderRadius.circular(6),
                          background: overlay,
                          hoverColor: foreground.withValues(alpha: .16),
                          tooltip: l10n.timeBack,
                          onTap: _returnToSource,
                          iconWidget: const PunkIcon(
                            PunkGlyph.close,
                            size: 16,
                            color: foreground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (sourceFormat != null)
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
            if (constraints.maxHeight >= textScaler.scale(14) + 24)
              PositionedDirectional(
                end: 16,
                bottom: 10,
                child: chip(
                  StreamBuilder<Duration>(
                    stream: _positions,
                    initialData: _monitorPosition,
                    builder: (context, snapshot) => Text(
                      l10n.playbackPosition(
                        timecode(
                          _displayPosition(
                            _textPosition(snapshot.data ?? Duration.zero),
                            _timed.clock?.duration ?? video.duration,
                          ),
                        ),
                        timecode(_timed.clock?.duration ?? video.duration),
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
                      if (_visibleLayers.isNotEmpty) ...[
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
                        const SizedBox(width: 6),
                      ],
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
          key: ValueKey(_timed.active),
          stream: _timed.active ? _timed.playback : _player.stream.playing,
          initialData: _isPlaying,
          builder: (context, snapshot) => PreviewPlaybackControls(
            playing: snapshot.data ?? false,
            showCenterButton: _visibleLayers.isEmpty,
            onTogglePlayback: _canEdit ? _togglePlayback : null,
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
              onSetStart: _canEdit ? () => _trimStart(position) : null,
              onSetEnd: _canEdit ? () => _trimEnd(position) : null,
              onReset: _canEdit ? _resetTrim : null,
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
          onStart: _trimStart,
          onEnd: _trimEnd,
          onSeek: (position) {
            final clock = _timed.clock;
            if (clock != null &&
                position >= clock.start &&
                position < clock.end) {
              _timed.seek(clock.outputAt(position));
            } else {
              _returnToSource(seek: false);
              _viewModel.seekOnTimeline(position);
              _warmPreview(position);
            }
          },
          onStep: (target, direction) {
            _returnToSource();
            _viewModel.stepTimelinePosition(target, direction);
          },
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
              _playTimed(
                clock,
                position: last.isNegative ? Duration.zero : last,
              );
            } else {
              _returnToSource();
              _viewModel.previewEnd();
            }
          },
        ),
        CaptionTimeline(
          controller: _captions,
          soundPeaks: (id) => _sources[id]?.peaks,
          onSelect: (layer) {
            _selectLayer(layer);
            if (!_layersOpen) {
              setState(() {
                _panel = _panelFor(layer);
                _panelOpen = true;
              });
            }
          },
          duration: video.duration,
          position: position,
          frameRate: video.averageFrameRate,
          enabled: _canEdit,
          onSeek: _seekLayer,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 12, 9, 0),
          child: ListenableBuilder(
            listenable: _captions,
            builder: (context, _) => TimelineTimecodes(
              key: ValueKey(video.path),
              outputDuration: _selectionMap().plan?.duration,
              duration: video.duration,
              minimumRange: state.minimumClip,
              start: state.start,
              end: state.end,
              position: position,
              enabled: _canEdit,
              onStart: _trimStart,
              onEnd: _trimEnd,
              onSeek: _seekSource,
            ),
          ),
        ),
      ],
    );
  }

  Widget _exportDrawer(VideoInfo video) {
    final state = _viewModel.state.current;
    final duration = _selectionMap().duration;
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
      onClose: _canEdit ? _closePanel : null,
      child: ExportPanel(
        plan: plan,
        speed: _effectiveExportSpeed,
        encoderLabel: _gpuDetectionPending
            ? context.l10n.exportEncoderPending
            : null,
        fastUnavailableReason: _fastUnavailableReason(context.l10n),
        onSpeedChanged: _exporting ? null : _setExportSpeed,
        onExport: _canEdit && _captions.ready ? _export : null,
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
                  onPost:
                      enabled &&
                          _canEdit &&
                          _captions.ready &&
                          state.previewError == null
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
                  _canEdit
                      ? context.l10n.dropMediaHere
                      : context.l10n.dropVideoHere,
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
