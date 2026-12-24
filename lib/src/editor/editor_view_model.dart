import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import '../catalog/clip_file_key.dart';
import '../media/source_waveform.dart';
import '../media/timeline_thumbnails.dart';
import '../media/video_engine.dart';
import 'observable_value.dart';
import 'sounds/sound_source.dart';
import 'text/caption.dart';
import 'time/time_map.dart';
import 'timeline_position.dart';
import 'timeline_window.dart';

/// The saved selection and its media, ready for the first preview frame.
final class PreviewProject {
  const PreviewProject({
    required this.selection,
    required this.layers,
    this.sourceKey,
    this.sounds = const {},
    this.sourceMuted = false,
  });

  final TimeMap selection;
  final List<Caption> layers;
  final ClipFileKey? sourceKey;
  final Map<String, SoundSource> sounds;
  final bool sourceMuted;
}

abstract interface class EditorPlayback {
  Duration get sourcePosition;

  /// Whether the preview plays the edited clip. Its positions are then on
  /// the edited clock, not in the recording.
  bool get edited;
  Stream<Duration> get positions;
  Stream<String> get errors;
  bool get isPlaying;
  double get volume;

  /// Captures the current paused video frame as a PNG, if available.
  Future<Uint8List?> captureFrame();

  /// Fresh opens play the saved selection. A retry keeps the current layers
  /// and waits for a paused frame at the requested source time.
  Future<void> openVideo(
    VideoInfo video, {
    PreviewProject? project,
    Duration? retryAt,
  });
  Future<void> stop();
  Future<void> pause();
  Future<void> play();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);
}

final class EditorState {
  const EditorState({
    this.video,
    this.openingPath,
    this.selectedPath,
    this.loading = false,
    this.error,
    this.previewError,
    this.frames = const [],
    this.waveform,
    this.frameWindow,
    this.framePositions,
    this.start = Duration.zero,
    this.end = Duration.zero,
    this.precisePosition,
  });

  final VideoInfo? video;
  final String? openingPath;
  final String? selectedPath;
  final bool loading;
  final Object? error;
  final Object? previewError;
  final List<Uint8List?> frames;
  final SourceWaveform? waveform;
  final TimelineWindow? frameWindow;
  final List<Duration>? framePositions;
  final Duration start;
  final Duration end;
  final Duration? precisePosition;

  /// The export cover takes one sample at the start of the selection.
  /// Edited tiles are unevenly spaced and can run in either direction.
  List<Uint8List?> exportFrames(TimeMap map) {
    final positions = framePositions;
    if (positions == null) {
      return video != null && frameWindow == fullTimeline(video!.duration)
          ? frames
          : const [];
    }
    if (positions.length != frames.length) return const [];
    final target = map.sourceAt(Duration.zero);
    Duration? nearest;
    Uint8List? cover;
    for (final (index, source) in positions.indexed) {
      if (frames[index] == null || source < map.start || source >= map.end) {
        continue;
      }
      final distance = (source - target).abs();
      if (nearest == null || distance < nearest) {
        nearest = distance;
        cover = frames[index];
      }
    }
    return [?cover];
  }

  Duration get minimumClip =>
      minimumCut(video?.duration ?? const Duration(milliseconds: 1));
}

enum _SeekPlayback { pause, preserve, play }

final class EditorViewModel {
  EditorViewModel({
    required this._playback,
    required this._probe,
    required this._readThumbnail,
    this._openProject,
    this._readThumbnailBatch,
    this._readWaveform,
    this._isBlocked,
    this._confirmLeave,
  }) {
    _positions = _playback.positions.listen(_stopAtOutPoint);
    _playerErrors = _playback.errors.listen((error) {
      if (_disposed || _video == null || _loading) return;
      _setPreviewError(error);
    });
  }

  final EditorPlayback _playback;
  final Future<VideoInfo> Function(String path) _probe;
  final Future<PreviewProject?> Function(VideoInfo? video)? _openProject;
  final Future<Uint8List?> Function(
    VideoInfo video,
    Duration position,
    ThumbnailCancellation cancellation,
  )
  _readThumbnail;
  final Stream<Uint8List> Function(
    VideoInfo video,
    List<Duration> positions,
    ThumbnailCancellation cancellation,
  )?
  _readThumbnailBatch;
  final SourceWaveformTask Function(VideoInfo video)? _readWaveform;
  final bool Function()? _isBlocked;

