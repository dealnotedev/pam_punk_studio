import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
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
import 'preview_image.dart';
import 'preview_texture.dart';
import 'time_map.dart';

/// The display clock is independent of decode throughput. The worker reads
/// the original recording, and only the newest requested frame waits for
/// upload. There is no render job or secondary media player.
final class TimePreview {
  TimePreview({
    required this.onChanged,
    required this.onError,
    required VoidCallback onAudioError,
    this.useHardware = true,
    this.refineOnPause = true,
    this.decodeImage,
    this.onPressure,
  }) : _audio = LiveAudio(onUnavailable: onAudioError);

  final VoidCallback onChanged, onError;
  final LiveAudio _audio;
  final _positions = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final image = ValueNotifier<ui.Image?>(null);
  final bool useHardware;
  final bool refineOnPause;
  final PreviewPixelDecoder? decodeImage;
  final ValueChanged<bool>? onPressure;
  int? _longEdge = 960;
  int _cacheBytes = 192 << 20;
  int _wanted = 0, _busy = 0;
  Duration _sampleStart = Duration.zero;
  PreviewFormat? get format => _decoder?.format;
  PreviewDecodeFailure? _failure;
  PreviewDecodeFailure? get failure => _failure;

  void configure({required int? longEdge, required int cacheBytes}) {
    if (_longEdge == longEdge && _cacheBytes == cacheBytes) return;
    _longEdge = longEdge;
    _cacheBytes = cacheBytes;
    _resize();
  }

  PreviewFormat _format(VideoInfo video) => PreviewFormat(
    video,
    longEdge: refineOnPause && active && !_running ? null : _longEdge,
    cacheBytes: _cacheBytes,
  );

  // Retain the live clock and audio queue. The previous image stays on
  // screen until the same source moment is available at the new resolution.
  void _resize({bool redraw = true}) {
    final video = _video;
    if (_disposed || video == null || !_decoder!.resize(_format(video))) return;
    _revision++;
    _displayed = -1;
    _resetSamples();
    if (redraw && active && _target != null) _request();
  }

  void _resetSamples() {
    _wanted = _busy = 0;
    _sampleStart = _watch.elapsed;
  }

  final texture = ValueNotifier<int?>(null);
  final revision = ValueNotifier<int>(0);
  String get backend => texture.value != null
      ? 'd3d11va'
      : image.value != null
      ? 'software'
      : 'pending';
  PreviewTexture? _surface;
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
  Duration? _previewEnd;
  bool _disposed = false, _running = false, _loop = false;
  bool _drawing = false, _first = false;
  Future<void>? _pendingDraw;
  int _revision = 0, _output = -1, _displayed = -1;
  ({int index, bool reverse})? _target;

  bool get active => _clock != null;
  bool get playing => _running;
  bool get completed => active && _position >= clock!.duration;
  // At EOF keep the last frame's overlays visible while the player is paused.
  Duration get position =>
      completed && clock!.plan != null ? _clock!.timeAt(_output) : _position;

  /// In a reverse pass the continuous edit cursor lies just before the next
  /// frame. Return the actual sampled frame when switching back to the source.
  Duration sourcePositionAt(Duration output) {
    final clock = _clock;
    if (clock == null || clock.map.plan == null) return output;
    return clock.timeAt(clock.sample(clock.indexAt(output)).index);
  }

  Stream<Duration> get positions => _positions.stream;
  Stream<bool> get playback => _playing.stream;
  TimeMap? get clock => _clock?.map;
  List<Caption> get layers => _layers;

  /// The edited frame on screen, or the one that was on screen when the
  /// decoder last failed. A retry resumes it instead of the plain recording.
  ({TimeMap map, Duration output, Duration source})? get resumableEdit {
    final map = clock;
    if (map == null) return _lostEdit;
    if (map.plan == null) return null;
    return (map: map, output: position, source: sourcePositionAt(position));
  }

  ({TimeMap map, Duration output, Duration source})? _lostEdit;
  AudioFailure? get audioFailure => _audio.failure;

  void retryAudio() {
    if (_disposed || !active || audioFailure == null) return;
    _audio.retry();
    if (!_running) return;
    if (_first) {
      _prime(_anchor);
    } else {
      _sync();
    }
  }

