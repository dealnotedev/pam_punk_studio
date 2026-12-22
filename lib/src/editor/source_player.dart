import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../media/video_engine.dart';
import 'editor_view_model.dart';
import 'observable_value.dart';
import 'sounds/sound_source.dart';
import 'text/caption.dart';
import 'time/frame_decoder.dart' show PreviewDecodeFailure;
import 'time/live_audio.dart' show AudioFailure;
import 'time/time_map.dart';
import 'time/time_preview.dart';

export 'time/frame_decoder.dart' show PreviewDecodeFailure;
export 'time/live_audio.dart' show AudioFailure;

/// One decoder and audio output for a recording, including its time edits.
/// Source positions drive trim stops. Edited positions belong to the output
/// clock and must never trigger a stop on the original timeline.
final class SourcePlayer implements EditorPlayback {
  SourcePlayer({
    this._loadEngine = VideoEngine.discover,
    this._onFirstFrame,
    VoidCallback? onAudioError,
    VoidCallback? onChanged,
    ValueChanged<bool>? onPressure,
    bool refineOnPause = true,
    bool useHardware = true,
  }) {
    _preview = TimePreview(
      onChanged: onChanged ?? () {},
      onError: _failed,
      onAudioError: onAudioError ?? () {},
      onPressure: onPressure,
      refineOnPause: refineOnPause,
      useHardware: useHardware,
    );
    _preview.revision.addListener(_ready);
  }

  final Future<VideoEngine> Function() _loadEngine;
  final ValueChanged<VideoInfo>? _onFirstFrame;
  late final TimePreview _preview;
  final _duration = ObservableValue(current: Duration.zero);
  final _volume = ObservableValue(current: 100.0);
  final _rate = ObservableValue(current: 1.0);
  final _errors = StreamController<String>.broadcast();
  final _size = ValueNotifier<Size?>(null);
  VideoInfo? _video;
  String? _ffmpeg;
  List<Caption> _layers = const [];
  TimeMap? _selection;
  List<Caption> get _sourceLayers =>
      _selection?.sourcePreview(_layers) ?? _layers;
  Map<String, SoundSource> _sounds = const {};
  bool _sourceMuted = false;
  Completer<void>? _first;
  bool _disposed = false;
  Future<void>? _closing;

  @override
  Stream<String> get errors => _errors.stream;
  Duration get position => _preview.position;
  @override
  Duration get sourcePosition => sourcePositionAt(position);
  Duration sourcePositionAt(Duration output) =>
      _preview.sourcePositionAt(output);
  @override
  late final Stream<Duration> positions = _preview.positions.where(
    (_) => !edited,
  );
  Stream<Duration> get displayPositions => _preview.positions;
  Stream<bool> get playback => _preview.playback;
  Stream<double> get rates => _rate.changes;
  Stream<double> get volumes => _volume.changes;
  Stream<Duration> get durations => _duration.changes;
  Duration get duration => _duration.current;
  @override
  bool get isPlaying => _preview.playing;
  @override
  double get volume => _volume.current;
  double get rate => _rate.current;
  String get backend => _preview.backend;
  PreviewDecodeFailure? get previewFailure => _preview.failure;
  AudioFailure? get audioFailure => _preview.audioFailure;
  void retryAudio() => _preview.retryAudio();
  bool get completed => _preview.completed;
  @override
  bool get edited => _preview.clock?.plan != null;
  TimeMap? get editMap => edited ? _preview.clock : null;
  List<Caption> get editedLayers => _preview.layers;
  Future<void> get firstFrame =>
      _first?.future ?? Future.error(StateError('No recording is open'));

  void _ready() {
    final pending = _first;
    if (pending == null || pending.isCompleted) return;
    pending.complete();
    final video = _video;
    if (video != null) _onFirstFrame?.call(video);
  }

  void _failed() {
    if (_disposed) return;
    // The decoder has been released. Only opening a recording may start it
    // again, including when the user edits a layer behind the error panel.
    _video = null;
    _ffmpeg = null;
    const message = 'Video decoder failed';
    _cancelFirst(StateError(message));
    _errors.add(message);
  }

  void _cancelFirst(Object reason) {
    final pending = _first;
    if (pending != null && !pending.isCompleted) pending.completeError(reason);
  }

  void configure({required int? longEdge, required int cacheBytes}) =>
      _preview.configure(longEdge: longEdge, cacheBytes: cacheBytes);

  /// Gallery and export previews only have a path. The editor has already
  /// read the metadata and passes it directly through [openVideo].
  Future<void> open(String path, {bool play = true, bool loop = false}) =>
      _open(path, play: play, loop: loop);

  @override
  Future<void> openVideo(
    VideoInfo video, {
    PreviewProject? project,
    Duration? retryAt,
  }) => _open(
    video.path,
    known: video,
    project: project,
    play: retryAt == null,
    loop: false,
    retryAt: retryAt,
  );

