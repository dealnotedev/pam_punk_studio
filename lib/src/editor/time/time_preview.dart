import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../media/video_engine.dart';
import '../sounds/sound_source.dart';
import '../sounds/sound_track.dart';
import '../text/caption.dart';
import 'frame_decoder.dart';
import 'live_audio.dart';
import 'playback_clock.dart';
import 'time_map.dart';

/// The display clock is independent of decode throughput. The worker reads
/// the original recording, and only the newest requested frame waits for
/// upload. There is no render job or secondary media player.
final class TimePreview {
  TimePreview({
    required this.onChanged,
    required this.onError,
    required VoidCallback onAudioError,
  }) : _audio = LiveAudio(onUnavailable: onAudioError);

  final VoidCallback onChanged, onError;
  final LiveAudio _audio;
  final _positions = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final image = ValueNotifier<ui.Image?>(null);
  final _watch = Stopwatch();
  late final _ticker = Ticker(_tick);
  VideoInfo? _video;
  FrameDecoder? _decoder;
  PlaybackClock? _clock;
  List<Caption> _layers = const [];
  List<Caption> _sounds = const [];
  double _rate = 1, _volume = 100;
  Duration _anchor = Duration.zero;
  Duration _position = Duration.zero;
  bool _disposed = false, _running = false;
  bool _drawing = false, _first = false;
  int _revision = 0, _output = -1, _displayed = -1;
  ({int index, bool reverse})? _target;

  bool get active => _clock != null;
  bool get playing => _running;
  bool get completed => active && _position >= clock!.duration;
  // At EOF keep the last frame's overlays visible while the player is paused.
  Duration get position => completed ? _clock!.timeAt(_output) : _position;
  Stream<Duration> get positions => _positions.stream;
  Stream<bool> get playback => _playing.stream;
  TimeMap? get clock => _clock?.map;
  List<Caption> get layers => _layers;

  void prepare({
    required VideoInfo video,
    required String ffmpeg,
    required Duration position,
    bool warm = true,
  }) {
    if (_disposed) return;
    if (video != _video) {
      unawaited(clear());
      _video = video;
    }
    final decoder = _decoder ??= FrameDecoder(video: video, ffmpeg: ffmpeg);
    if (warm && !active) decoder.warm(position);
    _audio.prepare(video: video, ffmpeg: ffmpeg, sourcePosition: position);
  }

  void show({
    required VideoInfo video,
    required String ffmpeg,
    required TimeMap map,
    required List<Caption> layers,
    required Map<String, SoundSource> sources,
    required Duration position,
    required double rate,
    required double volume,
    bool adjust = false,
  }) {
    if (_disposed) return;
    prepare(
      video: video,
      ffmpeg: ffmpeg,
      position: map.sourceAt(position),
      warm: false,
    );
    final previous = clock;
    final next = PlaybackClock(map, _decoder!.format.fps);
    final continuing = adjust && previous != null && !completed;
    final start = continuing ? next.remapFrom(previous, _elapsed) : position;
    _clock = next;
    _rate = rate;
    _volume = volume;
    update(layers, sources, force: true);
    _start(
      start,
      play: !continuing || playing,
      waitForFrame: !continuing || _first,
    );
    onChanged();
  }

  void update(
    List<Caption> layers,
    Map<String, SoundSource> sources, {
    bool force = false,
  }) {
    if (!active) return;
    _layers = clock!.project(layers);
    final sounds = _layers.where((l) => l.isSound).toList();
    if (force || !listEquals(sounds, _sounds)) {
      _sounds = sounds;
      _audio.configure(map: clock!, mix: soundTrack(sounds, sources));
    }
  }

  void changeRate(double rate) {
    if (!active || _rate == rate) return;
    _anchor = _elapsed;
    _watch.reset();
    _rate = rate;
    _audio.reset();
    _sync();
  }

  void changeVolume(double volume) {
    if (!active) return;
    _volume = volume;
    _sync();
  }