  /// Asked before the open clip closes or another clip replaces it, for
  /// example when its latest changes could not be saved. The clip stays
  /// open when the answer is false.
  final Future<bool> Function()? _confirmLeave;
  final _state = ObservableValue(current: const EditorState());
  late final StreamSubscription<Duration> _positions;
  late final StreamSubscription<String> _playerErrors;

  VideoInfo? _video;
  String? _openingPath;
  String? _selectedPath;
  Object? _error;
  Object? _previewError;
  int _previewRevision = 0;
  int? _retrying;
  TimelineThumbnails? _thumbnails;
  SourceWaveformTask? _waveformTask;
  SourceWaveform? _waveform;
  ClipFileKey? _waveformKey;
  // Reuse recent scans only for the same file version. Each index is at
  // most 4 MiB, so the four most recent recordings take at most 16 MiB.
  final _recentWaveforms = <ClipFileKey, SourceWaveform>{};
  int _thumbnailCount = 0;
  TimelineWindow? _frameWindow;
  List<Duration>? _framePositions;
  List<Uint8List?> _frames = const [];
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  Duration? _precisePosition;
  double _lastAudibleVolume = 100;
  ThumbnailCancellation? _frameCancellation;
  bool _loading = false;
  bool _disposed = false;
  bool _playPastOutPoint = false;
  Duration? _previewEnd;
  int _seekRevision = 0;
  ({Duration position, _SeekPlayback playback})? _requestedSeek;
  Future<void>? _seekWork;
  Future<void> _playbackWork = Future.value();
  final _sourceReads = <Future<void>, String>{};

  Observable<EditorState> get state => _state;

  bool get _busy => _disposed || _loading || (_isBlocked?.call() ?? false);
  bool get _canEdit => !_busy && _video != null;
  bool get _canPreview => _canEdit && _previewError == null;

  Future<void> loadClip(String path) async {
    if (_busy || _asksToLeave && !await _mayLeave()) return;
    final resumeFrames = _cancelFrameLoad();
    _loading = true;
    _requestedSeek = null;
    try {
      await _openClip(path, resumeFrames: resumeFrames);
    } finally {
      _finishLoading();
    }
  }

  Future<void> retryPreview() async {
    final video = _video;
    final revision = _previewRevision;
    if (!_canEdit ||
        video == null ||
        _previewError == null ||
        _retrying == revision) {
      return;
    }
    _retrying = revision;
    bool current() => !_disposed && !_loading && revision == _previewRevision;
    try {
      await _playbackWork;
      await _seekWork;
      if (!current()) return;
      final position = _precisePosition ?? _playback.sourcePosition;
      await _playback.openVideo(video, retryAt: position);
      if (!current()) return;
      _previewError = null;
      _publish();
      // The user can still adjust the trim or playhead during a retry. A
      // retry can resume the edited clip, whose clock never takes a time
      // in the recording.
      final latest = _precisePosition;
      if (_playback.edited) {
        enterEditedPreview();
      } else if (latest != null && latest != position) {
        _requestSeek(latest);
      }
    } catch (error) {
      if (current()) _setPreviewError(error);
    } finally {
      if (_retrying == revision) _retrying = null;
    }
  }

  Future<void> _openClip(String path, {bool resumeFrames = false}) async {
    try {
      _openingPath = path;
      _selectedPath = File(path).absolute.path;
      _error = null;
      _publish();

      await _playbackWork;
      await _seekWork;
      if (_disposed) return;
      if (_playback.isPlaying) await _playback.pause();
      if (_disposed) return;
      final video = await _probe(path);
      if (_disposed) return;
      final project = await _replaceClip(video);
      if (_disposed) return;
      _publish();
      try {
        await _playback.openVideo(video, project: project);
      } catch (error) {
        if (!_disposed) _setPreviewError(error);
      }
      if (!_disposed) _startWaveform(video);
    } catch (error) {
      if (!_disposed) {
        final current = _video;
        _selectedPath = current?.path;
        _error = error;
        if (resumeFrames && current != null) _startFrameLoad(current);
      }
    }
  }

  void _finishLoading() {
    if (_disposed) return;
    _loading = false;
    _openingPath = null;
    if (_video != null && _thumbnailCount != _frames.length) {
      _startFrameLoad(_video!);
    }
    _publish();
  }

