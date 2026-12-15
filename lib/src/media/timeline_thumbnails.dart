import 'dart:async';
import 'dart:typed_data';

final class ThumbnailCancellation {
  final _signal = Completer<void>();

  bool get isCancelled => _signal.isCompleted;
  Future<void> get whenCancelled => _signal.future;

  void cancel() {
    if (!isCancelled) _signal.complete();
  }
}

/// Keeps samples for one clip at their original timestamps across resizes.
final class TimelineThumbnails {
  TimelineThumbnails(this.duration);

  final Duration duration;
  final _samples = <int, Uint8List>{};

  // Cover the clip in at most eight reads, then fill in the gaps.
  static Iterable<int> _loadOrder(int count) sync* {
    final stride = (count / 8).ceil();
    for (var offset = 0; offset < stride; offset++) {
      for (var index = offset; index < count; index += stride) {
        yield index;
      }
    }
  }

  Future<void> load({
    required int count,
    required ThumbnailCancellation cancellation,
    Stream<Uint8List> Function(List<Duration> positions)? readBatch,
    required Future<Uint8List?> Function(Duration) readFrame,
    required void Function(List<Uint8List?>) onFrames,
  }) async {
    final length = duration.inMicroseconds;
    if (cancellation.isCancelled || count <= 0 || length <= 0) return;
    int center(int index) => length * (2 * index + 1) ~/ (2 * count);

    // Only reuse a frame inside its new interval. When shrinking, prefer
    // the one nearest the center and retain the others for a later resize.
    final positions = List<int?>.filled(count, null);
    for (final time in _samples.keys) {
      final index = time * count ~/ length;
      final prior = positions[index];
      final target = center(index);
      if (prior == null || (time - target).abs() < (prior - target).abs()) {
        positions[index] = time;
      }
    }
    final frames = [for (final time in positions) _samples[time]];
    onFrames(List.unmodifiable(frames));

    Duration position(int index) => Duration(microseconds: center(index));
    void publish(int index, Uint8List frame) {
      _samples[center(index)] = frame;
      frames[index] = frame;
      onFrames(List.unmodifiable(frames));
    }

    if (readBatch != null && !cancellation.isCancelled) {
      // Walk nearby frames once. For sparse seeks keep the early overview
      // across the clip, since the decoder will seek for each tile anyway.
      final order = duration ~/ count > const Duration(milliseconds: 1500)
          ? _loadOrder(count)
          : frames.asMap().keys;
      final missing = [
        for (final i in order)
          if (frames[i] == null) i,
      ];
      if (missing.isEmpty) return;
      try {
        var next = 0;
        await for (final frame in readBatch(missing.map(position).toList())) {
          if (cancellation.isCancelled) return;
          publish(missing[next++], frame);
        }
        if (next == missing.length) return;
      } catch (_) {
        // A decoder can fail after some frames. Only retry the missing ones.
      }
    }

    for (final index in _loadOrder(count)) {
      if (cancellation.isCancelled) return;
      if (frames[index] != null) continue;
      final frame = await readFrame(position(index));
      if (cancellation.isCancelled) return;
      if (frame != null) publish(index, frame);
    }
  }
}
