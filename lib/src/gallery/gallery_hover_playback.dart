import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class GalleryPreviewAudio extends ValueNotifier<double> {
  GalleryPreviewAudio() : super(0);

  double _lastAudibleVolume = 100;

  void setVolume(double volume) {
    final level = volume.clamp(0.0, 100.0);
    if (level > 0) _lastAudibleVolume = level;
    value = level;
  }

  void toggleMute() => setVolume(value == 0 ? _lastAudibleVolume : 0);
}

class GalleryHoverPlayback {
  GalleryHoverPlayback({GalleryPreviewAudio? audio})
    : this.withSession(_MediaKitGalleryHoverSession.new, audio: audio);

  @visibleForTesting
  GalleryHoverPlayback.withSession(
    this._createSession, {
    GalleryPreviewAudio? audio,
  }) : audio = audio ?? GalleryPreviewAudio(),
       _ownsAudio = audio == null {
    this.audio.addListener(_queueVolumeChange);
  }

  static const _hoverDelay = Duration(milliseconds: 180);
  static const _frameTimeout = Duration(seconds: 4);
  static const _emptyProgress = (
    position: Duration.zero,
    duration: Duration.zero,
  );

  final GalleryPreviewAudio audio;
  final bool _ownsAudio;
  final GalleryHoverSession Function() _createSession;
  final _visiblePath = ValueNotifier<String?>(null);
  final _progress = ValueNotifier(_emptyProgress);
  Future<void> _operations = Future<void>.value();
  GalleryHoverSession? _session;
  StreamSubscription<Duration>? _position;
  StreamSubscription<Duration>? _duration;
  StreamSubscription<String>? _errors;
  Timer? _delay;
  Timer? _frameDeadline;
  String? _requestedPath;
  ({int request, Duration position})? _queuedSeek;
  int _request = 0;
  bool _hasMedia = false;
  bool _volumeChangeQueued = false;
  bool _disposed = false;

  ValueListenable<String?> get visiblePath => _visiblePath;

  ValueListenable<({Duration position, Duration duration})> get progress =>
      _progress;

  void enter(String path) {
    if (_disposed || _requestedPath == path) return;
    _changeRequest(path);
    final request = _request;
    _delay = Timer(_hoverDelay, () => _enqueue(() => _open(path, request)));
  }

  void leave(String path) {
    if (_requestedPath == path) clear();
  }

  void clear() {
    if (_disposed || _requestedPath == null) return;
    _changeRequest(null);
  }

  Future<void> releaseForRecycle() {
    if (!_disposed) {
      clear();
      _enqueue(_release);
    }
    return _operations;
  }

  void seek(String path, Duration position) {
    if (_disposed ||
        _requestedPath != path ||
        _visiblePath.value != path ||
        _progress.value.duration <= Duration.zero) {
      return;
    }
    final request = _request;
    final alreadyQueued = _queuedSeek?.request == request;
    _queuedSeek = (request: request, position: position);
    if (!alreadyQueued) _enqueue(() => _applySeek(request));
  }