  Future<Object?> returnToGallery() async {
    if (!_canEdit || _asksToLeave && !await _mayLeave()) return null;
    _loading = true;
    _requestedSeek = null;
    final closing = _replaceClip(null);
    _publish();
    try {
      await Future.wait<void>([closing, _stopPlayback()]);
      return null;
    } catch (error) {
      return error;
    } finally {
      _finishLoading();
    }
  }

  Future<void> _stopPlayback() async {
    await _playbackWork;
    await _seekWork;
    if (!_disposed) await _playback.stop();
  }

  /// Releases readers of the source before moving it to the Recycle Bin.
  Future<bool> recycleClip(
    String path,
    Future<void> Function() recycle, {
    String? replacementPath,
  }) async {
    if (_busy || _asksToLeave && !await _mayLeave(recycling: path)) {
      return false;
    }
    _loading = true;
    _publish();
    final video = _video;
    var resumeFrames = false;
    var resumeWaveform = false;
    var stopAttempted = false;
    var wasPlaying = false;
    var position = Duration.zero;
    try {
      final key = clipPathKey(path);
      final activeKey = video == null ? null : clipPathKey(video.path);
      final selected = video != null && await _isSource(video, path);
      if (selected) {
        _requestedSeek = null;
        resumeFrames = _cancelFrameLoad();
        resumeWaveform = _cancelWaveform();
        await _playbackWork;
        await _seekWork;
        if (_disposed) return false;
        wasPlaying = _playback.isPlaying;
        position = _playback.sourcePosition;
        stopAttempted = true;
        await _playback.stop();
      }
      await Future.wait([
        for (final entry in _sourceReads.entries)
          if (entry.value == key || (selected && entry.value == activeKey))
            entry.key,
      ]);
      if (_disposed) return false;
      await recycle();
      if (selected && !_disposed) {
        await _replaceClip(null);
        if (!_disposed &&
            replacementPath != null &&
            !(_isBlocked?.call() ?? false)) {
          await _openClip(replacementPath);
        }
      }
      return true;
    } catch (_) {
      if (stopAttempted && !_disposed) {
        try {
          await _playback.openVideo(video!);
          if (!wasPlaying) await _playback.pause();
          if (position != Duration.zero) await _playback.seek(position);
          if (!_disposed) _previewError = null;
        } catch (error) {
          if (!_disposed) _setPreviewError(error);
        }
      }
      if (resumeFrames && !_disposed) _startFrameLoad(video!);
      if (resumeWaveform && !_disposed) _startWaveform(video!);
      rethrow;
    } finally {
      _finishLoading();
    }
  }

  bool get _asksToLeave => _video != null && _confirmLeave != null;

  /// Whether the open clip may close, which only the owner can tell. With
  /// [recycling], only when the clip at that path is the open one. Another
  /// operation that starts meanwhile, or a clip opened meanwhile, keeps the
  /// clip open.
  Future<bool> _mayLeave({String? recycling}) async {
    final video = _video;
    final confirm = _confirmLeave;
    if (video == null || confirm == null) return true;
    bool unchanged() => !_busy && identical(video, _video);
    if (recycling != null) {
      final open = await _isSource(video, recycling);
      if (!unchanged()) return false;
      if (!open) return true;
    }
    return await confirm() && unchanged();
  }

  static Future<bool> _isSource(VideoInfo video, String path) async =>
      clipPathKey(video.path) == clipPathKey(path) ||
      await _sameResolvedSource(video.path, path);

  static Future<bool> _sameResolvedSource(String first, String second) async {
    try {
      final firstPath = await File(first).resolveSymbolicLinks();
      final secondPath = await File(second).resolveSymbolicLinks();
      return clipPathKey(firstPath) == clipPathKey(secondPath);
    } on FileSystemException {
      return false;
    }
  }

  Future<PreviewProject?> _replaceClip(VideoInfo? video) async {
    _cancelFrameLoad();
    _cancelWaveform();
    _waveform = null;
    _waveformKey = null;
    _previewRevision++;
    _video = video;
    _selectedPath = video?.path;
    _error = null;
    _previewError = null;
    _thumbnails = video == null ? null : TimelineThumbnails(video.duration);
    _thumbnailCount = 0;
    _frameWindow = null;
    _framePositions = null;
    _frames = const [];
    _start = Duration.zero;
    _end = video?.duration ?? Duration.zero;
    _precisePosition = null;
    _playPastOutPoint = false;
    _previewEnd = null;
    final project = await _openProject?.call(video);
    if (project != null) {
      _start = project.selection.start;
      _end = project.selection.end;
      final key = _waveformKey = project.sourceKey;
      if (key != null && video != null && video.hasAudio) {
        final cached = _recentWaveforms.remove(key);
        if (cached != null && cached.duration == video.duration) {
          _waveform = _recentWaveforms[key] = cached;
        }
      }
    }
    return project;
  }

