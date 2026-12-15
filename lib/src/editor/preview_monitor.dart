import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/preview_quality.dart';
import '../media/video_engine.dart';
import 'preview_resolution.dart';
import 'source_preview.dart';
import 'time/preview_texture.dart';
import 'time/time_preview.dart';

/// One playback preference for both the recording and the edited timeline.
/// The export plan and the source display geometry stay independent.
final class PreviewMonitor extends ChangeNotifier {
  PreviewMonitor({
    required this.selection,
    required VideoController controller,
    required this.timed,
  }) : _controller = controller {
    _source = SourcePreview(
      controller: controller,
      onPressure: (slow) {
        if (!timed.active) _sample(slow);
      },
    );
    selection.addListener(_apply);
  }

  final ValueListenable<PreviewQuality> selection;
  final VideoController _controller;
  final TimePreview timed;
  final _policy = PreviewResolution();
  late final SourcePreview _source;
  Timer? _poll;
  VideoInfo? _video;
  int? _available;
  double _physicalEdge = 0;
  bool _scheduled = false, _disposed = false, _software = false;
  bool _wasTimed = false;
  PreviewQuality get quality => selection.value;

  int? activeHeight(bool playing) {
    final size = _video?.frameSize;
    if (size == null) return null;
    final actual = previewSize(size, playing ? _policy.longEdge : null);
    return math.min(actual.width, actual.height);
  }

  void open(VideoInfo? video) {
    _video = video;
    _poll?.cancel();
    _software = false;
    _physicalEdge = 0;
    _source.update(
      null,
      longEdge: null,
      playing: false,
      visible: false,
      adaptive: false,
    );
    if (video == null) return;
    _apply(reset: true);
    unawaited(_memory(video));
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (timed.active || _controller.player.state.playing) {
        unawaited(_memory(video));
      }
    });
  }

  Future<void> _memory(VideoInfo video) async {
    final available = await PreviewTexture.availableMemory();
    if (_disposed || video != _video || available == null) return;
    // Avoid resizing repeatedly when our own cache straddles a budget tier.
    final previous = _available;
    if (previous != null && (available - previous).abs() < previous * .2) {
      return;
    }
    _available = available;
    _apply();
  }

  /// Layout can change several times while dragging a window divider.
  /// Apply the latest dimensions after the Flutter build has completed.
  void layout(double physicalEdge) {
    if (_physicalEdge == physicalEdge && _wasTimed == timed.active) return;
    _physicalEdge = physicalEdge;
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) _apply();
    });
  }

  void timedSample(bool overloaded) {
    if (_disposed || !timed.active) return;
    if (!_software && timed.backend == 'software') {
      _software = true;
      _apply();
    }
    _sample(overloaded);
  }

  void _sample(bool overloaded) {
    if (!_disposed && _policy.sample(overloaded)) _apply();
  }

  void _apply({bool reset = false}) {
    final video = _video;
    if (_disposed || video == null) return;
    final size = video.frameSize;
    final edge = size == null ? 960 : math.max(size.width, size.height);
    _wasTimed = timed.active;
    _policy.configure(
      quality: quality,
      physicalEdge: _physicalEdge,
      sourceEdge: edge,
      available: _available,
      software: timed.active && _software,
      reset: reset,
    );
    timed.configure(
      longEdge: _policy.longEdge,
      cacheBytes: previewCacheBytes(_available),
    );
    _source.update(
      video,
      longEdge: _policy.longEdge,
      playing: _controller.player.state.playing,
      visible: !timed.active,
      adaptive: quality == PreviewQuality.auto,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    selection.removeListener(_apply);
    _source.dispose();
    super.dispose();
  }
}