  Widget buildVideo() => _session?.buildVideo() ?? const SizedBox.shrink();

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _request++;
    _requestedPath = null;
    _clearSignals();
    audio.removeListener(_queueVolumeChange);
    if (_ownsAudio) audio.dispose();
    _visiblePath.dispose();
    _progress.dispose();
    _enqueue(_release);
  }

  void _changeRequest(String? path) {
    _request++;
    _requestedPath = path;
    _clearSignals();
    _visiblePath.value = null;
    _progress.value = _emptyProgress;
    if (_session != null) _enqueue(_stop);
  }

  void _clearSignals() {
    _delay?.cancel();
    _frameDeadline?.cancel();
    unawaited(_position?.cancel());
    unawaited(_duration?.cancel());
    unawaited(_errors?.cancel());
    _position = null;
    _duration = null;
    _errors = null;
    _queuedSeek = null;
  }

  bool _isCurrent(int request) => !_disposed && request == _request;

  void _enqueue(Future<void> Function() operation) {
    _operations = _operations.then((_) => operation());
  }

  Future<void> _open(String path, int request) async {
    if (!_isCurrent(request)) return;
    try {
      final session = _session ??= _createSession();
      _hasMedia = true;
      _errors = session.errors.listen((_) {
        if (_isCurrent(request)) clear();
      });
      await session.open(path);
      if (!_isCurrent(request)) return;
      await session.setVolume(audio.value);
      if (!_isCurrent(request)) return;

      _duration = session.durations.listen((duration) {
        if (_isCurrent(request)) {
          _setProgress(_progress.value.position, duration);
        }
      });
      // Playback position restarts on each open. The texture's first-frame
      // signal is only emitted once for a shared VideoController.
      var firstPositionSeen = false;
      _position = session.position.listen((position) {
        if (!_isCurrent(request)) return;
        _setProgress(position, _progress.value.duration);
        if (!firstPositionSeen && position > Duration.zero) {
          firstPositionSeen = true;
          unawaited(_present(session, path, request));
        }
      });
      _setProgress(Duration.zero, session.currentDuration);
      if (!_isCurrent(request)) return;
      _frameDeadline = Timer(_frameTimeout, () {
        if (_isCurrent(request)) clear();
      });
      await session.play();
    } catch (_) {
      if (_isCurrent(request)) clear();
    }
  }

  Future<void> _present(
    GalleryHoverSession session,
    String path,
    int request,
  ) async {
    try {
      await session.firstFrame.timeout(_frameTimeout);
      if (!_isCurrent(request)) return;
      _frameDeadline?.cancel();
      _visiblePath.value = path;
    } catch (_) {
      if (_isCurrent(request)) clear();
    }
  }

  void _setProgress(Duration position, Duration duration) {
    final total = duration < Duration.zero ? Duration.zero : duration;
    _progress.value = (
      position: _clampPosition(position, total),
      duration: total,
    );
  }

  Duration _clampPosition(Duration position, Duration duration) {
    if (position < Duration.zero) return Duration.zero;
    if (duration > Duration.zero && position > duration) return duration;
    return position;
  }

  void _queueVolumeChange() {
    if (_volumeChangeQueued || _session == null || _requestedPath == null) {
      return;
    }
    _volumeChangeQueued = true;
    final request = _request;
    _enqueue(() async {
      _volumeChangeQueued = false;
      final session = _session;
      if (!_isCurrent(request) || session == null || !_hasMedia) return;
      try {
        await session.setVolume(audio.value);
      } catch (error) {
        debugPrint('Could not change the gallery preview volume: $error');
      }
    });
  }

  Future<void> _applySeek(int request) async {
    final queued = _queuedSeek;
    if (!_isCurrent(request) || queued == null || queued.request != request) {
      return;
    }
    _queuedSeek = null;
    final session = _session;
    final duration = _progress.value.duration;
    if (session == null || duration <= Duration.zero) return;
    try {
      await session.seek(_clampPosition(queued.position, duration));
    } catch (_) {
      // A failed seek leaves the player reporting its actual position.
    }
  }

  Future<void> _stop() async {
    final session = _session;
    if (session == null || !_hasMedia) return;
    try {
      await session.stop();
      _hasMedia = false;
    } catch (_) {
      await _release();
    }
  }

  Future<void> _release() async {
    final session = _session;
    _session = null;
    _hasMedia = false;
    try {
      await session?.dispose();
    } catch (_) {
      // A failed preview leaves the cached cover in place.
    }
  }
}

/// The native player is created lazily. Tests can substitute frame and error events.
@visibleForTesting
abstract interface class GalleryHoverSession {
  Stream<Duration> get position;
  Stream<Duration> get durations;
  Duration get currentDuration;
  Stream<String> get errors;
  Future<void> get firstFrame;
  Future<void> open(String path);
  Future<void> setVolume(double volume);
  Future<void> play();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
  Widget buildVideo();
}

class _MediaKitGalleryHoverSession implements GalleryHoverSession {
  _MediaKitGalleryHoverSession() {
    _controller = VideoController(_player);
    // VideoController initializes in a post-frame callback. A hover timer may
    // run while the gallery is idle and there is no frame already scheduled.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  final _player = Player();
  late final VideoController _controller;

  @override
  Stream<Duration> get position => _player.stream.position;

  @override
  Stream<Duration> get durations => _player.stream.duration;

  @override
  Duration get currentDuration => _player.state.duration;

  @override
  Stream<String> get errors => _player.stream.error;

  @override
  Future<void> get firstFrame => _controller.waitUntilFirstFrameRendered;

  @override
  Future<void> open(String path) async {
    await _controller.platform.future;
    await _player.setPlaylistMode(PlaylistMode.single);
    await _player.open(Media(path), play: false);
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();

  @override
  Widget buildVideo() => Video(
    controller: _controller,
    fit: BoxFit.cover,
    fill: const Color(0x00000000),
    controls: NoVideoControls,
    wakelock: false,
    subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
  );
}