  void setThumbnailCount(int count, [TimelineWindow? window]) =>
      _requestThumbnails(count, window, null);

  void setEditedThumbnails(List<Duration> positions, TimelineWindow window) =>
      _requestThumbnails(positions.length, window, positions);

  void _requestThumbnails(
    int count,
    TimelineWindow? window,
    List<Duration>? positions,
  ) {
    final video = _video;
    if (_disposed || video == null) return;
    window ??= fullTimeline(video.duration);
    final changed =
        window != _frameWindow || !listEquals(positions, _framePositions);
    if (count == _thumbnailCount && !changed) return;
    if (changed) _frames = const [];
    _frameWindow = window;
    _framePositions = positions == null ? null : List.unmodifiable(positions);
    _thumbnailCount = count;
    if (!_loading) _startFrameLoad(video);
  }

  // A cancelled decoder may still be closing its file. Recycling waits
  // for every reader of that recording, including a previous open.
  void _trackRead(VideoInfo video, Future<void> load) {
    _sourceReads[load] = clipPathKey(video.path);
    unawaited(
      load.whenComplete(() {
        _sourceReads.remove(load);
      }),
    );
  }

  void _startWaveform(VideoInfo video) {
    final read = _readWaveform;
    if (!video.hasAudio || read == null || _waveform != null) return;
    _trackRead(video, _loadWaveform(video, read));
  }

  Future<void> _loadWaveform(
    VideoInfo video,
    SourceWaveformTask Function(VideoInfo) read,
  ) async {
    SourceWaveformTask? task;
    try {
      task = _waveformTask = read(video);
      final waveform = await task.result;
      if (!identical(_waveformTask, task) || waveform == null) return;
      if (_waveformKey case final key?) {
        _recentWaveforms[key] = waveform;
        if (_recentWaveforms.length > 4) {
          _recentWaveforms.remove(_recentWaveforms.keys.first);
        }
      }
      _waveform = waveform;
      _publish();
    } catch (_) {
      // Keep the filmstrip usable if the audio cannot be decoded.
    } finally {
      if (identical(_waveformTask, task)) _waveformTask = null;
    }
  }

  bool _cancelWaveform() {
    final task = _waveformTask;
    _waveformTask = null;
    task?.cancel();
    return task != null;
  }

  void _startFrameLoad(VideoInfo video) {
    _cancelFrameLoad();
    final cancellation = _frameCancellation = ThumbnailCancellation();
    final load = _loadFrames(video, cancellation);
    _trackRead(video, load);
    unawaited(
      load.then((_) {
        if (identical(_frameCancellation, cancellation)) {
          _frameCancellation = null;
        }
      }),
    );
  }

  bool _cancelFrameLoad() {
    final cancellation = _frameCancellation;
    _frameCancellation = null;
    cancellation?.cancel();
    return cancellation != null;
  }

  Future<void> _loadFrames(
    VideoInfo video,
    ThumbnailCancellation cancellation,
  ) async {
    try {
      await _thumbnails!.load(
        count: _thumbnailCount,
        start: _frameWindow?.start ?? Duration.zero,
        end: _frameWindow?.end,
        sourcePositions: _framePositions,
        cancellation: cancellation,
        readBatch: _readThumbnailBatch == null
            ? null
            : (positions) =>
                  _readThumbnailBatch(video, positions, cancellation),
        readFrame: (position) => _readThumbnail(video, position, cancellation),
        onFrames: (frames) {
          if (cancellation.isCancelled) return;
          _frames = frames;
          _publish();
        },
      );
    } catch (_) {
      // The timeline remains usable without thumbnails.
    }
  }

