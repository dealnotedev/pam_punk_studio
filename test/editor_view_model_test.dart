import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/editor_view_model.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  test(
    'missing audio output keeps the video and effects preview active',
    () async {
      final playback = _FakePlayback();
      final model = _editor(playback);
      await model.loadClip('clip.mp4');
      playback.errorsController.add(
        'Could not open/initialize audio device -> no sound.',
      );
      await Future<void>.delayed(Duration.zero);
      expect(model.state.current.previewError, isNull);
      playback.errorsController.add('Video decoder failed');
      await Future<void>.delayed(Duration.zero);
      expect(model.state.current.previewError, 'Video decoder failed');
    },
  );

  test('trim clamps both handles and keeps a minimum selection', () async {
    final model = _editor(_FakePlayback());
    await model.loadClip('clip.mp4');

    expect(model.state.current.start, Duration.zero);
    expect(model.state.current.end, const Duration(seconds: 10));
    expect(model.state.current.minimumClip, const Duration(milliseconds: 100));

    model.setStart(const Duration(seconds: 11));
    expect(model.state.current.start, const Duration(milliseconds: 9900));
    model.setEnd(const Duration(seconds: 2));
    expect(model.state.current.end, const Duration(seconds: 10));

    model.setStart(const Duration(seconds: 4));
    model.setEnd(const Duration(seconds: 1));
    expect(model.state.current.end, const Duration(milliseconds: 4100));
    model.setEnd(const Duration(seconds: 12));
    model.setStart(const Duration(seconds: -1));
    expect(model.state.current.start, Duration.zero);
    expect(model.state.current.end, const Duration(seconds: 10));
  });

  test('trim keeps the entire clip when it is shorter than 100 ms', () async {
    const duration = Duration(microseconds: 750);
    final model = _editor(_FakePlayback(), duration: duration);
    await model.loadClip('short.mp4');

    model.setStart(duration);
    model.setEnd(Duration.zero);

    expect(model.state.current.minimumClip, duration);
    expect(model.state.current.start, Duration.zero);
    expect(model.state.current.end, duration);
  });

  test(
    'rapid frame steps accumulate while the first seek is in flight',
    () async {
      final playback = _FakePlayback();
      final model = _editor(
        playback,
        probe: (path) async => VideoInfo(
          path: path,
          duration: const Duration(seconds: 10),
          hasAudio: false,
          averageFrameRate: 30000 / 1001,
        ),
      );
      await model.loadClip('clip.mp4');

      final seek = Completer<void>();
      playback.seekGate = seek.future;
      model.stepTimelinePosition(TimelineTarget.playhead, 1);
      await pumpEventQueue();
      expect(playback.position, Duration.zero);
      expect(
        model.state.current.precisePosition,
        const Duration(microseconds: 33367),
      );

      model.stepTimelinePosition(TimelineTarget.playhead, 1);
      model.stepTimelinePosition(TimelineTarget.playhead, 1);
      expect(
        model.state.current.precisePosition,
        const Duration(microseconds: 100100),
      );
      seek.complete();
      await pumpEventQueue();
      expect(playback.position, const Duration(microseconds: 100100));
      expect(playback.calls, ['pause', 'seek 33', 'seek 100']);
      expect(playback.isPlaying, isFalse);

      await model.togglePlayback();
      expect(model.state.current.precisePosition, isNull);
      expect(playback.isPlaying, isTrue);
    },
  );

  test('timecode seeking and boundary edits work without a preview', () async {
    final playback = _FakePlayback()..openError = StateError('No preview');
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    expect(model.state.current.previewError, same(playback.openError));

    const time = Duration(seconds: 7, microseconds: 33367);
    model.seekPrecisely(time);
    expect(model.state.current.precisePosition, time);
    model.setStart(time);
    model.stepTimelinePosition(TimelineTarget.end, -1);

    expect(model.state.current.start, time);
    expect(model.state.current.end, const Duration(microseconds: 9966667));
    expect(playback.calls, isEmpty);
  });

  test('trim previews its boundaries and resetting pauses at zero', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    model.setStart(const Duration(seconds: 2));
    model.setEnd(const Duration(seconds: 7));
    await pumpEventQueue();

    playback.calls.clear();
    model.previewStart();
    await pumpEventQueue();
    expect(playback.calls, ['seek 2000', 'play']);

    playback.calls.clear();
    model.previewEnd();
    await pumpEventQueue();
    expect(playback.calls, ['seek 5000']);
    expect(playback.isPlaying, isTrue);

    playback.calls.clear();
    model.resetRange();
    await pumpEventQueue();
    expect(playback.calls, ['pause', 'seek 0']);
    expect(model.state.current.start, Duration.zero);
    expect(model.state.current.end, const Duration(seconds: 10));
  });

  test('an active seek is followed only by the latest pending seek', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    playback.calls.clear();

    final firstSeek = Completer<void>();
    playback.seekGate = firstSeek.future;
    model.seekOnTimeline(const Duration(seconds: 2));
    await pumpEventQueue();
    model.seekOnTimeline(const Duration(seconds: 4));
    model.seekOnTimeline(const Duration(seconds: 8));
    expect(playback.calls, ['seek 2000']);

    firstSeek.complete();
    await pumpEventQueue();
    expect(playback.calls, ['seek 2000', 'seek 8000']);
    expect(playback.position, const Duration(seconds: 8));
    expect(playback.isPlaying, isTrue);
  });

  test('a manual seek keeps a pause queued by a trim change', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    playback.calls.clear();

    final firstSeek = Completer<void>();
    playback.seekGate = firstSeek.future;
    model.seekOnTimeline(const Duration(seconds: 2));
    await pumpEventQueue();
    model.setEnd(const Duration(seconds: 5));
    model.seekOnTimeline(const Duration(seconds: 7));

    firstSeek.complete();
    await pumpEventQueue();
    expect(model.state.current.end, const Duration(seconds: 5));
    expect(playback.calls, ['seek 2000', 'pause', 'seek 7000']);
    expect(playback.isPlaying, isFalse);
  });

  test(
    'a layer preview stops at its own end and leaves the trim intact',
    () async {
      final playback = _FakePlayback();
      final model = _editor(playback);
      await model.loadClip('clip.mp4');
      model.setEnd(const Duration(seconds: 5));
      await pumpEventQueue();
      playback.calls.clear();
      model.previewFrom(
        const Duration(seconds: 4),
        until: const Duration(seconds: 6),
      );
      await pumpEventQueue();
      playback.tick(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(playback.isPlaying, isTrue);
      playback.tick(const Duration(milliseconds: 6050));
      await pumpEventQueue();
      expect(playback.calls, ['seek 4000', 'play', 'pause', 'seek 6000']);
      expect(model.state.current.end, const Duration(seconds: 5));
      playback.calls.clear();
      await model.togglePlayback();
      playback.tick(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(playback.calls, ['seek 0', 'play', 'pause', 'seek 5000']);
      model.dispose();
    },
  );

  test('playback stops at the out point unless seeking beyond it', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    model.setStart(const Duration(seconds: 2));
    model.setEnd(const Duration(seconds: 5));
    await pumpEventQueue();

    playback.calls.clear();
    await model.togglePlayback();
    expect(playback.calls, ['seek 2000', 'play']);
    playback.tick(const Duration(seconds: 6));
    await pumpEventQueue();
    expect(playback.calls, ['seek 2000', 'play', 'pause', 'seek 5000']);
    expect(playback.isPlaying, isFalse);

    await model.togglePlayback();
    playback.calls.clear();
    model.seekOnTimeline(const Duration(seconds: 6));
    await pumpEventQueue();
    playback.tick(const Duration(seconds: 8));
    await pumpEventQueue();
    expect(playback.calls, ['seek 6000']);
    expect(playback.isPlaying, isTrue);

    model.seekOnTimeline(const Duration(seconds: 4));
    await pumpEventQueue();
    playback.tick(const Duration(seconds: 6));
    await pumpEventQueue();
    expect(playback.calls, ['seek 6000', 'seek 4000', 'pause', 'seek 5000']);
    expect(playback.isPlaying, isFalse);
  });

  test('changing playback speed preserves position and play state', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    expect(await model.setPlaybackRate(0.25), isNull);
    expect(playback.rate, 1.0);

    await model.loadClip('clip.mp4');
    const position = Duration(seconds: 2);
    playback.tick(position);

    expect(await model.setPlaybackRate(0.5), isNull);
    expect(playback.rate, 0.5);
    expect(playback.position, position);
    expect(playback.isPlaying, isTrue);

    await model.togglePlayback();
    expect(await model.setPlaybackRate(2.0), isNull);
    expect(playback.rate, 2.0);
    expect(playback.position, position);
    expect(playback.isPlaying, isFalse);
  });

  test(
    'frame capture requires a pause and waits for the preview seek',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final playback = _FakePlayback()..captureBytes = bytes;
      final model = _editor(playback);
      expect(await model.capturePausedFrame(), isNull);
      await model.loadClip('clip.mp4');
      expect(await model.capturePausedFrame(), isNull);
      expect(playback.calls, isEmpty);

      await model.togglePlayback();
      final seek = Completer<void>();
      playback.seekGate = seek.future;
      model.seekPrecisely(const Duration(seconds: 2));
      final captured = model.capturePausedFrame();
      await pumpEventQueue();
      expect(playback.calls, ['pause', 'seek 2000']);

      seek.complete();
      expect(await captured, same(bytes));
      expect(playback.calls, ['pause', 'seek 2000', 'capture 2000']);
      expect(playback.isPlaying, isFalse);
    },
  );

  test(
    'frame capture discards a pending result when loading another clip',
    () async {
      final frame = Completer<Uint8List?>();
      final playback = _FakePlayback()..captureGate = frame.future;
      final model = _editor(playback);
      await model.loadClip('clip.mp4');
      await model.togglePlayback();

      final captured = model.capturePausedFrame();
      await pumpEventQueue();
      expect(playback.calls, ['pause', 'capture 0']);

      final loading = model.loadClip('next.mp4');
      frame.complete(Uint8List.fromList([1, 2, 3]));
      expect(await captured, isNull);
      await loading;
      expect(model.state.current.video?.path, 'next.mp4');
    },
  );

  test('an unavailable frame leaves the preview usable', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    await model.togglePlayback();

    await expectLater(model.capturePausedFrame(), throwsStateError);
    expect(model.state.current.previewError, isNull);
    await model.togglePlayback();
    expect(playback.isPlaying, isTrue);
  });

  test('frame capture discards a result after a new seek', () async {
    final frame = Completer<Uint8List?>();
    final playback = _FakePlayback()..captureGate = frame.future;
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    await model.togglePlayback();

    final captured = model.capturePausedFrame();
    await pumpEventQueue();
    model.seekPrecisely(const Duration(seconds: 3));
    await pumpEventQueue();
    expect(playback.calls, ['pause', 'capture 0', 'seek 3000']);

    frame.complete(Uint8List.fromList([1, 2, 3]));
    expect(await captured, isNull);
  });

  test(
    'a speed change between two quick toggles preserves both presses',
    () async {
      final playback = _FakePlayback();
      final model = _editor(playback);
      await model.loadClip('clip.mp4');

      final paused = Completer<void>();
      playback.pauseGate = paused.future;
      final pause = model.togglePlayback();
      await pumpEventQueue();
      final rate = model.setPlaybackRate(2.0);
      final resume = model.togglePlayback();
      await pumpEventQueue();
      paused.complete();
      await Future.wait([pause, rate, resume]);

      expect(playback.calls, ['pause', 'rate 2.0', 'play']);
      expect(playback.rate, 2.0);
      expect(playback.isPlaying, isTrue);
    },
  );

  test(
    'timeline thumbnails publish immutable snapshots as slots fill',
    () async {
      final thumbnails = _ThumbnailLoader();
      final model = _editor(_FakePlayback(), loadThumbnails: thumbnails.load);
      await model.loadClip('clip.mp4');

      final load = thumbnails.loads.single;
      final first = Uint8List.fromList([1]);
      final last = Uint8List.fromList([2]);
      final slots = List<Uint8List?>.filled(8, null)..first = first;
      load.publish(slots);
      final partial = model.state.current.frames;

      expect(partial, [first, null, null, null, null, null, null, null]);
      expect(() => partial[0] = null, throwsUnsupportedError);
      slots.last = last;
      expect(partial.last, isNull);

      load.publish(slots);
      expect(model.state.current.frames.last, same(last));
      expect(partial.last, isNull);
      load.finish();
    },
  );

  test(
    'switching clips cancels thumbnails before the new probe finishes',
    () async {
      final thumbnails = _ThumbnailLoader();
      final probe = Completer<VideoInfo>();
      final model = _editor(
        _FakePlayback(),
        probe: (path) =>
            path == 'first.mp4' ? Future.value(_video(path)) : probe.future,
        loadThumbnails: thumbnails.load,
      );
      await model.loadClip('first.mp4');
      final first = thumbnails.loads.single;
      expect(first.cancellation.isCancelled, isFalse);

      final opening = model.loadClip('second.mp4');
      expect(first.cancellation.isCancelled, isTrue);
      await first.cancellation.whenCancelled;
      expect(probe.isCompleted, isFalse);
      final stale = Uint8List.fromList([1]);
      first.publish(List<Uint8List?>.filled(8, null)..first = stale);
      expect(model.state.current.frames, isNot(contains(stale)));
      first.finish();

      probe.complete(_video('second.mp4'));
      await opening;
      final second = thumbnails.loads.last;
      final current = Uint8List.fromList([2]);
      second.publish(List<Uint8List?>.filled(8, null)..first = current);
      expect(second.path, 'second.mp4');
      expect(second.cancellation.isCancelled, isFalse);
      expect(model.state.current.video?.path, 'second.mp4');
      expect(model.state.current.frames.first, same(current));
      second.finish();
    },
  );

  test('a failed switch resumes thumbnails with the existing slots', () async {
    final thumbnails = _ThumbnailLoader();
    final failure = StateError('Clip cannot be opened');
    final model = _editor(
      _FakePlayback(),
      probe: (path) async => path == 'clip.mp4' ? _video(path) : throw failure,
      loadThumbnails: thumbnails.load,
    );
    await model.loadClip('clip.mp4');
    final first = thumbnails.loads.single;
    final frame = Uint8List.fromList([1]);
    final slots = List<Uint8List?>.filled(8, null)..first = frame;
    first.publish(slots);

    final opening = model.loadClip('unavailable.mp4');
    expect(first.cancellation.isCancelled, isTrue);
    first.finish();
    await opening;
    await pumpEventQueue();

    expect(model.state.current.error, same(failure));
    expect(model.state.current.video?.path, 'clip.mp4');
    expect(model.state.current.frames, slots);
    expect(thumbnails.loads, hasLength(2));
    final resumed = thumbnails.loads.last;
    expect(resumed.path, 'clip.mp4');
    expect(resumed.cancellation.isCancelled, isFalse);
    expect(resumed.previousFrames, slots);
    resumed.finish();
  });

  test(
    'recycling the open clip waits for its playback and thumbnails',
    () async {
      final thumbnails = _ThumbnailLoader();
      final playback = _FakePlayback();
      final model = _editor(playback, loadThumbnails: thumbnails.load);
      await model.loadClip('clip.mp4');
      final frames = thumbnails.loads.single;

      var moved = false;
      final recycle = model.recycleClip('clip.mp4', () async {
        expect(playback.isPlaying, isFalse);
        moved = true;
      });
      await pumpEventQueue();
      expect(frames.cancellation.isCancelled, isTrue);
      expect(moved, isFalse);
      expect(model.state.current.loading, isTrue);
      expect(model.state.current.video?.path, 'clip.mp4');
      expect(
        await model.recycleClip('clip.mp4', () async => fail('Recycled twice')),
        isFalse,
      );

      frames.finish();
      expect(await recycle, isTrue);
      expect(moved, isTrue);
      expect(model.state.current.video, isNull);
      expect(model.state.current.selectedPath, isNull);
      expect(model.state.current.loading, isFalse);
    },
  );

  test(
    'recycling the open clip keeps the editor open for its replacement',
    () async {
      final playback = _FakePlayback();
      final replacement = Completer<VideoInfo>();
      final model = _editor(
        playback,
        probe: (path) async {
          if (path == 'next.mp4') return replacement.future;
          return _video(path);
        },
      );
      await model.loadClip('clip.mp4');
      model.setStart(const Duration(seconds: 3));
      await pumpEventQueue();

      final states = <EditorState>[];
      final subscription = model.state.changes.listen(states.add);
      addTearDown(subscription.cancel);
      final move = Completer<void>();
      final recycle = model.recycleClip(
        'clip.mp4',
        () => move.future,
        replacementPath: 'next.mp4',
      );
      await pumpEventQueue();
      expect(model.state.current.video?.path, 'clip.mp4');
      expect(playback.isPlaying, isFalse);

      move.complete();
      await pumpEventQueue();
      expect(model.state.current.openingPath, 'next.mp4');
      expect(model.state.current.loading, isTrue);
      await model.loadClip('other.mp4');
      expect(
        await model.recycleClip(
          'other.mp4',
          () async => fail('Recycled while opening'),
        ),
        isFalse,
      );
      expect(model.state.current.openingPath, 'next.mp4');

      const duration = Duration(seconds: 20);
      replacement.complete(_video('next.mp4', duration: duration));
      expect(await recycle, isTrue);
      await pumpEventQueue();

      expect(model.state.current.video?.path, 'next.mp4');
      expect(model.state.current.selectedPath, 'next.mp4');
      expect(model.state.current.openingPath, isNull);
      expect(model.state.current.loading, isFalse);
      expect(model.state.current.start, Duration.zero);
      expect(model.state.current.end, duration);
      expect(playback.openedPaths, ['clip.mp4', 'next.mp4']);
      expect(playback.isPlaying, isTrue);
      final editorPaths = states.map(
        (state) => state.openingPath ?? state.video?.path,
      );
      expect(editorPaths, containsAllInOrder(['clip.mp4', 'next.mp4']));
      expect(editorPaths, isNot(contains(null)));
    },
  );

  test(
    'a failed replacement open still reports a successful recycle',
    () async {
      final playback = _FakePlayback();
      final failure = StateError('Replacement cannot be opened');
      final model = _editor(
        playback,
        probe: (path) async =>
            path == 'clip.mp4' ? _video(path) : throw failure,
      );
      await model.loadClip('clip.mp4');

      expect(
        await model.recycleClip(
          'clip.mp4',
          () async {},
          replacementPath: 'next.mp4',
        ),
        isTrue,
      );

      expect(model.state.current.error, same(failure));
      expect(model.state.current.video, isNull);
      expect(model.state.current.selectedPath, isNull);
      expect(model.state.current.openingPath, isNull);
      expect(model.state.current.loading, isFalse);
      expect(playback.openedPaths, ['clip.mp4']);
      expect(playback.isPlaying, isFalse);
    },
  );

  test('a failed recycle restores playback and resumes thumbnails', () async {
    final playback = _FakePlayback();
    final thumbnails = _ThumbnailLoader();
    final model = _editor(playback, loadThumbnails: thumbnails.load);
    await model.loadClip('clip.mp4');
    final frames = thumbnails.loads.single;
    final frame = Uint8List.fromList([1]);
    final slots = List<Uint8List?>.filled(8, null)..first = frame;
    frames.publish(slots);
    const start = Duration(seconds: 2);
    const end = Duration(seconds: 8);
    const position = Duration(seconds: 4);
    model.setStart(start);
    model.setEnd(end);
    await pumpEventQueue();
    playback.tick(position);
    final failure = StateError('File is in use');

    final recycle = expectLater(
      model.recycleClip(
        'clip.mp4',
        () async => throw failure,
        replacementPath: 'next.mp4',
      ),
      throwsA(same(failure)),
    );
    await pumpEventQueue();
    expect(frames.cancellation.isCancelled, isTrue);
    frames.finish();
    await recycle;

    expect(model.state.current.video?.path, 'clip.mp4');
    expect(model.state.current.start, start);
    expect(model.state.current.end, end);
    expect(model.state.current.frames, slots);
    expect(model.state.current.loading, isFalse);
    expect(playback.position, position);
    expect(playback.isPlaying, isFalse);
    expect(playback.openedPaths, ['clip.mp4', 'clip.mp4']);
    expect(thumbnails.loads, hasLength(2));
    expect(thumbnails.loads.last.previousFrames, slots);
  });

  test('recycling another clip leaves the selected preview playing', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('selected.mp4');
    var moved = false;

    expect(
      await model.recycleClip(
        'another.mp4',
        () async => moved = true,
        replacementPath: 'next.mp4',
      ),
      isTrue,
    );

    expect(moved, isTrue);
    expect(model.state.current.video?.path, 'selected.mp4');
    expect(playback.openedPaths, ['selected.mp4']);
    expect(playback.isPlaying, isTrue);
  });
}