  void prepare({
    required VideoInfo video,
    required String ffmpeg,
    required Duration position,
    bool warm = true,
  }) {
    if (_disposed) return;
    if (video != _video) {
      if (_video != null) unawaited(clear());
      _failure = null;
      _video = video;
    }
    final decoder = _decoder ??= FrameDecoder(
      video: video,
      ffmpeg: ffmpeg,
      initialFormat: _format(video),
      adapter: useHardware ? PreviewTexture.adapter() : null,
    );
    if (warm && !active) {
      _resize(redraw: false);
      decoder.warm(position);
    }
    _audio.prepare(video: video, ffmpeg: ffmpeg);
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
    bool sourceMuted = false,
    bool adjust = false,
    bool play = true,
    bool loop = false,
    Duration? until,
  }) {
    if (_disposed) return;
    _lostEdit = null;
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
    _previewEnd = play && until != null && until < map.duration ? until : null;
    _loop = loop;
    _rate = rate;
    _volume = volume;
    update(layers, sources, sourceMuted: sourceMuted, force: true);
    _start(
      start,
      play: continuing ? playing : play,
      waitForFrame: !continuing || _first,
    );
    onChanged();
  }

  void update(
    List<Caption> layers,
    Map<String, SoundSource> sources, {
    required bool sourceMuted,
    bool force = false,
  }) {
    if (!active) return;
    _layers = clock!.project(layers);
    final sounds = _layers.where((l) => l.isSound).toList();
    if (force ||
        sourceMuted != _audio.sourceMuted ||
        !listEquals(sounds, _sounds)) {
      _sounds = sounds;
      _audio.configure(
        map: clock!,
        mix: soundTrack(sounds, sources, sourceMuted: sourceMuted),
      );
    }
  }

  void changeRate(double rate) {
    if (!active || _rate == rate) return;
    _anchor = _elapsed;
    _watch.reset();
    _resetSamples();
    _rate = rate;
    _audio.reset();
    _sync();
  }

  void changeVolume(double volume) {
    if (!active) return;
    _volume = volume;
    _sync();
  }

  void _resetTicker({required bool play}) {
    if (_ticker.isActive) _ticker.stop();
    // The last playback copy may still be in flight. A stop needs a ready
    // texture even if both the sample and the preview resolution stay put.
    if (_running && !play && texture.value != null) _displayed = -1;
    _running = play;
  }

  void _start(Duration from, {required bool play, bool waitForFrame = true}) {
    final duration = clock!.duration;
    _anchor = from.isNegative
        ? Duration.zero
        : from > duration
        ? duration
        : from;
    if (_anchor == duration) {
      if (play && _loop) {
        _anchor = Duration.zero;
      } else {
        play = false;
      }
    }
    _resetTicker(play: play);
    _watch
      ..stop()
      ..reset();
    if (waitForFrame) _revision++;
    _output = -1;
    _first = waitForFrame;
    _resize(redraw: false);
    _resetSamples();
    _playing.add(play);
    _audio.reset();
    if (_first && play) _prime(_anchor);
    _render(_anchor);
    if (!_first && _running) _begin();
  }

  void _prime(Duration position) {
    _audio.prime(position: position, rate: _rate, volume: _volume);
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
    _previewEnd = null;
    if (active) _start(to, play: playing);
  }

  void toggle() {
    if (!active) return;
    _previewEnd = null;
    if (_running) {
      _pause();
    } else if (completed) {
      _start(Duration.zero, play: true);
    } else {
      _running = true;
      _resize();
      _resetSamples();
      _playing.add(true);
      if (_first) {
        _prime(_position);
      } else {
        _begin();
      }
    }
  }

  void _pause({bool redraw = true}) {
    // A ticker may land partway through a frame. Anchor stepping, overlays
    // and copying to the image's timestamp, preserving explicit paused seeks.
    if (redraw && _watch.isRunning && !completed && _output >= 0) {
      _position = _anchor = _clock!.timeAt(_output);
      _watch.reset();
    }
    _watch.stop();
    if (_running) _playing.add(false);
    _resetTicker(play: false);
    _audio.reset();
    if (redraw) {
      _resize(redraw: false);
      if (_target != null) _request();
    }
  }

  Duration get _elapsed => _anchor + _watch.elapsed * _rate;

  void _tick(Duration _) {
    if (!active || _first || !_running) return;
    final time = _elapsed;
    final limit = _previewEnd;
    if (limit != null && time >= limit) {
      // Preview a layer on the full result clock, even when both ends lie
      // inside the same frozen frame or the second pass of a replay.
      _previewEnd = null;
      _render(limit - const Duration(microseconds: 1));
      _pause();
      return;
    }
    if (time >= clock!.duration) {
      if (_loop) {
        _start(Duration.zero, play: true);
        return;
      }
      _render(clock!.duration);
      _pause();
      return;
    }
    final before = _output;
    final decoding = _drawing;
    _render(time);
    _sync();
    if (onPressure == null) return;
    // Count missed deadlines once, even when several source frames are
    // intentionally skipped by a fast pass or repeated during a hold.
    if (_output != before) {
      final cadence = math.max(1, _rate * _clock!.fps / 60);
      final steps = ((_output - before) / cadence).round().clamp(1, 60);
      _wanted += steps;
      _busy += steps - 1;
      if (decoding && _target!.index != _displayed) _busy++;
    }
    if (_watch.elapsed - _sampleStart >= const Duration(seconds: 1)) {
      if (_wanted > 0) onPressure!(_busy / _wanted > .18);
      _resetSamples();
    }
  }

  void _render(Duration time) {
    final clock = _clock!;
    _position = time;
    final output = clock.indexAt(time);
    final atSourceEnd = completed && clock.map.plan == null;
    if (atSourceEnd) _positions.add(time);
    if (output == _output) return;
    _output = output;
    // An explicit paused seek can start a layer between two video samples.
    // Keep its cursor exact even when the decoded picture stays unchanged.
    if (!atSourceEnd) {
      _positions.add(
        !playing && clock.map.plan != null ? position : clock.timeAt(output),
      );
    }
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
    _pendingDraw = _draw(_decoder!, target, _revision);
  }

  Future<void> _draw(
    FrameDecoder decoder,
    ({int index, bool reverse}) target,
    int generation,
  ) async {
    bool stale() => _disposed || generation != _revision;
    final playback = _running;
    bool staleTexture() => stale() || (playback && !_running);
    try {
      var frame = await decoder.render(
        target.index,
        reverse: playback && target.reverse,
        output: playback ? FrameOutput.playback : FrameOutput.still,
      );
      if (frame.surface != 0 ? staleTexture() : stale()) {
        // Even a software retry can follow a write to the shared image.
        if (texture.value != null) _displayed = -1;
        return;
      }
      if (frame.surface != 0) {
        final surface = _surface ??= PreviewTexture();
        final id = await surface.present(
          frame.surface,
          decoder.format,
          stale: staleTexture,
        );
        if (staleTexture()) {
          _displayed = -1;
          return;
        }
        if (id != null) {
          _displayed = target.index;
          texture.value = id;
          revision.value++;
          _presented();
          return;
        }
        // The engine may be running on a software renderer or have lost
        // its graphics device. Retry this exact frame on the CPU.
        _displayed = -1;
        frame = await decoder.render(
          target.index,
          reverse: target.reverse,
          output: FrameOutput.software,
        );
        if (stale()) return;
      }
      final next = await _upload(decoder.format, frame.pixels!);
      if (stale()) {
        next.dispose();
        return;
      }
      final old = image.value;
      _displayed = target.index;
      image.value = next;
      texture.value = null;
      old?.dispose();
      if (_surface != null) {
        unawaited(_surface!.close());
        _surface = null;
      }
      revision.value++;
      _presented();
    } catch (error) {
      if (!stale()) {
        debugPrint('Live video decode failed: $error');
        _failure = error is PreviewDecodeFailure ? error : null;
        // The edit clock disappears on release. Keep its source time so a
        // retry can resume on the same frame, including during reverse.
        final lost = resumableEdit;
        unawaited(_release(sourcePositionAt(position)));
        _lostEdit = lost;
        onChanged();
        onError();
      }
    } finally {
      _pendingDraw = null;
      _drawing = false;
      if (active && (_first || _target?.index != _displayed)) _request();
    }
  }

  void _presented() {
    if (!_first) return;
    _first = false;
    _begin();
  }

  Completer<void>? _uploadCancel;

  Future<ui.Image> _upload(
    PreviewFormat format,
    TransferableTypedData data,
  ) async {
    final cancel = _uploadCancel = Completer<void>();
    try {
      return await previewImage(
        format,
        data,
        decode: decodeImage,
        cancelled: cancel.future,
      );
    } finally {
      _uploadCancel = null;
    }
  }

  Future<Uint8List?> screenshot() async {
    // A pause may have queued a full-size redraw behind a playing frame.
    // Wait through both and reject a copy if the user has moved on.
    final generation = _revision;
    while (active && !_running && _pendingDraw != null) {
      await _pendingDraw;
      if (_disposed || _running || generation != _revision) return null;
    }
    var frame = image.value?.clone();
    if (frame == null) {
      final decoder = _decoder;
      if (_drawing ||
          decoder == null ||
          texture.value == null ||
          _displayed < 0) {
        return null;
      }
      _drawing = true;
      try {
        final format = decoder.format;
        final data = await decoder.frame(_displayed, reverse: false);
        if (_disposed || generation != _revision) return null;
        frame = await _upload(format, data);
        if (_disposed || generation != _revision) {
          frame.dispose();
          return null;
        }
      } catch (_) {
        if (_disposed || generation != _revision) return null;
        rethrow;
      } finally {
        _drawing = false;
        if (active && (_first || _target?.index != _displayed)) _request();
      }
    }
    return encodePreviewPng(frame);
  }

  void hide() {
    _revision++;
    _uploadCancel?.complete();
    _uploadCancel = null;
    _pause(redraw: false);
    _clock = null;
    _position = Duration.zero;
    _target = null;
    _layers = _sounds = const [];
    _displayed = -1;
    final old = image.value;
    image.value = null;
    texture.value = null;
    old?.dispose();
  }

  Future<void> clear() => _release(Duration.zero);

  Future<void> _release(Duration sourcePosition) async {
    hide();
    _position = sourcePosition;
    _video = null;
    final decoder = _decoder;
    _decoder = null;
    final surface = _surface;
    _surface = null;
    await Future.wait([
      if (decoder != null) decoder.close(),
      if (surface != null) surface.close(),
      _audio.clear(),
    ]);
  }

  Future<void> dispose() async {
    _disposed = true;
    await clear();
    _ticker.dispose();
    image.dispose();
    texture.dispose();
    revision.dispose();
    await _audio.dispose();
    await _positions.close();
    await _playing.close();
  }
}