  /// Install the saved endpoints together. Either handle can be outside the
  /// current range after undo, so applying the two setters would clamp it.
  void restoreRange(VideoInfo source, Duration start, Duration end) {
    if (!_canEdit ||
        !identical(source, _video) ||
        start.isNegative ||
        end > source.duration ||
        end - start < state.current.minimumClip ||
        (start == _start && end == _end)) {
      return;
    }
    _start = start;
    _end = end;
    _setPrecisePosition(start);
  }

  void setStart(Duration value) {
    if (!_canEdit) return;
    _start = _clampForTarget(TimelineTarget.start, value);
    _setPrecisePosition(_start);
  }

  void setEnd(Duration value) {
    if (!_canEdit) return;
    _end = _clampForTarget(TimelineTarget.end, value);
    _setPrecisePosition(_end);
  }

  void resetRange() {
    if (!_canEdit) return;
    _start = Duration.zero;
    _end = _video!.duration;
    _setPrecisePosition(Duration.zero);
  }

  void previewStart() => previewFrom(_start);

  void previewEnd() => previewFrom(
    clampTimelinePosition(_end - const Duration(seconds: 2), _start, _end),
  );

  /// Preview an individual layer without moving the clip's trim handles.
  void previewFrom(Duration position, {Duration? until}) {
    if (!_canPreview) return;
    _clearPrecisePosition();
    _requestSeek(position, playback: _SeekPlayback.play, until: until);
    _playPastOutPoint = until == null && position >= _end;
  }

  void seekOnTimeline(Duration position) {
    if (!_canEdit) return;
    final target = _clampForTarget(TimelineTarget.playhead, position);
    if (!_canPreview) {
      _setPrecisePosition(target);
      return;
    }
    _clearPrecisePosition();
    // Seeking beyond the selection previews the rest of the source.
    _playPastOutPoint = target >= _end;
    _requestSeek(target, playback: _SeekPlayback.preserve);
  }

  void seekPrecisely(Duration position) {
    if (!_canEdit) return;
    _setPrecisePosition(_clampForTarget(TimelineTarget.playhead, position));
  }

  void stepTimelinePosition(TimelineTarget target, int direction) {
    if (!_canEdit) return;
    final current = switch (target) {
      TimelineTarget.start => _start,
      TimelineTarget.playhead =>
        _precisePosition ??
            _requestedSeek?.position ??
            _playback.sourcePosition,
      TimelineTarget.end => _end,
    };
    final next = _clampForTarget(
      target,
      stepTimelineFrame(current, _video!.averageFrameRate, direction),
    );
    if (next == current) return;
    switch (target) {
      case TimelineTarget.start:
        setStart(next);
      case TimelineTarget.playhead:
        seekPrecisely(next);
      case TimelineTarget.end:
        setEnd(next);
    }
  }

  Duration _clampForTarget(TimelineTarget target, Duration position) {
    final (:min, :max) = timelineBounds(
      target,
      duration: _video!.duration,
      start: _start,
      end: _end,
      minimumRange: state.current.minimumClip,
    );
    return clampTimelinePosition(position, min, max);
  }

  void _setPrecisePosition(Duration position) {
    // Keep the exact edit timestamp while the decoder handles the seek.
    _precisePosition = position;
    _publish();
    if (_canPreview) _requestSeek(position);
  }

  void _clearPrecisePosition() {
    if (_precisePosition == null) return;
    _precisePosition = null;
    _publish();
  }

  void _stopAtOutPoint(Duration position) {
    final limit = _previewEnd ?? _end;
    if (_canEdit &&
        !_playPastOutPoint &&
        _seekWork == null &&
        _playback.isPlaying &&
        position >= limit) {
      _requestSeek(limit);
    }
  }

  /// Source requests may still be queued when the player switches to an
  /// edited clock. Never reuse their absolute timestamps on that clock.
  void enterEditedPreview() {
    _seekRevision++;
    _requestedSeek = null;
    _previewEnd = null;
    _playPastOutPoint = false;
    _clearPrecisePosition();
  }

  void _requestSeek(
    Duration position, {
    _SeekPlayback playback = _SeekPlayback.pause,
    Duration? until,
  }) {
    _previewEnd = until;
    _seekRevision++;
    if (playback != _SeekPlayback.preserve) _playPastOutPoint = false;
    _requestedSeek = (
      position: position,
      playback:
          playback == _SeekPlayback.preserve &&
              _requestedSeek?.playback == _SeekPlayback.pause
          ? _SeekPlayback.pause
          : playback,
    );
    if (_seekWork != null) return;
    // Mark the seek active before the player can emit a position update.
    final finished = Completer<void>();
    _seekWork = finished.future;
    unawaited(_drainSeeks(finished));
  }