EditorViewModel _editor(
  _FakePlayback playback, {
  Duration duration = const Duration(seconds: 10),
  Future<VideoInfo> Function(String path)? probe,
  Future<void> Function(
    VideoInfo video, {
    required ThumbnailCancellation cancellation,
    required List<Uint8List?> previousFrames,
    required void Function(List<Uint8List?>) onFrames,
  })?
  loadThumbnails,
}) {
  final model = EditorViewModel(
    playback: playback,
    probe: probe ?? (path) async => _video(path, duration: duration),
    loadThumbnails:
        loadThumbnails ??
        (
          _, {
          required cancellation,
          required previousFrames,
          required onFrames,
        }) async {},
  );
  addTearDown(() async {
    model.dispose();
    await playback.close();
  });
  return model;
}

VideoInfo _video(
  String path, {
  Duration duration = const Duration(seconds: 10),
}) => VideoInfo(path: path, duration: duration, hasAudio: false);

final class _ThumbnailLoader {
  _ThumbnailLoader() {
    addTearDown(() {
      for (final load in loads) {
        load.finish();
      }
    });
  }

  final loads = <_ThumbnailLoad>[];

  Future<void> load(
    VideoInfo video, {
    required ThumbnailCancellation cancellation,
    required List<Uint8List?> previousFrames,
    required void Function(List<Uint8List?>) onFrames,
  }) {
    final load = _ThumbnailLoad(
      video.path,
      cancellation,
      previousFrames,
      onFrames,
    );
    loads.add(load);
    return load.finished.future;
  }
}

