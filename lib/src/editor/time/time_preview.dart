import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../export/encoding_plan.dart';
import '../../media/video_engine.dart';
import '../sounds/sound_preview.dart';
import '../sounds/sound_source.dart';
import '../sounds/sound_track.dart';
import '../text/caption.dart';
import 'time_map.dart';

/// The proxy contains only the retimed recording. All creative layers are
/// evaluated live on its player clock, even during a paused frame.
final class TimePreview {
  TimePreview({
    required this.onChanged,
    required this.onError,
    required this.onAudioError,
  });
  final VoidCallback onChanged, onError, onAudioError;
  Player? _player;
  VideoController? _controller;
  SoundPreview? _audio;
  TimeMap? _map;
  List<Caption> _layers = const [];
  List<Caption> _edits = const [];
  List<Caption> _sounds = const [];
  VideoInfo? _video;
  Directory? _work;
  EncodeTask? _task;
  Timer? _delay;
  int _generation = 0;
  bool _pending = false;
  bool _active = false;
  Future<void> _pendingWork = Future.value();

  bool get pending => _pending;
  bool get active => _active;
  TimeMap? get clock => active ? _map : null;
  List<Caption> get layers => _layers;
  Player? get player => active ? _player : null;
  VideoController? get controller => active ? _controller : null;

  void update(List<Caption> layers, Map<String, SoundSource> sources) {
    if (!active) return;
    _layers = _map!.project(layers);
    final sounds = _layers.where((l) => l.isSound).toList();
    if (!listEquals(sounds, _sounds)) {
      _sounds = sounds;
      _audio!.update(soundTrack(sounds, sources));
    }
  }

  void hide() {
    _generation++;
    _delay?.cancel();
    _task?.cancel();
    _task = null;
    if (_active) unawaited(_player!.pause());
    _active = false;
    _pending = false;
  }

  void show({
    required VideoInfo video,
    required VideoEngine engine,
    required HevcEncoder? encoder,
    required TimeMap map,
    required List<Caption> layers,
    required Map<String, SoundSource> sources,
    required Future<void> Function() pauseSource,
    required Player source,
    required Duration position,
    bool debounce = false,
  }) {
    hide();
    final generation = _generation;
    final edits = layers.where((l) => l.isTime && !l.bypassed).toList();
    _pending = true;
    onChanged();
    _delay = Timer(Duration(milliseconds: debounce ? 180 : 0), () {
      _pendingWork = _pendingWork.then((_) async {
        bool current() => generation == _generation;
        if (!current()) return;
        try {
          await pauseSource();
          if (!current()) return;
          final player = _player ??= Player();
          _controller ??= VideoController(player);
          _audio ??= SoundPreview(player, onAudioError);
          final cached =
              video == _video &&
              _map?.start == map.start &&
              _map?.end == map.end &&
              listEquals(_edits, edits);
          if (!cached) {
            await _releaseFile();
            if (!current()) return;
            final work = _work = await Directory.systemTemp.createTemp(
              'pam-time-',
            );
            if (!current()) return;
            final job = _task = engine.encode(
              video: video,
              start: map.start,
              end: map.end,
              outputPath: work.uri.resolve('preview.mp4').toFilePath(),
              timing: map.plan,
              preview: true,
              plan: previewPlan(video, encoder),
            );
            final file = await job.result;
            if (!current()) return;
            _task = null;
            await player.open(Media(file.path), play: false);
            if (!current()) return;
            _video = video;
            _edits = edits;
            _map = map;
          }
          await player.setVolume(source.state.volume);
          await player.setRate(source.state.rate);
          await player.seek(position);
          if (!current()) return;
          _active = true;
          _pending = false;
          update(layers, sources);
          onChanged();
          await player.play();
        } on EncodeCancelled {
          // A newer request or a source seek replaced this one.
        } catch (error) {
          if (!current()) return;
          debugPrint(
            'Time preview failed: ${error is VideoEncodingFailure ? error.diagnostics : error}',
          );
          hide();
          onChanged();
          onError();
        }
      });
    });
  }

  static ExportPlan previewPlan(VideoInfo video, HevcEncoder? encoder) {
    final size = video.frameSize ?? (width: 960, height: 540);
    final scale = math.min(1.0, 960 / math.max(size.width, size.height));
    int edge(int pixels) => math.max(16, (pixels * scale / 2).round() * 2);
    return ExportPlan(
      width: edge(size.width),
      height: edge(size.height),
      frameRate: (video.averageFrameRate ?? 30).clamp(1.0, 60.0),
      videoBitRate: 4000000,
      audioBitRate: video.hasAudio ? 128000 : 0,
      crf: 25,
      encoder: encoder ?? HevcEncoder.x265,
    );
  }

  Future<void> _releaseFile() async {
    final dir = _work;
    if (dir == null) return;
    _map = null;
    _video = null;
    _work = null;
    try {
      await _player?.stop();
    } catch (error) {
      debugPrint('Could not stop the timed preview: $error');
    }
    try {
      await dir.delete(recursive: true);
    } on FileSystemException catch (error) {
      debugPrint('Could not remove temporary preview: $error');
    }
  }

  Future<void> clear() {
    hide();
    _pendingWork = _pendingWork.then((_) => _releaseFile());
    _layers = _sounds = _edits = const [];
    _audio?.update(soundTrack(const [], const {}));
    return _pendingWork;
  }

  Future<void> dispose() async {
    await clear();
    _audio?.dispose();
    await _player?.dispose();
  }
}