  Future<void> _drainSeeks(Completer<void> finished) async {
    try {
      while (!_disposed && _requestedSeek != null) {
        final revision = _seekRevision;
        final target = _requestedSeek!;
        _requestedSeek = null;
        if (target.playback == _SeekPlayback.pause && _playback.isPlaying) {
          await _playback.pause();
        }
        if (_disposed) return;
        if (revision != _seekRevision) continue;
        await _playback.seek(target.position);
        if (target.playback == _SeekPlayback.play &&
            revision == _seekRevision &&
            _requestedSeek == null &&
            _canPreview &&
            !_playback.isPlaying) {
          await _playback.play();
        }
      }
    } catch (error) {
      _requestedSeek = null;
      if (!_disposed) _setPreviewError(error);
    } finally {
      _seekWork = null;
      finished.complete();
    }
  }

  Future<void> togglePlayback() async {
    final error = await _queuePlaybackCommand(() async {
      await _seekWork;
      if (!_canPreview) return;
      if (_playback.isPlaying) {
        await _playback.pause();
        return;
      }
      _playPastOutPoint = false;
      _previewEnd = null;
      final position = _precisePosition ?? _playback.sourcePosition;
      _clearPrecisePosition();
      if (position < _start || position >= _end) {
        _requestSeek(_start, playback: _SeekPlayback.play);
        await _seekWork;
      } else {
        await _playback.play();
      }
    });
    if (!_disposed && error != null) _setPreviewError(error);
  }

  Future<Uint8List?> capturePausedFrame() async {
    if (!_canPreview || _playback.isPlaying) return null;
    Uint8List? frame;
    final error = await _queuePlaybackCommand(() async {
      await _seekWork;
      if (!_canPreview || _playback.isPlaying) return;
      final seekRevision = _seekRevision;
      final captured = await _playback.captureFrame();
      if (!_canPreview ||
          _playback.isPlaying ||
          _seekRevision != seekRevision) {
        return;
      }
      if (captured == null || captured.isEmpty) {
        throw StateError('The paused preview has no frame to copy.');
      }
      frame = captured;
    });
    if (error != null) throw error;
    return frame;
  }

  Future<Object?> setVolume(double volume) async {
    if (!_canPreview) return null;
    try {
      await _playback.setVolume(volume);
      if (volume > 0) _lastAudibleVolume = volume;
      return null;
    } catch (error) {
      return error;
    }
  }

  Future<Object?> setPlaybackRate(double rate) =>
      _queuePlaybackCommand(() => _playback.setRate(rate));

  Future<Object?> _queuePlaybackCommand(Future<void> Function() command) async {
    if (!_canPreview) return null;
    // A toggle must read the player's state after earlier commands finish.
    final result = _playbackWork.then((_) async {
      if (!_canPreview) return null;
      try {
        await command();
        return null;
      } catch (error) {
        return error;
      }
    });
    _playbackWork = result.then((_) {});
    return result;
  }

  Future<Object?> toggleMute() =>
      setVolume(_playback.volume <= 0 ? _lastAudibleVolume : 0);

  Future<void> prepareForExport() async {
    await _playbackWork;
    await _seekWork;
    if (!_disposed && _playback.isPlaying) await _playback.pause();
  }

  void clearError() {
    if (_disposed || _error == null) return;
    _error = null;
    _publish();
  }

  void _setPreviewError(Object error) {
    _previewRevision++;
    // Startup can reset the player clock before it fails again.
    _precisePosition ??= _playback.sourcePosition;
    _previewError = error;
    _publish();
  }

  void _publish() {
    _state.set(
      EditorState(
        video: _video,
        openingPath: _openingPath,
        selectedPath: _selectedPath,
        loading: _loading,
        error: _error,
        previewError: _previewError,
        frames: _frames,
        waveform: _waveform,
        frameWindow: _frameWindow,
        framePositions: _framePositions,
        start: _start,
        end: _end,
        precisePosition: _precisePosition,
      ),
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelFrameLoad();
    _cancelWaveform();
    _recentWaveforms.clear();
    _requestedSeek = null;
    unawaited(_positions.cancel());
    unawaited(_playerErrors.cancel());
    _state.dispose();
  }
}
