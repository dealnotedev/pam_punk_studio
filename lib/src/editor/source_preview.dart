import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../media/video_engine.dart';
import 'preview_resolution.dart';

/// Resizes the existing media_kit texture without reopening or seeking the clip.
/// The player's position, audio output, playback rate and capture stay intact.
final class SourcePreview {
  factory SourcePreview({
    required VideoController controller,
    required void Function(bool overloaded) onPressure,
  }) {
    final player = controller.player;
    return SourcePreview.withOutput(
      playing: player.stream.playing,
      rect: controller.rect,
      resize: (size) =>
          controller.setSize(width: size?.width, height: size?.height),
      redraw: () async {
        // On Windows SetSize is consumed by the next mpv render callback.
        // Updating an empty overlay requests one even on a paused frame.
        if (player.platform case final NativePlayer native) {
          await native.command(['osd-overlay', '134729', 'ass-events', '']);
        }
      },
      drops: () async {
        if (player.state.buffering) return null;
        if (player.platform case final NativePlayer native) {
          final renderer = int.tryParse(
            await native.getProperty('frame-drop-count'),
          );
          final decoder = int.tryParse(
            await native.getProperty('decoder-frame-drop-count'),
          );
          if (renderer != null && decoder != null) return renderer + decoder;
        }
        return null;
      },
      onPressure: onPressure,
    );
  }

  @visibleForTesting
  SourcePreview.withOutput({
    required Stream<bool> playing,
    required this._rect,
    required this._resize,
    required this._redraw,
    required this._drops,
    required this._onPressure,
  }) {
    _playback = playing.listen((playing) {
      if (_playing == playing) return;
      _playing = playing;
      _sync();
    });
    _rect.addListener(_check);
  }

  final ValueListenable<Rect?> _rect;
  final Future<void> Function(PreviewSize?) _resize;
  final Future<void> Function() _redraw;
  final Future<int?> Function() _drops;
  final void Function(bool) _onPressure;
  late final StreamSubscription<bool> _playback;
  VideoInfo? _video;
  int? _edge, _lastDrops;
  PreviewSize? _target;
  Timer? _pending, _verify, _monitor;
  bool _playing = false, _adaptive = false, _disposed = false;
  bool _resizing = false, _sampling = false;
  int _retries = 0;

  void update(
    VideoInfo? video, {
    required int? longEdge,
    required bool playing,
    required bool visible,
    required bool adaptive,
  }) {
    final source = visible ? video : null;
    if (_disposed ||
        (source == _video &&
            longEdge == _edge &&
            _playing == playing &&
            _adaptive == adaptive)) {
      return;
    }
    final changed = source != _video;
    _video = source;
    _edge = longEdge;
    _playing = playing;
    _adaptive = adaptive;
    _sync(changed: changed);
  }

  void _sync({bool changed = false}) {
    _monitor?.cancel();
    _monitor = null;
    _lastDrops = null;
    final source = _video?.frameSize;
    if (_disposed) return;
    if (source != null && _playing && _adaptive) {
      _monitor = Timer.periodic(const Duration(seconds: 1), _sample);
      unawaited(_sample(_monitor!));
    }
    final next = source == null
        ? null
        : previewSize(source, _playing ? _edge : null);
    if (!changed && next == _target && _retries == 0) return;
    _target = next;
    _verify?.cancel();
    _pending?.cancel();
    _retries = 0;
    if (next != null) _queue();
  }

  // Fold multiple UI or playback changes into the newest requested size.
  void _queue() {
    _pending?.cancel();
    _pending = Timer(Duration.zero, () => unawaited(_apply()));
  }

  Future<void> _apply() async {
    final target = _target;
    if (_disposed || _resizing || target == null) return;
    _resizing = true;
    try {
      if (_retries > 0) {
        // The native video-parameters listener can reset the output to the
        // source dimensions without invalidating setSize's Dart-side cache.
        await _resize(null);
        // The Windows plugin dispatches each size change on a separate
        // thread. Give the reset a frame to settle before the new limit.
        await Future<void>.delayed(const Duration(milliseconds: 16));
        if (_disposed || _target != target) return;
      }
      await _resize(target);
      if (!_playing && !_disposed && _target == target) {
        await _redraw();
      }
    } catch (error) {
      if (!_disposed) debugPrint('Source preview resize failed: $error');
    } finally {
      _resizing = false;
      if (!_disposed && _target != null) {
        if (_target != target) {
          _queue();
        } else {
          _check();
        }
      }
    }
  }

  // A successful method call only queues the native resize. Check the actual
  // texture after it has had time to arrive, including on source changes.
  void _check() {
    _verify?.cancel();
    final target = _target;
    final actual = _rect.value;
    if (_disposed || _resizing || target == null) return;
    if (actual?.width == target.width && actual?.height == target.height) {
      _retries = 0;
      return;
    }
    _verify = Timer(const Duration(milliseconds: 150), () {
      if (_retries > 0 && actual != null) {
        // The Windows software renderer independently clamps both dimensions.
        // Fit portrait and ultrawide videos inside that buffer proportionally.
        if (actual.width == math.min(target.width, 1920) &&
            actual.height == math.min(target.height, 1080)) {
          final scale = math.min(
            actual.width / target.width,
            actual.height / target.height,
          );
          final fit = previewSize(
            target,
            (math.max(target.width, target.height) * scale).floor(),
          );
          if (fit != target &&
              (fit.width != actual.width || fit.height != actual.height)) {
            _target = fit;
            _queue();
          }
          return;
        }
      }
      if (_retries >= 2) return;
      _retries++;
      _queue();
    });
  }

  Future<void> _sample(Timer timer) async {
    if (_sampling) return;
    _sampling = true;
    try {
      final drops = await _drops();
      if (timer != _monitor) return;
      final previous = _lastDrops;
      _lastDrops = drops;
      if (drops == null || previous == null || drops < previous) return;
      final fps = _video?.averageFrameRate ?? 30;
      _onPressure(drops - previous >= math.max(2, (fps * .05).ceil()));
    } catch (error) {
      if (timer == _monitor) {
        timer.cancel();
        debugPrint('Source preview statistics unavailable: $error');
      }
    } finally {
      _sampling = false;
    }
  }

  void dispose() {
    _disposed = true;
    _pending?.cancel();
    _verify?.cancel();
    _monitor?.cancel();
    _monitor = null;
    _rect.removeListener(_check);
    unawaited(_playback.cancel());
  }
}