  void _start(Duration from, {required bool play, bool waitForFrame = true}) {
    final duration = clock!.duration;
    _anchor = from < Duration.zero || from >= duration ? Duration.zero : from;
    _watch
      ..stop()
      ..reset();
    if (waitForFrame) _revision++;
    _output = -1;
    _first = waitForFrame;
    _running = play;
    _playing.add(play);
    _audio.reset();
    _render(_anchor);
    if (!_first && _running) _begin();
  }

  void _begin() {
    if (!_running) return;
    _watch.start();
    if (!_ticker.isActive) _ticker.start();
    _sync();
  }

  void _sync() {
    _audio.sync(
      position: _position,
      playing: _running && !_first,
      rate: _rate,
      volume: _volume,
    );
  }

  void seek(Duration to) {
    if (active) _start(to, play: playing);
  }

  void toggle() {
    if (!active) return;
    if (_running) {
      _pause();
    } else if (completed) {
      _start(Duration.zero, play: true);
    } else {
      _running = true;
      _playing.add(true);
      if (!_first) _begin();
    }
  }

  void _pause() {
    if (_ticker.isActive) _ticker.stop();
    _watch.stop();
    if (_running) _playing.add(false);
    _running = false;
    _audio.reset();
  }

  Duration get _elapsed => _anchor + _watch.elapsed * _rate;

  void _tick(Duration _) {
    if (!active || _first || !_running) return;
    final time = _elapsed;
    if (time >= clock!.duration) {
      _render(clock!.duration);
      _pause();
      return;
    }
    _render(time);
    _sync();
  }

  void _render(Duration time) {
    final clock = _clock!;
    _position = time;
    final output = clock.indexAt(time);
    if (output == _output) return;
    _output = output;
    _positions.add(clock.timeAt(output));
    _target = clock.sample(output);
    _request();
  }

  void _request() {
    if (_drawing || !active) return;
    final target = _target!;
    if (target.index == _displayed) {
      _presented();
      return;
    }
    _drawing = true;
    unawaited(_draw(_decoder!, target, _revision));
  }

  Future<void> _draw(
    FrameDecoder decoder,
    ({int index, bool reverse}) target,
    int revision,
  ) async {
    try {
      final bytes = await decoder.frame(target.index, reverse: target.reverse);
      if (_disposed || revision != _revision) return;
      final ready = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        bytes.materialize().asUint8List(),
        decoder.format.width,
        decoder.format.height,
        ui.PixelFormat.bgra8888,
        ready.complete,
      );
      final frame = await ready.future;
      if (_disposed || revision != _revision) {
        frame.dispose();
        return;
      }
      final old = image.value;
      _displayed = target.index;
      image.value = frame;
      old?.dispose();
      _presented();
    } catch (error) {
      if (!_disposed && revision == _revision) {
        debugPrint('Live video decode failed: $error');
        unawaited(clear());
        onChanged();
        onError();
      }
    } finally {
      _drawing = false;
      if (active && (_first || _target?.index != _displayed)) _request();
    }
  }

  void _presented() {
    if (!_first) return;
    _first = false;
    _begin();
  }

  Future<Uint8List?> screenshot() async {
    final frame = image.value?.clone();
    if (frame == null) return null;
    try {
      final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
      return bytes?.buffer.asUint8List();
    } finally {
      frame.dispose();
    }
  }

  void hide() {
    _revision++;
    _pause();
    _clock = null;
    _target = null;
    _layers = _sounds = const [];
    _displayed = -1;
    final old = image.value;
    image.value = null;
    old?.dispose();
  }

  Future<void> clear() async {
    hide();
    _video = null;
    final decoder = _decoder;
    _decoder = null;
    await Future.wait([if (decoder != null) decoder.close(), _audio.clear()]);
  }

  Future<void> dispose() async {
    _disposed = true;
    await clear();
    _ticker.dispose();
    image.dispose();
    await _audio.dispose();
    await _positions.close();
    await _playing.close();
  }
}