final class _ThumbnailLoad {
  _ThumbnailLoad(
    this.path,
    this.cancellation,
    this.previousFrames,
    this.publish,
  );

  final String path;
  final ThumbnailCancellation cancellation;
  final List<Uint8List?> previousFrames;
  final void Function(List<Uint8List?>) publish;
  final finished = Completer<void>();

  void finish() {
    if (!finished.isCompleted) finished.complete();
  }
}

final class _FakePlayback implements EditorPlayback {
  final calls = <String>[];
  final openedPaths = <String>[];
  final _positions = StreamController<Duration>.broadcast();
  final errorsController = StreamController<String>.broadcast();
  Future<void>? pauseGate;
  Future<void>? seekGate;
  Future<Uint8List?>? captureGate;
  Uint8List? captureBytes;
  Object? openError;
  double rate = 1;

  @override
  Duration position = Duration.zero;

  @override
  Stream<Duration> get positions => _positions.stream;

  @override
  Stream<String> get errors => errorsController.stream;

  @override
  bool isPlaying = false;

  @override
  double volume = 100;

  @override
  Future<Uint8List?> captureFrame() async {
    calls.add('capture ${position.inMilliseconds}');
    final gate = captureGate;
    return gate == null ? captureBytes : await gate;
  }

  @override
  Future<void> open(String path) async {
    openedPaths.add(path);
    if (openError case final error?) throw error;
    position = Duration.zero;
    isPlaying = true;
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    final gate = pauseGate;
    pauseGate = null;
    if (gate != null) await gate;
    isPlaying = false;
  }

  @override
  Future<void> play() async {
    calls.add('play');
    isPlaying = true;
  }

  @override
  Future<void> seek(Duration target) async {
    calls.add('seek ${target.inMilliseconds}');
    final gate = seekGate;
    seekGate = null;
    await gate;
    position = target;
  }

  @override
  Future<void> setRate(double value) async {
    calls.add('rate $value');
    rate = value;
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
  }

  @override
  Future<void> stop() async {
    position = Duration.zero;
    isPlaying = false;
  }

  void tick(Duration value) {
    position = value;
    _positions.add(value);
  }

  Future<void> close() async {
    await _positions.close();
    await errorsController.close();
  }
}
