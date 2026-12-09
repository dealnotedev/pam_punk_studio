import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/gallery/gallery_hover_playback.dart';

void main() {
  testWidgets('a quick hover does not create a player', (tester) async {
    var sessions = 0;
    final preview = GalleryHoverPlayback.withSession(() {
      sessions++;
      return _FakeHoverSession();
    });

    preview.enter('quick.mp4');
    await tester.pump(const Duration(milliseconds: 60));
    preview.leave('quick.mp4');
    await tester.pump(const Duration(milliseconds: 300));

    expect(sessions, 0);
    expect(preview.visiblePath.value, isNull);
    preview.dispose();
    await tester.pump();
  });

  testWidgets('moving to another clip supersedes an in-flight open', (
    tester,
  ) async {
    final session = _FakeHoverSession();
    final firstOpen = Completer<void>();
    session.openGate = firstOpen;
    var sessions = 0;
    final preview = GalleryHoverPlayback.withSession(() {
      sessions++;
      return session;
    });

    preview.enter('first.mp4');
    await tester.pump(const Duration(milliseconds: 250));
    expect(session.calls, ['open first.mp4']);

    preview.enter('second.mp4');
    await tester.pump(const Duration(milliseconds: 250));
    expect(session.calls, ['open first.mp4']);
    firstOpen.complete();
    await tester.pump();

    expect(session.calls, [
      'open first.mp4',
      'stop',
      'open second.mp4',
      'play',
    ]);
    expect(sessions, 1);
    expect(preview.visiblePath.value, isNull);
    session.positions.add(const Duration(milliseconds: 16));
    await tester.pump();
    expect(preview.visiblePath.value, 'second.mp4');

    preview.leave('first.mp4');
    expect(preview.visiblePath.value, 'second.mp4');
    preview.leave('second.mp4');
    expect(preview.visiblePath.value, isNull);
    await tester.pump();
    expect(session.calls.last, 'stop');

    preview.dispose();
    await tester.pump();
    expect(session.calls.last, 'dispose');
  });

  testWidgets('a frame that arrives after leaving cannot replace the cover', (
    tester,
  ) async {
    final session = _FakeHoverSession();
    final firstFrame = Completer<void>();
    session.frame = firstFrame.future;
    final preview = GalleryHoverPlayback.withSession(() => session);
    preview.enter('video.mp4');
    await tester.pump(const Duration(milliseconds: 250));
    session.positions.add(const Duration(milliseconds: 16));
    await tester.pump();
    expect(preview.visiblePath.value, isNull);

    preview.leave('video.mp4');
    firstFrame.complete();
    await tester.pump();
    expect(preview.visiblePath.value, isNull);
    expect(session.calls.last, 'stop');

    preview.dispose();
    await tester.pump();
  });

  testWidgets(
    'recycling waits for the pending preview and releases the player',
    (tester) async {
      final opening = Completer<void>();
      final disposing = Completer<void>();
      final session = _FakeHoverSession()
        ..openGate = opening
        ..disposeGate = disposing;
      final preview = GalleryHoverPlayback.withSession(() => session);
      preview.enter('video.mp4');
      await tester.pump(const Duration(milliseconds: 250));

      var released = false;
      final release = preview.releaseForRecycle().then((_) => released = true);
      expect(session.calls, ['open video.mp4']);
      expect(released, isFalse);
      opening.complete();
      await tester.pump();
      expect(session.calls, ['open video.mp4', 'stop', 'dispose']);
      expect(released, isFalse);

      disposing.complete();
      await release;
      expect(released, isTrue);
      preview.dispose();
      await tester.pump();
    },
  );

  testWidgets('progress follows the player and pending seeks are clamped', (
    tester,
  ) async {
    final session = _FakeHoverSession()
      ..currentDuration = const Duration(seconds: 4);
    final preview = GalleryHoverPlayback.withSession(() => session);
    preview.enter('video.mp4');
    await tester.pump(const Duration(milliseconds: 250));
    expect(preview.progress.value.duration, const Duration(seconds: 4));
    session.positions.add(const Duration(seconds: 1));
    await tester.pump();
    expect(preview.visiblePath.value, 'video.mp4');
    expect(preview.progress.value.position, const Duration(seconds: 1));

    session.durationEvents.add(const Duration(seconds: 5));
    await tester.pump();
    expect(preview.progress.value.duration, const Duration(seconds: 5));

    preview.seek('other.mp4', const Duration(seconds: 2));
    preview.seek('video.mp4', const Duration(seconds: 3));
    preview.seek('video.mp4', const Duration(seconds: 12));
    await tester.pump();
    expect(session.seeks, [
      (path: 'video.mp4', position: const Duration(seconds: 5)),
    ]);
    expect(preview.progress.value.position, const Duration(seconds: 1));
    preview.seek('video.mp4', const Duration(seconds: -4));
    await tester.pump();
    expect(session.seeks.last.position, Duration.zero);

    preview.leave('video.mp4');
    session.durationEvents.add(const Duration(seconds: 8));
    session.positions.add(const Duration(seconds: 3));
    await tester.pump();
    expect(preview.progress.value, (
      position: Duration.zero,
      duration: Duration.zero,
    ));
    preview.dispose();
    await tester.pump();
  });

  testWidgets('switching clips discards a seek queued behind an active one', (
    tester,
  ) async {
    final session = _FakeHoverSession()
      ..currentDuration = const Duration(seconds: 10);
    final preview = GalleryHoverPlayback.withSession(() => session);
    preview.enter('first.mp4');
    await tester.pump(const Duration(milliseconds: 250));
    session.positions.add(const Duration(seconds: 1));
    await tester.pump();

    final firstSeek = Completer<void>();
    session.seekGate = firstSeek;
    preview.seek('first.mp4', const Duration(seconds: 2));
    await tester.pump();
    preview.seek('first.mp4', const Duration(seconds: 8));
    preview.enter('second.mp4');
    expect(preview.progress.value.position, Duration.zero);
    await tester.pump(const Duration(milliseconds: 250));
    expect(session.calls, ['open first.mp4', 'play']);
    firstSeek.complete();
    await tester.pump();
    session.positions.add(const Duration(milliseconds: 20));
    await tester.pump();
    expect(preview.visiblePath.value, 'second.mp4');
    expect(session.seeks, [
      (path: 'first.mp4', position: const Duration(seconds: 2)),
    ]);

    preview.dispose();
    await tester.pump();
  });
}

class _FakeHoverSession implements GalleryHoverSession {
  final calls = <String>[];
  final seeks = <({String? path, Duration position})>[];
  final positions = StreamController<Duration>.broadcast(sync: true);
  final durationEvents = StreamController<Duration>.broadcast(sync: true);
  String? currentPath;
  Completer<void>? openGate;
  Completer<void>? seekGate;
  Completer<void>? disposeGate;
  Future<void> frame = Future<void>.value();

  @override
  Stream<Duration> get position => positions.stream;

  @override
  Stream<Duration> get durations => durationEvents.stream;

  @override
  Duration currentDuration = Duration.zero;

  @override
  Stream<String> get errors => const Stream.empty();

  @override
  Future<void> get firstFrame => frame;

  @override
  Future<void> open(String path) async {
    calls.add('open $path');
    final gate = openGate;
    openGate = null;
    await gate?.future;
    currentPath = path;
  }

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> seek(Duration position) async {
    seeks.add((path: currentPath, position: position));
    final gate = seekGate;
    seekGate = null;
    await gate?.future;
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await disposeGate?.future;
    await positions.close();
    await durationEvents.close();
  }

  @override
  Widget buildVideo() => const SizedBox.shrink();
}
