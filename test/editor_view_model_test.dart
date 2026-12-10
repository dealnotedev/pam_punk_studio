import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/editor_view_model.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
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

  test('thumbnails arriving from a previous clip are ignored', () async {
    final firstFrames = Completer<List<Uint8List?>>();
    final secondFrames = Completer<List<Uint8List?>>();
    final cancellationChecks = <String, bool Function()>{};
    final model = _editor(
      _FakePlayback(),
      loadThumbnails: (video, {required isCancelled}) {
        cancellationChecks[video.path] = isCancelled;
        return video.path == 'first.mp4'
            ? firstFrames.future
            : secondFrames.future;
      },
    );
    await model.loadClip('first.mp4');
    expect(cancellationChecks['first.mp4']!(), isFalse);
    await model.loadClip('second.mp4');
    expect(cancellationChecks['first.mp4']!(), isTrue);
    expect(cancellationChecks['second.mp4']!(), isFalse);

    final currentFrame = Uint8List.fromList([2]);
    secondFrames.complete([currentFrame]);
    await pumpEventQueue();
    firstFrames.complete([
      Uint8List.fromList([1]),
    ]);
    await pumpEventQueue();

    expect(model.state.current.video?.path, 'second.mp4');
    expect(model.state.current.frames.single, same(currentFrame));
  });

  test(
    'recycling the open clip waits for its playback and thumbnails',
    () async {
      final pendingFrames = Completer<List<Uint8List?>>();
      late bool Function() cancelled;
      final playback = _FakePlayback();
      final model = _editor(
        playback,
        loadThumbnails: (_, {required isCancelled}) {
          cancelled = isCancelled;
          return pendingFrames.future;
        },
      );
      await model.loadClip('clip.mp4');

      var moved = false;
      final recycle = model.recycleClip('clip.mp4', () async {
        expect(playback.isPlaying, isFalse);
        moved = true;
      });
      await pumpEventQueue();
      expect(cancelled(), isTrue);
      expect(moved, isFalse);
      expect(model.state.current.loading, isTrue);
      expect(model.state.current.video?.path, 'clip.mp4');
      expect(
        await model.recycleClip('clip.mp4', () async => fail('Recycled twice')),
        isFalse,
      );

      pendingFrames.complete([]);
      expect(await recycle, isTrue);
      expect(moved, isTrue);
      expect(model.state.current.video, isNull);
      expect(model.state.current.selectedPath, isNull);
      expect(model.state.current.loading, isFalse);
    },
  );

  test('a failed recycle preserves the open clip and its trim', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    const start = Duration(seconds: 2);
    const end = Duration(seconds: 8);
    const position = Duration(seconds: 4);
    model.setStart(start);
    model.setEnd(end);
    await pumpEventQueue();
    playback.tick(position);
    final failure = StateError('File is in use');

    await expectLater(
      model.recycleClip('clip.mp4', () async => throw failure),
      throwsA(same(failure)),
    );

    expect(model.state.current.video?.path, 'clip.mp4');
    expect(model.state.current.start, start);
    expect(model.state.current.end, end);
    expect(model.state.current.loading, isFalse);
    expect(playback.position, position);
    expect(playback.isPlaying, isFalse);
  });

  test('recycling another clip leaves the selected preview playing', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('selected.mp4');
    var moved = false;

    expect(
      await model.recycleClip('another.mp4', () async => moved = true),
      isTrue,
    );

    expect(moved, isTrue);
    expect(model.state.current.video?.path, 'selected.mp4');
    expect(playback.isPlaying, isTrue);
  });
}

EditorViewModel _editor(
  _FakePlayback playback, {
  Duration duration = const Duration(seconds: 10),
  Future<List<Uint8List?>> Function(
    VideoInfo video, {
    required bool Function() isCancelled,
  })?
  loadThumbnails,
}) {
  final model = EditorViewModel(
    playback: playback,
    probe: (path) async =>
        VideoInfo(path: path, duration: duration, hasAudio: false),
    loadThumbnails: loadThumbnails ?? (_, {required isCancelled}) async => [],
  );
  addTearDown(() async {
    model.dispose();
    await playback.close();
  });
  return model;
}

final class _FakePlayback implements EditorPlayback {
  final calls = <String>[];
  final _positions = StreamController<Duration>.broadcast();
  Future<void>? pauseGate;
  Future<void>? seekGate;
  double rate = 1;

  @override
  Duration position = Duration.zero;

  @override
  Stream<Duration> get positions => _positions.stream;

  @override
  Stream<String> get errors => const Stream.empty();

  @override
  bool isPlaying = false;

  @override
  double volume = 100;

  @override
  Future<void> open(String path) async {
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

  Future<void> close() => _positions.close();
}
