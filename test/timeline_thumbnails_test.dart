import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';

const _duration = Duration(seconds: 16);
const _centers = [
  Duration(seconds: 1),
  Duration(seconds: 3),
  Duration(seconds: 5),
  Duration(seconds: 7),
  Duration(seconds: 9),
  Duration(seconds: 11),
  Duration(seconds: 13),
  Duration(seconds: 15),
];

void main() {
  test(
    'samples slot centers in order and publishes frames as they arrive',
    () async {
      final frames = List.generate(
        timelineThumbnailCount,
        (slot) => Uint8List.fromList([slot + 1]),
      );
      final missingReadStarted = Completer<void>();
      final missingRead = Completer<Uint8List?>();
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];
      final loading = loadTimelineThumbnails(
        _duration,
        cancellation: ThumbnailCancellation(),
        previousFrames: const [],
        readFrame: (position) async {
          final slot = seeks.length;
          seeks.add(position);
          if (slot == 1) {
            missingReadStarted.complete();
            return missingRead.future;
          }
          return frames[slot];
        },
        onFrames: snapshots.add,
      );

      await missingReadStarted.future;
      expect(seeks, _centers.take(2));
      final firstSnapshot = snapshots.last;
      expect(firstSnapshot, hasLength(timelineThumbnailCount));
      expect(firstSnapshot.first, same(frames.first));
      expect(firstSnapshot.skip(1), everyElement(isNull));
      expect(() => firstSnapshot[0] = null, throwsUnsupportedError);

      missingRead.complete(null);
      await loading;

      expect(seeks, _centers);
      expect(snapshots.last, [frames.first, null, ...frames.skip(2)]);
      expect(firstSnapshot.skip(1), everyElement(isNull));
    },
  );

  test(
    'keeps loaded slots and seeks only to missing frames on restart',
    () async {
      final second = Uint8List.fromList([2]);
      final sixth = Uint8List.fromList([6]);
      final newFrame = Uint8List.fromList([9]);
      final previousFrames =
          List<Uint8List?>.filled(timelineThumbnailCount, null)
            ..[1] = second
            ..[5] = sixth;
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];

      await loadTimelineThumbnails(
        _duration,
        cancellation: ThumbnailCancellation(),
        previousFrames: previousFrames,
        readFrame: (position) async {
          seeks.add(position);
          return newFrame;
        },
        onFrames: snapshots.add,
      );

      expect(seeks, [
        _centers.first,
        ..._centers.getRange(2, 5),
        ..._centers.skip(6),
      ]);
      expect(snapshots, isNotEmpty);
      for (final snapshot in snapshots) {
        expect(snapshot[1], same(second));
        expect(snapshot[5], same(sixth));
      }
      expect(snapshots.last, [
        newFrame,
        second,
        newFrame,
        newFrame,
        newFrame,
        sixth,
        newFrame,
        newFrame,
      ]);
      expect(previousFrames.whereType<Uint8List>(), [second, sixth]);
    },
  );

  test(
    'cancelling during a read skips the late frame and remaining seeks',
    () async {
      final cancellation = ThumbnailCancellation();
      final pendingReadStarted = Completer<void>();
      final pendingRead = Completer<Uint8List?>();
      final frame = Uint8List.fromList([1]);
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];
      final loading = loadTimelineThumbnails(
        _duration,
        cancellation: cancellation,
        previousFrames: const [],
        readFrame: (position) async {
          seeks.add(position);
          if (position == _centers[1]) {
            pendingReadStarted.complete();
            return pendingRead.future;
          }
          return frame;
        },
        onFrames: snapshots.add,
      );

      await pendingReadStarted.future;
      expect(snapshots.last.first, same(frame));
      final published = snapshots.length;
      cancellation.cancel();
      expect(cancellation.isCancelled, isTrue);
      await cancellation.whenCancelled;
      pendingRead.complete(Uint8List.fromList([2]));
      await loading;

      expect(seeks, _centers.take(2));
      expect(snapshots, hasLength(published));
      expect(snapshots.last.skip(1), everyElement(isNull));
    },
  );
}
