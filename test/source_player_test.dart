import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/source_player.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a new hover supersedes pending discovery and owns its own first frame',
    () async {
      final waiting = Completer<VideoEngine>();
      final requested = Completer<void>();
      final player = SourcePlayer(
        loadEngine: () {
          if (!requested.isCompleted) requested.complete();
          return waiting.future;
        },
      );
      addTearDown(player.dispose);
      final first = player.open('old.mp4', play: false);
      final oldFrame = expectLater(player.firstFrame, throwsStateError);
      await requested.future;
      final second = player.open('new.mp4', play: false);
      final newFrame = expectLater(player.firstFrame, throwsStateError);
      await player.stop();
      waiting.completeError(StateError('stale discovery'));
      await Future.wait([first, second, oldFrame, newFrame]);
      expect(player.duration, Duration.zero);
      expect(player.isPlaying, isFalse);
    },
  );

  test(
    'failed discovery leaves no pending first frame or active transport',
    () async {
      final presented = <VideoInfo>[];
      final player = SourcePlayer(
        loadEngine: () async => throw VideoFailure.toolsMissing,
        onFirstFrame: presented.add,
      );
      addTearDown(player.dispose);
      final open = player.open('missing.mp4');
      final frame = expectLater(
        player.firstFrame,
        throwsA(VideoFailure.toolsMissing),
      );
      await expectLater(open, throwsA(VideoFailure.toolsMissing));
      await frame;
      expect(presented, isEmpty);
      expect(player.isPlaying, isFalse);
      expect(player.duration, Duration.zero);
    },
  );

  test(
    'volume and speed persist between clips and remain independent',
    () async {
      final player = SourcePlayer();
      addTearDown(player.dispose);
      final changes = expectLater(
        player.volumes,
        emitsInOrder([0.0, 75.0, 100.0]),
      );
      await player.setVolume(-10);
      await player.setRate(.25);
      await player.stop();
      expect(player.volume, 0);
      expect(player.rate, .25);
      await player.setVolume(75);
      await player.setVolume(110);
      await changes;
      await expectLater(player.setRate(0), throwsArgumentError);
      expect(player.rate, .25);
    },
  );

  test('high refresh recordings preserve individual frame addresses', () {
    for (final rate in [120.0, 144.0, 240.0]) {
      final format = PreviewFormat(
        VideoInfo(
          path: 'game.mp4',
          duration: const Duration(seconds: 10),
          averageFrameRate: rate,
          hasAudio: true,
        ),
      );
      expect(format.index(const Duration(milliseconds: 500)), rate ~/ 2);
      expect(format.micros(rate.toInt()), 1000000);
    }
  });
}