  Future<void> _open(
    String path, {
    VideoInfo? known,
    PreviewProject? project,
    Duration? retryAt,
    required bool play,
    required bool loop,
  }) async {
    if (_disposed) throw StateError('Player closed');
    // A retry after a failure in the edited preview resumes that edit.
    final resume = project == null && retryAt != null
        ? _preview.resumableEdit
        : null;
    final closed = _stop(clearLayers: retryAt == null);
    if (project != null) {
      _selection = project.selection;
      _layers = project.layers;
      _sounds = project.sounds;
      _sourceMuted = project.sourceMuted;
    }
    final pending = _first = Completer<void>();
    // Callers that do not wait for a frame handle errors on the error stream.
    pending.future.ignore();
    try {
      await closed;
      if (_first != pending) return;
      final engine = await _loadEngine();
      if (_first != pending) return;
      final video = known ?? await engine.probe(path);
      if (_first != pending) return;
      _video = video;
      _ffmpeg = engine.ffmpegPath;
      _duration.set(video.duration);
      final size = video.frameSize ?? (width: 960, height: 540);
      _size.value = Size(size.width.toDouble(), size.height.toDouble());
      final selection = project?.selection;
      final edit = retryAt == null ? null : _resumePosition(retryAt, resume);
      if (selection != null && selection.plan != null) {
        showEdit(selection, position: Duration.zero);
      } else if (edit != null) {
        showEdit(_selection!, position: edit, play: false);
      } else {
        // Ordinary playback and trim stops use absolute source positions.
        _showSource(
          retryAt ?? selection?.start ?? Duration.zero,
          play: play,
          loop: loop,
        );
      }
      // Keep the opening panel visible until the restored image is ready.
      if (project != null || retryAt != null) await pending.future;
    } catch (error) {
      if (_first != pending) return;
      _cancelFirst(error);
      rethrow;
    }
  }

  /// The edited position to reopen, or null to show the recording. The
  /// layers may have changed behind the error panel, so map the frame onto
  /// the current clock unless it is the same one.
  Duration? _resumePosition(
    Duration retryAt,
    ({TimeMap map, Duration output, Duration source})? lost,
  ) {
    final map = _selection;
    if (lost == null || map == null || map.plan == null) return null;
    // The user moved the playhead to the recording before retrying.
    if (lost.source != retryAt) return null;
    if (identical(map, lost.map)) return lost.output;
    if (retryAt < map.start || retryAt >= map.end) return null;
    return map.outputAt(retryAt);
  }

  void _showSource(Duration at, {bool play = false, bool loop = false}) {
    final video = _video;
    if (video == null) return;
    _preview.show(
      video: video,
      ffmpeg: _ffmpeg!,
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: video.sourceFrame,
      ),
      layers: _sourceLayers,
      sources: _sounds,
      sourceMuted: _sourceMuted,
      position: at,
      rate: rate,
      volume: volume,
      play: play,
      loop: loop,
    );
  }

  void updateLayers(
    List<Caption> layers,
    Map<String, SoundSource> sounds, {
    TimeMap? selection,
    bool? sourceMuted,
    bool force = false,
  }) {
    _layers = layers;
    _selection = selection ?? _selection;
    _sounds = sounds;
    _sourceMuted = sourceMuted ?? _sourceMuted;
    _preview.update(
      edited ? layers : _sourceLayers,
      sounds,
      sourceMuted: _sourceMuted,
      force: force,
    );
  }

  void showEdit(
    TimeMap map, {
    required Duration position,
    bool adjust = false,
    bool play = true,
    Duration? until,
  }) {
    final video = _video;
    if (video == null) return;
    _selection = map;
    _preview.show(
      video: video,
      ffmpeg: _ffmpeg!,
      map: map,
      layers: _layers,
      sources: _sounds,
      sourceMuted: _sourceMuted,
      position: position,
      rate: rate,
      volume: volume,
      adjust: adjust && edited,
      play: play,
      until: until,
    );
  }

  void returnToSource(Duration position) {
    if (edited) _showSource(position);
  }

  @override
  Future<void> pause() async {
    if (isPlaying) _preview.toggle();
  }

  @override
  Future<void> play() async {
    if (!isPlaying) _preview.toggle();
  }

  Future<void> toggle() async => _preview.toggle();

  @override
  Future<void> seek(Duration position) async => _preview.seek(position);

  @override
  Future<void> setRate(double rate) async {
    if (rate <= 0 || !rate.isFinite) throw ArgumentError.value(rate);
    _rate.set(rate);
    _preview.changeRate(rate);
  }

  @override
  Future<void> setVolume(double volume) async {
    final level = volume.clamp(0.0, 100.0);
    _volume.set(level);
    _preview.changeVolume(level);
  }

  @override
  Future<Uint8List?> captureFrame() => _preview.screenshot();

  @override
  Future<void> stop() => _stop(clearLayers: true);

  Future<void> _stop({required bool clearLayers}) {
    _cancelFirst(StateError('Recording closed'));
    _first = null;
    _video = null;
    _ffmpeg = null;
    if (clearLayers) {
      _selection = null;
      _layers = const [];
      _sounds = const {};
      _sourceMuted = false;
    }
    if (_duration.current > Duration.zero) _duration.set(Duration.zero);
    _size.value = null;
    return _closing ??= _preview.clear().whenComplete(() => _closing = null);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    _preview.revision.removeListener(_ready);
    await _preview.dispose();
    _size.dispose();
    _volume.dispose();
    _duration.dispose();
    _rate.dispose();
    await _errors.close();
  }

  Widget buildVideo({BoxFit fit = BoxFit.contain}) {
    final output = ValueListenableBuilder(
      valueListenable: _preview.texture,
      builder: (context, id, child) => id == null
          ? child!
          : Texture(textureId: id, filterQuality: FilterQuality.low),
      child: ValueListenableBuilder(
        valueListenable: _preview.image,
        builder: (context, frame, _) => RawImage(
          image: frame,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.low,
        ),
      ),
    );
    return ValueListenableBuilder(
      valueListenable: _size,
      child: output,
      builder: (context, size, child) => size == null
          ? const SizedBox.shrink()
          : ClipRect(
              child: FittedBox(
                fit: fit,
                child: SizedBox.fromSize(size: size, child: child),
              ),
            ),
    );
  }
}
