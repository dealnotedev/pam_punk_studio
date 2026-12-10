import 'dart:async';
import 'dart:typed_data';

const timelineThumbnailCount = 8;

final class ThumbnailCancellation {
  final _signal = Completer<void>();

  bool get isCancelled => _signal.isCompleted;
  Future<void> get whenCancelled => _signal.future;

  void cancel() {
    if (!isCancelled) _signal.complete();
  }
}

/// Samples the center of each slot and publishes a snapshot per available frame.
Future<void> loadTimelineThumbnails(
  Duration duration, {
  required ThumbnailCancellation cancellation,
  required List<Uint8List?> previousFrames,
  required Future<Uint8List?> Function(Duration) readFrame,
  required void Function(List<Uint8List?>) onFrames,
}) async {
  final frames = List<Uint8List?>.filled(timelineThumbnailCount, null)
    ..setAll(0, previousFrames);
  for (
    var index = 0;
    index < frames.length && !cancellation.isCancelled;
    index++
  ) {
    if (frames[index] != null) continue;
    final center =
        duration.inMicroseconds * (2 * index + 1) ~/ (2 * frames.length);
    final frame = await readFrame(Duration(microseconds: center));
    if (cancellation.isCancelled) return;
    if (frame != null) {
      frames[index] = frame;
      onFrames(List.unmodifiable(frames));
    }
  }
}
