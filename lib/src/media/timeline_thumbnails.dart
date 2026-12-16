import 'dart:async';
import 'dart:developer' show log;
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

  // Three maximum-width strips. Keep recently visited windows during pans.
  static const _maxSamples = 3 * 64;
  final _samples = <int, Uint8List>{};

  static void _logBatchError(Object error, StackTrace stackTrace) {
    log(
      'Timeline thumbnail batch failed',
      error: error,
      stackTrace: stackTrace,
    );
  }

  // Cover the clip in at most eight reads, then fill in the gaps.
  static Iterable<int> _loadOrder(int count) sync* {
    final stride = (count / 8).ceil();
    for (var offset = 0; offset < stride; offset++) {
      for (var index = offset; index < count; index += stride) {
        yield index;
      }
    }
  }

  /// Sample the half-open source interval from [start] to [end] (or clip end).
  /// Both readers receive absolute source times. A failed or incomplete batch
  /// reports once through [onBatchError] before retrying uncovered slots.
  Future<void> load({
    required int count,
    Duration start = Duration.zero,
    Duration? end,
    required ThumbnailCancellation cancellation,
    Stream<Uint8List> Function(List<Duration> positions)? readBatch,
    void Function(Object, StackTrace) onBatchError = _logBatchError,
    required Future<Uint8List?> Function(Duration) readFrame,
    required void Function(List<Uint8List?>) onFrames,
  }) async {
    final stop = end ?? duration;
    if (cancellation.isCancelled ||
        count <= 0 ||
        start.isNegative ||
        stop > duration ||
        start >= stop) {
      return;
    }
    final span = stop - start;
    final first = start.inMicroseconds;
    final length = span.inMicroseconds;
    int center(int index) => first + length * (2 * index + 1) ~/ (2 * count);

    // Only reuse a frame inside its new interval. When shrinking, prefer
    // the one nearest the center and retain the others for a later resize.
    final positions = List<int?>.filled(count, null);
    for (final time in _samples.keys) {
      if (time < first || time >= stop.inMicroseconds) continue;
      final index = (time - first) * count ~/ length;
      final prior = positions[index];
      final target = center(index);
      if (prior == null || (time - target).abs() < (prior - target).abs()) {
        positions[index] = time;
      }
    }

    // Move reused samples to the end before making space for new ones.
    Uint8List? reuse(int? time) {
      if (time == null) return null;
      final frame = _samples.remove(time)!;
      return _samples[time] = frame;
    }

    final frames = positions.map(reuse).toList();
    onFrames(List.unmodifiable(frames));

    Duration position(int index) => Duration(microseconds: center(index));
    void publish(int index, Uint8List frame) {
      _samples[center(index)] = frame;
      if (_samples.length > _maxSamples) _samples.remove(_samples.keys.first);
      frames[index] = frame;
      onFrames(List.unmodifiable(frames));
    }

    if (readBatch != null && !cancellation.isCancelled) {
      // Walk nearby frames once. For sparse seeks keep the early overview
      // across the clip, since the decoder will seek for each tile anyway.
      final order = span ~/ count > const Duration(milliseconds: 1500)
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
        if (cancellation.isCancelled || next == missing.length) return;
        throw StateError(
          'Received $next of ${missing.length} timeline thumbnails',
        );
      } catch (error, stack) {
        if (cancellation.isCancelled) return;
        // A decoder can fail after some frames. Only retry the missing ones.
        onBatchError(error, stack);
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
