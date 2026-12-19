import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';

const _duration = Duration(seconds: 16);
const _denseDuration = Duration(seconds: 8);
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
    'edited strips decode held and repeated frames once in source order',
    () async {
      final thumbnails = TimelineThumbnails(_duration);
      final reads = <Duration>[];
      late List<Uint8List?> frames;
      Future<void> show(List<Duration> positions) => thumbnails.load(
        count: positions.length,
        end: const Duration(seconds: 24),
        sourcePositions: positions,
        cancellation: ThumbnailCancellation(),
        readBatch: (times) async* {
          reads.addAll(times);
          for (final time in times) {
            yield Uint8List.fromList([time.inSeconds]);
          }
        },
        readFrame: (_) async => fail('A complete batch needs no single reads'),
        onFrames: (snapshot) => frames = snapshot,
      );
      await show([
        _centers[4],
        _centers[0],
        _centers[0],
        _centers[2],
        _centers[4],
      ]);
      expect(reads, [_centers[0], _centers[2], _centers[4]]);
      expect(frames.map((f) => f!.single), [9, 1, 1, 5, 9]);
      expect(frames[1], same(frames[2]));
      await show([_centers[2], _centers[0]]);
      expect(reads, hasLength(3));
      expect(frames.map((f) => f!.single), [5, 1]);
    },
  );

  test(
    'samples eight slot centers in order and publishes each available frame',
    () async {
      final frames = List.generate(
        _centers.length,
        (slot) => Uint8List.fromList([slot + 1]),
      );
      final missingReadStarted = Completer<void>();
      final missingRead = Completer<Uint8List?>();
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];
      final loading = TimelineThumbnails(_duration).load(
        count: 8,
        cancellation: ThumbnailCancellation(),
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
      expect(firstSnapshot, hasLength(8));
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

  test('the first eight reads span a wide track before filling gaps', () async {
    final thumbnails = TimelineThumbnails(const Duration(seconds: 48));
    final reads = <int>[];
    late List<Uint8List?> frames;
    await thumbnails.load(
      count: 24,
      cancellation: ThumbnailCancellation(),
      readBatch: (positions) async* {
        for (final time in positions) {
          reads.add(time.inSeconds);
          yield Uint8List.fromList([time.inSeconds]);
        }
      },
      readFrame: (_) async => fail('A complete batch needs no single reads'),
      onFrames: (snapshot) => frames = snapshot,
    );

    expect(reads.take(8), [1, 7, 13, 19, 25, 31, 37, 43]);
    expect(reads, hasLength(24));
    expect(frames.map((frame) => frame!.single), [
      for (var second = 1; second < 48; second += 2) second,
    ]);
  });

  for (final throws in [false, true]) {
    final reason = throws ? 'an error' : 'early EOF';
    test('batch frames appear before $reason and only gaps retry', () async {
      final failures = <(Object, StackTrace)>[];
      final error = StateError('Batch interrupted');
      final centers = [for (final time in _centers) time ~/ 2];
      final frames = List.generate(8, (i) => Uint8List.fromList([i]));
      final batches = <List<Duration>>[];
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];
      final paused = Completer<void>();
      final resume = Completer<void>();
      final loading = TimelineThumbnails(_denseDuration).load(
        count: 8,
        cancellation: ThumbnailCancellation(),
        readBatch: (positions) async* {
          batches.add(positions);
          yield frames[0];
          paused.complete();
          await resume.future;
          yield frames[1];
          if (throws) throw error;
        },
        onBatchError: (issue, stack) => failures.add((issue, stack)),
        readFrame: (time) async {
          seeks.add(time);
          return frames[centers.indexOf(time)];
        },
        onFrames: snapshots.add,
      );

      await paused.future;
      expect(batches, [centers]);
      expect(seeks, isEmpty);
      final partial = snapshots.last;
      expect(partial.first, same(frames.first));
      expect(partial.skip(1), everyElement(isNull));
      expect(() => partial[0] = null, throwsUnsupportedError);

      resume.complete();
      await loading;
      expect(seeks, centers.skip(2));
      expect(failures, hasLength(1));
      final (issue, stack) = failures.single;
      expect(stack.toString(), isNotEmpty);
      if (throws) {
        expect(issue, same(error));
      } else {
        expect(issue.toString(), contains('2 of 8'));
      }
      expect(snapshots.last, frames);
      expect(partial.skip(1), everyElement(isNull));
    });
  }

  for (final throws in [false, true]) {
    final completion = throws ? 'a decoder error' : 'early EOF';
    test(
      'cancellation followed by $completion needs no diagnostic or retry',
      () async {
        final cancellation = ThumbnailCancellation();
        await TimelineThumbnails(_duration).load(
          count: 8,
          cancellation: cancellation,
          readBatch: (_) async* {
            yield Uint8List.fromList([1]);
            cancellation.cancel();
            if (throws) throw StateError('Decoder closed');
          },
          onBatchError: (issue, _) => fail('Logged cancellation: $issue'),
          readFrame: (_) async => fail('Cancelled batches must not retry'),
          onFrames: (_) {},
        );
      },
    );
  }

  test('zoom reuses only samples inside the visible source interval', () async {
    final thumbnails = TimelineThumbnails(_duration);
    final reads = <Duration>[];
    late List<Uint8List?> frames;
    Future<void> load({int start = 0, int? end}) => thumbnails.load(
      count: 8,
      start: Duration(seconds: start),
      end: end == null ? null : Duration(seconds: end),
      cancellation: ThumbnailCancellation(),
      readBatch: (positions) async* {
        reads.addAll(positions);
        for (final position in positions) {
          yield Uint8List.fromList([position.inMilliseconds ~/ 250]);
        }
      },
      readFrame: (_) async => fail('A complete batch needs no single reads'),
      onFrames: (snapshot) => frames = snapshot,
    );

    await load();
    final original = frames;
    reads.clear();
    await load(start: 3, end: 7);
    expect(reads.map((t) => t.inMilliseconds), [
      3750,
      4250,
      4750,
      5750,
      6250,
      6750,
    ]);
    expect(frames.map((f) => f!.single), [12, 15, 17, 19, 20, 23, 25, 27]);
    reads.clear();
    await load();
    expect(reads, isEmpty);
    expect(frames, original);
  });

  test('resizing batches only missing slots in chronological order', () async {
    final thumbnails = TimelineThumbnails(_denseDuration);
    final batches = <List<Duration>>[];
    late List<Uint8List?> frames;
    Future<void> load(int count) => thumbnails.load(
      count: count,
      cancellation: ThumbnailCancellation(),
      readBatch: (positions) async* {
        batches.add(positions);
        for (final time in positions) {
          yield Uint8List.fromList([time.inMilliseconds ~/ 250]);
        }
      },
      readFrame: (_) async => fail('A complete batch needs no single reads'),
      onFrames: (snapshot) => frames = snapshot,
    );

    await load(8);
    final original = frames;
    await load(16);
    final expanded = frames;
    expect(expanded.take(4).map((frame) => frame!.single), [1, 2, 5, 6]);
    await load(8);
    expect(frames, original);
    await load(16);
    expect(frames, expanded);
    expect(batches, [
      for (final offset in [500, 250])
        [
          for (var i = 0; i < 8; i++)
            Duration(seconds: i, milliseconds: offset),
        ],
    ]);
  });

  test(
    'panning retains the last three full strips and evicts older samples',
    () async {
      final thumbnails = TimelineThumbnails(const Duration(minutes: 5));
      final reads = <Duration>[];
      Future<void> show(int minute) => thumbnails.load(
        count: 64,
        start: Duration(minutes: minute),
        end: Duration(minutes: minute + 1),
        cancellation: ThumbnailCancellation(),
        readFrame: (position) async {
          reads.add(position);
          return Uint8List.fromList([minute]);
        },
        onFrames: (_) {},
      );

      await show(0);
      await show(1);
      await show(2);
      await show(0);
      expect(reads, hasLength(192));
      await show(3);
      reads.clear();
      await show(0);
      await show(2);
      await show(3);
      expect(reads, isEmpty);
      await show(1);
      expect(reads, hasLength(64));
      expect(reads.every((time) => time.inMinutes == 1), isTrue);
    },
  );

  test(
    'cancelling a batch ignores late frames and waits for cleanup',
    () async {
      final cancellation = ThumbnailCancellation();
      final waiting = Completer<void>();
      final cleaning = Completer<void>();
      final release = Completer<void>();
      final first = Uint8List.fromList([1]);
      final snapshots = <List<Uint8List?>>[];
      var completed = false;
      final loading = TimelineThumbnails(_denseDuration)
          .load(
            count: 8,
            cancellation: cancellation,
            readBatch: (_) async* {
              try {
                yield first;
                waiting.complete();
                await cancellation.whenCancelled;
                yield Uint8List.fromList([2]);
              } finally {
                cleaning.complete();
                await release.future;
              }
            },
            readFrame: (_) async => fail('Cancelled batches must not retry'),
            onFrames: snapshots.add,
          )
          .whenComplete(() => completed = true);

      await waiting.future;
      final published = snapshots.length;
      cancellation.cancel();
      await cleaning.future;
      await pumpEventQueue();
      expect(completed, isFalse);
      release.complete();
      await loading;
      expect(snapshots, hasLength(published));
      expect(snapshots.last.first, same(first));
      expect(snapshots.last.skip(1), everyElement(isNull));
    },
  );

  test(
    'keeps loaded slots and seeks only to missing frames on restart',
    () async {
      final second = Uint8List.fromList([2]);
      final sixth = Uint8List.fromList([6]);
      final newFrame = Uint8List.fromList([9]);
      final thumbnails = TimelineThumbnails(_duration);
      late List<Uint8List?> previousFrames;
      await thumbnails.load(
        count: 8,
        cancellation: ThumbnailCancellation(),
        readFrame: (position) async => switch (position.inSeconds) {
          3 => second,
          11 => sixth,
          _ => null,
        },
        onFrames: (frames) => previousFrames = frames,
      );
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];

      await thumbnails.load(
        count: 8,
        cancellation: ThumbnailCancellation(),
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

  test('resizing reuses frames in their original time intervals', () async {
    final thumbnails = TimelineThumbnails(_duration);
    final seeks = <Duration>[];
    late List<Uint8List?> frames;
    Future<void> load(int count) => thumbnails.load(
      count: count,
      cancellation: ThumbnailCancellation(),
      readFrame: (time) async {
        seeks.add(time);
        return Uint8List.fromList([time.inMilliseconds ~/ 100]);
      },
      onFrames: (snapshot) => frames = snapshot,
    );

    await load(16);
    expect(seeks.first, const Duration(milliseconds: 500));
    expect(seeks.last, const Duration(milliseconds: 15500));
    final original = frames;
    await load(24);
    expect(seeks, hasLength(24));
    expect(frames, hasLength(24));
    expect(frames.take(3).map((frame) => frame!.single), [5, 10, 15]);
    expect(frames.last, same(original.last));

    await load(8);
    expect(frames.map((frame) => frame!.single), [
      10,
      30,
      50,
      70,
      90,
      110,
      130,
      150,
    ]);
    await load(16);
    expect(frames, original);
    expect(seeks, hasLength(24));
  });

  test(
    'cancelling during a read skips the late frame and remaining seeks',
    () async {
      final cancellation = ThumbnailCancellation();
      final pendingReadStarted = Completer<void>();
      final pendingRead = Completer<Uint8List?>();
      final frame = Uint8List.fromList([1]);
      final seeks = <Duration>[];
      final snapshots = <List<Uint8List?>>[];
      final loading = TimelineThumbnails(_duration).load(
        count: 8,
        cancellation: cancellation,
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
