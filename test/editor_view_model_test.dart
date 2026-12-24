import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/editor_view_model.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/media/source_waveform.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'source_frame.dart';

void main() {
  group('Original audio waveform', () {
    late EditorViewModel model;
    late List<_WaveformRead> reads;
    late int modified;
    final peaks = SourceWaveform(
      duration: const Duration(seconds: 10),
      peaks: [0, 1],
    );
    setUp(() {
      reads = [];
      modified = 1;
      model = _editor(
        _FakePlayback(),
        probe: (path) async => VideoInfo(
          path: path,
          duration: peaks.duration,
          hasAudio: path != 'silent.mp4',
        ),
        openProject: (video) async => video == null
            ? null
            : PreviewProject(
                sourceKey: (
                  pathKey: video.path,
                  sizeBytes: 10,
                  modifiedAtUs: modified,
                ),
                selection: TimeMap(
                  start: Duration.zero,
                  end: video.duration,
                  layers: const [],
                  sourceFrame: video.sourceFrame,
                ),
                layers: const [],
              ),
        readWaveform: (video) {
          final read = _WaveformRead();
          reads.add(read);
          return read;
        },
      );
    });

    test(
      'loads once per source and ignores late peaks after a switch',
      () async {
        await model.loadClip('first.mp4');
        expect(model.state.current.loading, isFalse);
        expect(model.state.current.waveform, isNull);
        await model.loadClip('second.mp4');
        expect(reads.first.cancelled, isTrue);
        reads.first.done.complete(peaks);
        await pumpEventQueue();
        expect(model.state.current.waveform, isNull);
        reads.last.done.complete(peaks);
        await pumpEventQueue();
        model.setStart(const Duration(seconds: 2));
        model.setThumbnailCount(8);
        expect(model.state.current.waveform, same(peaks));
        await model.loadClip('silent.mp4');
        expect(model.state.current.waveform, isNull);
        expect(reads, hasLength(2));
      },
    );

    test(
      'reuses the four most recent scans until the recording changes',
      () async {
        for (var i = 1; i <= 4; i++) {
          await model.loadClip('$i.mp4');
          reads.last.done.complete(peaks);
          await pumpEventQueue();
        }
        await model.returnToGallery();
        await model.loadClip('1.mp4');
        expect(model.state.current.waveform, same(peaks));
        expect(reads, hasLength(4));
        await model.loadClip('5.mp4');
        reads.last.done.complete(peaks);
        await pumpEventQueue();
        await model.loadClip('2.mp4');
        expect(model.state.current.waveform, isNull);
        reads.last.done.complete(peaks);
        await pumpEventQueue();
        modified++;
        await model.loadClip('2.mp4');
        expect(model.state.current.waveform, isNull);
        expect(reads, hasLength(7));
        reads.last.done.complete(null);
        await pumpEventQueue();
      },
    );

    test('recycling waits for the reader and restarts it on failure', () async {
      await model.loadClip('first.mp4');
      var recycled = false;
      final moving = model.recycleClip('first.mp4', () async {
        recycled = true;
        throw StateError('Could not move recording');
      });
      await pumpEventQueue();
      expect(reads.single.cancelled, isTrue);
      expect(recycled, isFalse);
      reads.single.done.complete(null);
      await expectLater(moving, throwsStateError);
      expect(recycled, isTrue);
      expect(reads, hasLength(2));
      reads.last.done.complete(peaks);
      await pumpEventQueue();
      expect(model.state.current.waveform, same(peaks));
    });

    test('gallery navigation and disposal release pending readers', () async {
      await model.loadClip('first.mp4');
      await model.returnToGallery();
      expect(reads.single.cancelled, isTrue);
      reads.single.done.complete(peaks);
      await pumpEventQueue();
      expect(model.state.current.waveform, isNull);
      await model.loadClip('second.mp4');
      model.dispose();
      expect(reads.last.cancelled, isTrue);
      reads.last.done.complete(peaks);
      await pumpEventQueue();
    });
  });

  test(
    'opening waits for saved edits before revealing or playing the clip',
    () async {
      final playback = _FakePlayback();
      final saved = Completer<PreviewProject>();
      final model = _editor(playback, openProject: (_) => saved.future);
      final ready = <EditorState>[];
      final subscription = model.state.changes
          .where((state) => !state.loading)
          .listen(ready.add);
      addTearDown(subscription.cancel);

      final opening = model.loadClip('clip.mp4');
      await pumpEventQueue();
      expect(model.state.current.openingPath, 'clip.mp4');
      expect(model.state.current.loading, isTrue);
      expect(playback.openedPaths, isEmpty);

      const start = Duration(seconds: 2);
      const end = Duration(seconds: 7);
      saved.complete(
        PreviewProject(
          selection: TimeMap(
            start: start,
            end: end,
            layers: const [],
            sourceFrame: testSourceFrame,
          ),
          layers: const [],
        ),
      );
      await opening;
      await pumpEventQueue();
      expect(ready.first.openingPath, isNull);
      expect(ready.first.start, start);
      expect(ready.first.end, end);
      expect(playback.position, start);
      expect(playback.isPlaying, isTrue);
      playback.tick(end);
      await pumpEventQueue();
      expect(playback.isPlaying, isFalse);
    },
  );

  test(
    'returning to the gallery stops playback while edits are saving',
    () async {
      final playback = _FakePlayback();
      final saving = Completer<PreviewProject?>();
      final model = _editor(
        playback,
        openProject: (video) async => video == null ? saving.future : null,
      );
      await model.loadClip('clip.mp4');
      expect(playback.isPlaying, isTrue);
      final closing = model.returnToGallery();
      await pumpEventQueue();
      expect(playback.isPlaying, isFalse);
      saving.complete(null);
      expect(await closing, isNull);
    },
  );

  test('every way out of the open clip asks first', () async {
    final playback = _FakePlayback();
    final opened = <String?>[];
    var asked = 0;
    var leave = false;
    final model = _editor(
      playback,
      openProject: (video) async {
        opened.add(video?.path);
        return null;
      },
      confirmLeave: () async {
        asked++;
        return leave;
      },
    );
    // Nothing is open yet, so nothing is asked.
    await model.loadClip('clip.mp4');
    expect(asked, 0);
    expect(opened, ['clip.mp4']);

    // Cancelled, the clip stays open: opening another clip, going back to
    // the gallery or moving the open clip to the Recycle Bin.
    await model.loadClip('other.mp4');
    expect(await model.returnToGallery(), isNull);
    var recycled = false;
    expect(
      await model.recycleClip(
        'clip.mp4',
        () async => recycled = true,
        replacementPath: 'other.mp4',
      ),
      isFalse,
    );
    expect(asked, 3);
    expect(recycled, isFalse);
    expect(opened, ['clip.mp4']);
    expect(model.state.current.video?.path, 'clip.mp4');
    expect(model.state.current.loading, isFalse);

    // Another clip goes to the Recycle Bin without a question.
    expect(await model.recycleClip('third.mp4', () async {}), isTrue);
    expect(asked, 3);
    expect(model.state.current.video?.path, 'clip.mp4');

    leave = true;
    await model.loadClip('other.mp4');
    expect(asked, 4);
    expect(model.state.current.video?.path, 'other.mp4');
    expect(await model.returnToGallery(), isNull);
    expect(asked, 5);
    expect(model.state.current.video, isNull);
    expect(opened, ['clip.mp4', 'other.mp4', null]);
  });

  test(
    'restoring a saved range updates both endpoints and ignores stale clips',
    () async {
      final playback = _FakePlayback();
      final model = _editor(playback);
      await model.loadClip('clip.mp4');
      final source = model.state.current.video!;
      model.setStart(const Duration(seconds: 8));
      model.restoreRange(
        source,
        const Duration(seconds: 1),
        const Duration(seconds: 3),
      );
      await Future<void>.delayed(Duration.zero);
      expect(model.state.current.start, const Duration(seconds: 1));
      expect(model.state.current.end, const Duration(seconds: 3));
      expect(playback.position, const Duration(seconds: 1));
      await model.loadClip('second.mp4');
      model.restoreRange(
        source,
        const Duration(seconds: 2),
        const Duration(seconds: 4),
      );
      expect(model.state.current.start, Duration.zero);
      expect(model.state.current.end, const Duration(seconds: 10));
    },
  );

  test('a fatal video decoder error disables preview for this clip', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    expect(model.state.current.previewError, isNull);
    playback.errorsController.add('Video decoder failed');
    await Future<void>.delayed(Duration.zero);
    expect(model.state.current.previewError, 'Video decoder failed');
  });

  test(
    'retry opens the failed preview paused without replacing the project',
    () async {
      final playback = _FakePlayback()..openError = StateError('No decoder');
      final model = _editor(playback);
      await model.loadClip('clip.mp4');
      model.setThumbnailCount(4);
      model.setStart(const Duration(seconds: 2));
      model.setEnd(const Duration(seconds: 7));
      const position = Duration(seconds: 5, microseconds: 321);
      model.seekPrecisely(position);
      await pumpEventQueue();
      final before = model.state.current;
      playback.openError = null;
      await model.retryPreview();
      final after = model.state.current;
      expect(after.previewError, isNull);
      expect(after.video, same(before.video));
      expect(after.frames, same(before.frames));
      expect(after.start, before.start);
      expect(after.end, before.end);
      expect(after.precisePosition, position);
      expect(playback.position, position);
      expect(playback.isPlaying, isFalse);
      await model.retryPreview();
      expect(playback.openedPaths, ['clip.mp4', 'clip.mp4']);
    },
  );

  test(
    'a stale retry cannot replace the new clip or report its old error',
    () async {
      final playback = _FakePlayback();
      final model = _editor(playback);
      await model.loadClip('first.mp4');
      playback.tick(const Duration(seconds: 3));
      playback.errorsController.add('Driver lost');
      await pumpEventQueue();
      final gate = Completer<void>();
      playback.retryGate = gate.future;
      final retry = model.retryPreview();
      await pumpEventQueue();
      expect(playback.position, const Duration(seconds: 3));
      await model.retryPreview();
      expect(playback.openedPaths, ['first.mp4', 'first.mp4']);
      await model.loadClip('second.mp4');
      gate.completeError(StateError('Stale retry'));
      await retry;
      expect(model.state.current.video!.path, 'second.mp4');
      expect(model.state.current.previewError, isNull);
      expect(playback.isPlaying, isTrue);
      expect(playback.position, Duration.zero);
    },
  );

  test('retry keeps a new error and honors edits made while opening', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('first.mp4');
    playback.errorsController.add('Driver lost');
    await pumpEventQueue();
    final failed = Completer<void>();
    playback.retryGate = failed.future;
    final retry = model.retryPreview();
    await pumpEventQueue();
    playback.errorsController.add('Unreadable source');
    await pumpEventQueue();
    failed.complete();
    await retry;
    expect(model.state.current.previewError, 'Unreadable source');
    final recovered = Completer<void>();
    playback.retryGate = recovered.future;
    final next = model.retryPreview();
    await pumpEventQueue();
    model.setStart(const Duration(seconds: 4));
    recovered.complete();
    await next;
    await pumpEventQueue();
    expect(model.state.current.previewError, isNull);
    expect(playback.position, const Duration(seconds: 4));
    expect(playback.isPlaying, isFalse);
  });

  test('a retry that resumes the edited clip never seeks it to a time in '
      'the recording', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    playback.errorsController.add('Driver lost');
    await pumpEventQueue();
    final reopened = Completer<void>();
    playback.retryGate = reopened.future;
    final retry = model.retryPreview();
    await pumpEventQueue();
    // A trim change during the retry asks for a time in the recording.
    model.setStart(const Duration(seconds: 4));
    playback.edited = true;
    playback.calls.clear();
    reopened.complete();
    await retry;
    await pumpEventQueue();
    expect(model.state.current.previewError, isNull);
    expect(playback.calls.where((call) => call.startsWith('seek')), isEmpty);
    expect(model.state.current.precisePosition, isNull);
  });

  test(
    'a failed reopen cannot reset the next retry to the beginning',
    () async {
      final playback = _FakePlayback();
      final model = _editor(playback);
      await model.loadClip('clip.mp4');
      playback.tick(const Duration(seconds: 6));
      playback.errorsController.add('Driver lost');
      await pumpEventQueue();
      final failed = Completer<void>();
      playback.retryGate = failed.future;
      final retry = model.retryPreview();
      await pumpEventQueue();
      playback.position = Duration.zero;
      failed.completeError(StateError('Could not open decoder'));
      await retry;
      expect(model.state.current.previewError, isStateError);
      playback.retryGate = null;
      await model.retryPreview();
      expect(playback.position, const Duration(seconds: 6));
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

  test('entering edited playback cancels pending source seeks and their playback requests', () async {
    final playback = _FakePlayback();
    final model = _editor(playback);
    await model.loadClip('clip.mp4');
    playback.calls.clear();
    final seek = Completer<void>();
    playback.seekGate = seek.future;
    model.seekPrecisely(const Duration(seconds: 2));
    await pumpEventQueue();
    model.previewFrom(const Duration(seconds: 7));
    model.enterEditedPreview();
    seek.complete();
    await pumpEventQueue();
    expect(playback.calls, ['pause', 'seek 2000']);
    expect(model.state.current.precisePosition, isNull);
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

  test('export cover follows the first frame of the edited selection', () {
    const from = Duration(seconds: 2), to = Duration(seconds: 8);
    final map = TimeMap(
      start: from,
      end: to,
      layers: [
        Caption(
          id: 1,
          text: 'Reverse',
          start: from,
          end: to,
          timing: TimeEdit.defaults(TimeKind.reverse),
        ),
      ],
      sourceFrame: testSourceFrame,
    );
    final frames = [
      for (var i = 0; i < 4; i++) Uint8List.fromList([i]),
    ];
    final state = EditorState(
      video: _video('clip.mp4'),
      frames: frames,
      frameWindow: const (start: Duration.zero, end: Duration(seconds: 10)),
      framePositions: const [
        Duration(seconds: 1),
        Duration(seconds: 7),
        Duration(seconds: 3),
        Duration(seconds: 9),
      ],
    );
    expect(state.exportFrames(map), [frames[1]]);
  });

  test(
    'same-size time edits refresh the strip and reject stale source frames',
    () async {
      final thumbnails = _ThumbnailReader();
      final model = _editor(_FakePlayback(), thumbnails: thumbnails);
      await model.loadClip('clip.mp4');
      const start = Duration.zero, end = Duration(seconds: 10);
      const window = (start: start, end: end);
      model.setThumbnailCount(2, window);
      final stale = thumbnails.reads.single;
      const held = Duration(seconds: 8);
      model.setEditedThumbnails([held, held], window);
      expect(stale.cancellation.isCancelled, isTrue);
      await stale.complete(Uint8List.fromList([3]));
      expect(model.state.current.frames, [null, null]);
      expect(thumbnails.reads.last.position, held);
      final frame = Uint8List.fromList([8]);
      await thumbnails.reads.last.complete(frame);
      expect(model.state.current.frames, [frame, frame]);
      expect(model.state.current.framePositions, [held, held]);
      model.setEditedThumbnails([held, held], window);
      expect(thumbnails.reads, hasLength(2));
      model.setThumbnailCount(2, window);
      expect(model.state.current.framePositions, isNull);
      expect(model.state.current.frames, [null, frame]);
    },
  );
  test(
    'timeline thumbnails publish immutable snapshots as slots fill',
    () async {
      final thumbnails = _ThumbnailReader();
      final model = _editor(_FakePlayback(), thumbnails: thumbnails);
      await model.loadClip('clip.mp4');
      expect(thumbnails.reads, isEmpty);
      model.setThumbnailCount(8);

      final first = Uint8List.fromList([1]);
      final third = Uint8List.fromList([3]);
      await thumbnails.reads.single.complete(first);
      final partial = model.state.current.frames;

      expect(partial, [first, null, null, null, null, null, null, null]);
      expect(() => partial[0] = null, throwsUnsupportedError);
      await thumbnails.reads.last.complete(null);
      await thumbnails.reads.last.complete(third);
      expect(model.state.current.frames.take(3), [first, null, third]);
      expect(partial.skip(1), everyElement(isNull));
    },
  );

  test(
    'zoom changes thumbnail timestamps without changing the slot count',
    () async {
      final thumbnails = _ThumbnailReader();
      final model = _editor(_FakePlayback(), thumbnails: thumbnails);
      await model.loadClip('clip.mp4');
      model.setThumbnailCount(8);
      final old = thumbnails.reads.single;
      const focus = (start: Duration(seconds: 3), end: Duration(seconds: 5));
      model.setThumbnailCount(8, focus);
      expect(old.cancellation.isCancelled, isTrue);
      expect(
        thumbnails.reads.last.position,
        const Duration(milliseconds: 3125),
      );
      expect(model.state.current.frameWindow, focus);
      await old.complete(Uint8List.fromList([1]));
      expect(model.state.current.frames.whereType<Uint8List>(), isEmpty);
      await thumbnails.reads.last.complete(Uint8List.fromList([2]));
      expect(model.state.current.frames.first, [2]);
      model.setThumbnailCount(8);
      expect(model.state.current.frameWindow, (
        start: Duration.zero,
        end: const Duration(seconds: 10),
      ));
      expect(model.state.current.frames.first, isNull);
    },
  );

  test(
    'resizing reuses cached thumbnails and ignores obsolete reads',
    () async {
      final thumbnails = _ThumbnailReader();
      final model = _editor(_FakePlayback(), thumbnails: thumbnails);
      await model.loadClip('clip.mp4');
      model.setThumbnailCount(8);
      final first = Uint8List.fromList([1]);
      await thumbnails.reads.single.complete(first);
      final pending = thumbnails.reads.last;

      model.setThumbnailCount(8);
      expect(thumbnails.reads, hasLength(2));
      expect(pending.cancellation.isCancelled, isFalse);

      model.setThumbnailCount(16);
      expect(pending.cancellation.isCancelled, isTrue);
      final stale = Uint8List.fromList([2]);
      await pending.complete(stale);
      expect(model.state.current.frames.whereType<Uint8List>(), [first]);
      expect(thumbnails.reads, hasLength(3));
      final next = thumbnails.reads.last;
      expect(next.cancellation.isCancelled, isFalse);
      expect(next.position, isNot(thumbnails.reads.first.position));
      final current = Uint8List.fromList([3]);
      await next.complete(current);
      final frames = model.state.current.frames;
      expect(frames, hasLength(16));
      expect(frames.take(2), [current, first]);
      expect(frames, isNot(contains(stale)));
    },
  );

  test(
    'switching clips cancels thumbnails before the new probe finishes',
    () async {
      final thumbnails = _ThumbnailReader();
      final probe = Completer<VideoInfo>();
      final model = _editor(
        _FakePlayback(),
        probe: (path) =>
            path == 'first.mp4' ? Future.value(_video(path)) : probe.future,
        thumbnails: thumbnails,
      );
      await model.loadClip('first.mp4');
      model.setThumbnailCount(8);
      final first = thumbnails.reads.single;
      expect(first.cancellation.isCancelled, isFalse);

      final opening = model.loadClip('second.mp4');
      expect(first.cancellation.isCancelled, isTrue);
      await first.cancellation.whenCancelled;
      expect(probe.isCompleted, isFalse);
      final stale = Uint8List.fromList([1]);
      await first.complete(stale);
      expect(model.state.current.frames, isNot(contains(stale)));

      probe.complete(_video('second.mp4'));
      await opening;
      expect(thumbnails.reads, hasLength(1));
      model.setThumbnailCount(8);
      final second = thumbnails.reads.last;
      final current = Uint8List.fromList([2]);
      await second.complete(current);
      expect(second.path, 'second.mp4');
      expect(second.cancellation.isCancelled, isFalse);
      expect(model.state.current.video?.path, 'second.mp4');
      expect(model.state.current.frames.first, same(current));
    },
  );

  test('a failed switch resumes thumbnails with the existing slots', () async {
    final thumbnails = _ThumbnailReader();
    final failure = StateError('Clip cannot be opened');
    final model = _editor(
      _FakePlayback(),
      probe: (path) async => path == 'clip.mp4' ? _video(path) : throw failure,
      thumbnails: thumbnails,
    );
    await model.loadClip('clip.mp4');
    model.setThumbnailCount(8);
    final frame = Uint8List.fromList([1]);
    await thumbnails.reads.single.complete(frame);
    final pending = thumbnails.reads.last;

    final opening = model.loadClip('unavailable.mp4');
    expect(pending.cancellation.isCancelled, isTrue);
    await pending.complete(null);
    await opening;

    expect(model.state.current.error, same(failure));
    expect(model.state.current.video?.path, 'clip.mp4');
    expect(model.state.current.frames.first, same(frame));
    expect(thumbnails.reads, hasLength(3));
    final resumed = thumbnails.reads.last;
    expect(resumed.path, 'clip.mp4');
    expect(resumed.cancellation.isCancelled, isFalse);
    expect(resumed.position, pending.position);
    final second = Uint8List.fromList([2]);
    await resumed.complete(second);
    expect(model.state.current.frames.take(2), [frame, second]);
  });

  test(
    'recycling waits for a cancelled thumbnail batch to close its decoder',
    () async {
      final playback = _FakePlayback();
      final opened = Completer<void>();
      final closing = Completer<void>();
      final release = Completer<void>();
      final fallback = <Duration>[];
      final model = EditorViewModel(
        playback: playback,
        probe: (path) async => _video(path),
        readThumbnailBatch: (video, positions, cancellation) async* {
          yield Uint8List.fromList([1]);
          opened.complete();
          await cancellation.whenCancelled;
          closing.complete();
          await release.future;
        },
        readThumbnail: (_, position, _) async {
          fallback.add(position);
          return null;
        },
      );
      addTearDown(() async {
        model.dispose();
        await playback.close();
      });
      await model.loadClip('clip.mp4');
      model.setThumbnailCount(16);
      await opened.future;
      expect(model.state.current.frames.first, [1]);

      var moved = false;
      final move = model.recycleClip('clip.mp4', () async => moved = true);
      await closing.future;
      await pumpEventQueue();
      expect(moved, isFalse);
      release.complete();
      expect(await move, isTrue);
      expect(moved, isTrue);
      expect(fallback, isEmpty);
    },
  );

  test(
    'recycling the open clip waits for its playback and thumbnails',
    () async {
      final thumbnails = _ThumbnailReader();
      final playback = _FakePlayback();
      final model = _editor(playback, thumbnails: thumbnails);
      await model.loadClip('clip.mp4');
      model.setThumbnailCount(8);
      final pending = thumbnails.reads.single;

      var moved = false;
      final recycle = model.recycleClip('clip.mp4', () async {
        expect(playback.isPlaying, isFalse);
        moved = true;
      });
      await pumpEventQueue();
      expect(pending.cancellation.isCancelled, isTrue);
      expect(moved, isFalse);
      expect(model.state.current.loading, isTrue);
      expect(model.state.current.video?.path, 'clip.mp4');
      expect(
        await model.recycleClip('clip.mp4', () async => fail('Recycled twice')),
        isFalse,
      );

      await pending.complete(null);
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
    final thumbnails = _ThumbnailReader();
    final model = _editor(playback, thumbnails: thumbnails);
    await model.loadClip('clip.mp4');
    model.setThumbnailCount(8);
    final frame = Uint8List.fromList([1]);
    await thumbnails.reads.single.complete(frame);
    final pending = thumbnails.reads.last;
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
    expect(pending.cancellation.isCancelled, isTrue);
    await pending.complete(null);
    await recycle;

    expect(model.state.current.video?.path, 'clip.mp4');
    expect(model.state.current.start, start);
    expect(model.state.current.end, end);
    expect(model.state.current.frames.first, same(frame));
    expect(model.state.current.loading, isFalse);
    expect(playback.position, position);
    expect(playback.isPlaying, isFalse);
    expect(playback.openedPaths, ['clip.mp4', 'clip.mp4']);
    expect(thumbnails.reads, hasLength(3));
    expect(thumbnails.reads.last.position, pending.position);
    expect(thumbnails.reads.last.cancellation.isCancelled, isFalse);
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
  Future<PreviewProject?> Function(VideoInfo? video)? openProject,
  _ThumbnailReader? thumbnails,
  SourceWaveformTask Function(VideoInfo)? readWaveform,
  Future<bool> Function()? confirmLeave,
}) {
  final model = EditorViewModel(
    playback: playback,
    openProject: openProject,
    probe: probe ?? (path) async => _video(path, duration: duration),
    readThumbnail: thumbnails?.read ?? (_, _, _) async => null,
    readWaveform: readWaveform,
    confirmLeave: confirmLeave,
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

final class _WaveformRead implements SourceWaveformTask {
  final done = Completer<SourceWaveform?>();
  bool cancelled = false;

  @override
  Future<SourceWaveform?> get result => done.future;

  @override
  void cancel() => cancelled = true;
}

final class _ThumbnailReader {
  _ThumbnailReader() {
    addTearDown(() {
      for (final read in reads) {
        if (!read.result.isCompleted) read.result.complete(null);
      }
    });
  }

  final reads = <_ThumbnailRead>[];

  Future<Uint8List?> read(
    VideoInfo video,
    Duration position,
    ThumbnailCancellation cancellation,
  ) {
    final read = _ThumbnailRead(video.path, position, cancellation);
    reads.add(read);
    return read.result.future;
  }
}

final class _ThumbnailRead {
  _ThumbnailRead(this.path, this.position, this.cancellation);

  final String path;
  final Duration position;
  final ThumbnailCancellation cancellation;
  final result = Completer<Uint8List?>();

  Future<void> complete(Uint8List? frame) {
    result.complete(frame);
    return pumpEventQueue();
  }
}

final class _FakePlayback implements EditorPlayback {
  final calls = <String>[];
  final openedPaths = <String>[];
  final _positions = StreamController<Duration>.broadcast();
  final errorsController = StreamController<String>.broadcast();
  Future<void>? pauseGate;
  Future<void>? seekGate;
  Future<void>? retryGate;
  Future<Uint8List?>? captureGate;
  Uint8List? captureBytes;
  Object? openError;
  double rate = 1;

  Duration position = Duration.zero;

  @override
  bool edited = false;

  @override
  Duration get sourcePosition => position;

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
  Future<void> openVideo(
    VideoInfo video, {
    PreviewProject? project,
    Duration? retryAt,
  }) async {
    openedPaths.add(video.path);
    if (openError case final error?) throw error;
    position = retryAt ?? project?.selection.start ?? Duration.zero;
    isPlaying = retryAt == null;
    if (retryAt != null) await retryGate;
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
