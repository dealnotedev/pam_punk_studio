import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/time_plan.dart';

import 'source_frame.dart';

Duration ms(int value) => Duration(milliseconds: value);

/// The frame of a recording at [fps] on screen at [time]: the last frame
/// that starts at or before it, with frame times in whole microseconds.
int onScreen(Duration time, double fps) =>
    ((time.inMicroseconds + .5) * fps / 1000000).floor();

/// A three-second recording with a Pause at [at].
TimeMap pauseAt(
  Duration at, {
  Caption? before,
  Duration hold = const Duration(seconds: 1),
}) => TimeMap(
  layers: [
    ?before,
    Caption(
      id: 1,
      text: 'Pause',
      start: at,
      end: at + TimeKind.pause.duration,
      timing: TimeEdit(kind: TimeKind.pause, hold: hold),
    ),
  ],
  start: Duration.zero,
  end: ms(3000),
  sourceFrame: testSourceFrame,
);

PlaybackClock clock(TimeEdit edit, {double fps = 30}) {
  final layer = Caption(
    id: 1,
    text: 'Timing',
    start: ms(2000),
    end: ms(4000),
    timing: edit,
  );
  return PlaybackClock(
    TimeMap(
      layers: [layer],
      start: layer.start,
      end: layer.end,
      sourceFrame: testSourceFrame,
    ),
    fps,
  );
}

void main() {
  test('a whole-frame hold shifts every resumed frame by its frame count', () {
    for (final fps in [30.0, 60.0, 120.0, 128.0, 48000 / 1001, 240000 / 1001]) {
      for (var n = 12; n <= 40; n++) {
        final hold = frameTime(n, fps);
        for (final at in [ms(1), ms(10), ms(17), ms(250)]) {
          final plan = pauseAt(at, hold: hold).plan!;
          for (final divisor in [1, 2, 4]) {
            final grid = FrameGrid(Duration.zero, plan.duration, fps / divisor);
            final span = plan.frames(
              plan.passes.length - 1,
              grid,
              sourceFps: fps,
            );
            expect(
              span.first,
              span.start * divisor - n,
              reason: '$n frames at $fps fps, pause at $at, divisor $divisor',
            );
          }
        }
      }
    }
  });

  test('a rate edit keeps the frame at the playhead while the remaining length changes', () {
    final slow = clock(const TimeEdit(kind: TimeKind.slowMotion, speed: .5));
    for (final next in [
      clock(const TimeEdit(kind: TimeKind.speedUp, speed: 8)),
      clock(const TimeEdit(kind: TimeKind.slowMotion, speed: .125)),
      clock(const TimeEdit(kind: TimeKind.speedRamp, speed: 8, endSpeed: .125)),
      clock(const TimeEdit(kind: TimeKind.speedRamp, speed: .125, endSpeed: 8)),
    ]) {
      for (var i = 0; i < 3950; i += 17) {
        final target = next.remapFrom(slow.map, ms(i));
        expect(
          (next.map.sourceAt(target) - slow.map.sourceAt(ms(i))).inMicroseconds
              .abs(),
          lessThanOrEqualTo(5),
        );
      }
    }
  });

  test(
    'editing a hold and a replay preserves elapsed time and play number',
    () {
      final freeze = clock(TimeEdit.defaults(TimeKind.freezeFrame));
      final longer = clock(
        TimeEdit(kind: TimeKind.freezeFrame, hold: ms(3000)),
      );
      expect(longer.remapFrom(freeze.map, ms(700)), ms(700));
      expect(longer.sample(89).index, 60);
      final replay = clock(TimeEdit.defaults(TimeKind.replay));
      final more = clock(const TimeEdit(kind: TimeKind.replay, repeats: 4));
      expect(more.remapFrom(replay.map, ms(3100)), ms(3100));
      expect(replay.remapFrom(more.map, ms(5100)), Duration.zero);
    },
  );

  test('fractional and high rates round once and stop on the last frame', () {
    for (final rate in [
      24000 / 1001,
      30000 / 1001,
      60000 / 1001,
      120.0,
      144.0,
      240.0,
    ]) {
      final c = clock(TimeEdit.defaults(TimeKind.boomerang), fps: rate);
      final n = (rate * 2).round();
      for (var i = 0; i < 3 * n; i++) {
        expect(c.indexAt(c.timeAt(i)), i);
        final reverse = i >= n && i < 2 * n;
        expect(c.sample(i), (
          index: n + (reverse ? n - 1 - i % n : i % n),
          reverse: reverse,
        ));
      }
      expect(c.indexAt(c.map.duration), 3 * n - 1);
    }
  });

  test('a pause in the final frame stays inside the cut', () {
    final map = TimeMap(
      start: ms(1000),
      end: ms(2000),
      layers: [
        Caption(
          id: 1,
          text: 'Pause',
          start: ms(1999),
          end: ms(2000),
          timing: TimeEdit.defaults(TimeKind.pause),
        ),
      ],
      sourceFrame: testSourceFrame,
    );
    final clock = PlaybackClock(map, 30);
    expect(clock.sample(29).index, 59);
    expect(clock.sample(30).index, 59);
    expect(clock.sample(59).index, 59);
  });

  test('short stutters keep a stable clock across eight passes', () {
    const edit = TimeEdit(kind: TimeKind.stutter, repeats: 8);
    final layer = Caption(
      id: 1,
      text: 'Burst',
      start: ms(1200),
      end: ms(1320),
      timing: edit,
    );
    final c = PlaybackClock(
      TimeMap(
        layers: [layer],
        start: ms(1000),
        end: ms(2000),
        sourceFrame: testSourceFrame,
      ),
      60,
    );
    expect(c.sample(11).index, 71);
    expect(c.sample(12).index, 72);
    // Output frame 19 (316.7 ms) still lies in the first 120 ms play.
    expect(c.sample(19).index, 78);
    expect(c.sample(20).index, 72);
    expect(c.sample(70).index, 79);
    // The last 41 input frames occupy 40 output slots after rounding.
    // FFmpeg samples source frames 79 through 118 in those slots.
    expect(c.indexAt(c.map.duration), 109);
    expect(c.sample(109).index, 118);
  });

  test('a pause between frames leaves the footage around it on its frames', () {
    // Frame 30 is on screen from 1.000 s to 1.033 s. A pause anywhere in
    // it holds frame 30. Frames 31 to 89 then play on time, up to the last.
    final expected = [
      for (var i = 0; i < 30; i++) i,
      ...List.filled(31, 30),
      for (var i = 31; i < 90; i++) i,
    ];
    for (final at in [
      ms(1000),
      ms(1001),
      ms(1020),
      const Duration(microseconds: 1033332),
    ]) {
      final clock = PlaybackClock(pauseAt(at), 30);
      expect(
        [for (var i = 0; i < 120; i++) clock.sample(i).index],
        expected,
        reason: 'Pause at $at',
      );
    }
  });

  test('a paused seek to the start of a hold shows the held frame', () {
    final clock = PlaybackClock(pauseAt(ms(1020)), 30);
    expect(clock.sample(clock.indexAt(ms(1020))).index, 30);
    expect(clock.sample(clock.indexAt(ms(1520))).index, 30);
  });

  test('holds with no frame between them keep the last reversed picture', () {
    Caption edit(TimeKind kind, int from, int to) => Caption(
      id: from,
      text: kind.label,
      start: ms(from),
      end: ms(to),
      timing: TimeEdit.defaults(kind),
    );
    final map = TimeMap(
      start: ms(1000),
      end: ms(2000),
      layers: [
        edit(TimeKind.reverse, 1000, 1514),
        edit(TimeKind.pause, 1514, 1515),
        edit(TimeKind.freezeFrame, 1515, 1600),
      ],
      sourceFrame: const Duration(microseconds: 8334),
    );
    final clock = PlaybackClock(map, 120);
    // The recording resumes for 1 ms, entirely between two frames. Seeking
    // to either hold must still show picture 120, without decoding backwards.
    expect(clock.sample(61), (index: 120, reverse: true));
    for (final i in [62, 181, 182, 301]) {
      expect(clock.sample(i), (index: 120, reverse: false));
    }
    expect(clock.sample(302), (index: 192, reverse: false));
  });

  test('a Pause holds the picture on screen at the end of another edit', () {
    for (final (kind, from, to, pause, video, held) in [
      // Between frames the last picture still belongs to the earlier edit.
      (TimeKind.reverse, 1000, 2010, 2010, 2010, 30),
      (TimeKind.slowMotion, 1015, 2010, 2010, 3005, 59),
      (TimeKind.freezeFrame, 1007, 1507, 1507, 2007, 30),
      // No frame of normal footage fits between these two edits.
      (TimeKind.reverse, 1000, 2010, 2020, 2020, 30),
      // Exactly on a frame the hold starts on the new footage.
      (TimeKind.reverse, 1000, 2000, 2000, 2000, 60),
    ]) {
      final map = pauseAt(
        ms(pause),
        before: Caption(
          id: 2,
          text: kind.label,
          start: ms(from),
          end: ms(to),
          timing: TimeEdit.defaults(kind),
        ),
      );
      final clock = PlaybackClock(map, 30);
      for (final at in [video, video + 500]) {
        expect(
          clock.sample(clock.indexAt(ms(at))).index,
          held,
          reason: 'Pause after ${kind.label} at $at ms',
        );
      }
    }
  });

  test(
    'every time edit keeps the footage around it on the recording frames',
    () {
      var footage = 0, holds = 0, endings = 0;
      for (final fps in [30.0, 60.0, 30000 / 1001]) {
        Duration frameAt(int frame) =>
            Duration(microseconds: (frame * 1000000 / fps).round());
        final recording = frameAt((10 * fps).round());
        final last = (recording.inMicroseconds * fps / 1000000).round() - 1;
        // Ruler clicks land on any microsecond. A paused playhead or the
        // arrow keys put the edit on a frame.
        final positions = {
          for (var i = 0; i < 24; i++)
            Duration(microseconds: 1001000 + i * 1307),
          const Duration(microseconds: 1007300),
          ms(1020),
          for (var i = 0; i < 3; i++) frameAt(fps.round() + i),
        };
        for (final kind in TimeKind.values) {
          for (final cut in [Duration.zero, ms(20)]) {
            for (final stutter in [false, true]) {
              for (final at in positions) {
                final map = TimeMap(
                  layers: [
                    // Its four plays add 10.8 frames at 30 fps, so the
                    // footage after it starts between frames of the video.
                    if (stutter)
                      Caption(
                        id: 2,
                        text: 'Stutter',
                        start: ms(200),
                        end: ms(320),
                        timing: TimeEdit.defaults(TimeKind.stutter),
                      ),
                    Caption(
                      id: 1,
                      text: kind.label,
                      start: at,
                      end: at + kind.duration,
                      timing: TimeEdit.defaults(kind),
                    ),
                  ],
                  start: cut,
                  end: recording,
                  sourceFrame: testSourceFrame,
                );
                final reason =
                    '${kind.label} at $at, $fps fps, cut from $cut'
                    '${stutter ? ' after a Stutter' : ''}';
                final clock = PlaybackClock(map, fps);
                final first = (cut.inMicroseconds * fps / 1000000).round();
                final exact = map.duration.inMicroseconds * fps / 1000000;
                final total = exact.round();
                final edits = [
                  for (final section in map.sections) ...section.passes,
                ];
                final passes = map.plan!.passes;
                bool footageOf(TimePass pass) =>
                    !pass.freeze &&
                    !edits.any(
                      (e) => pass.start >= e.start && pass.end <= e.end,
                    );
                for (var j = 0; j < total; j++) {
                  final pass = passes.firstWhere(
                    (p) => outputFrame(p.end, fps) > j,
                    orElse: () => passes.last,
                  );
                  final frame = clock.sample(j).index;
                  if (pass.freeze) {
                    // A Pause or Freeze & Skip holds the frame shown with the
                    // playhead at the start of its bar.
                    expect(
                      frame,
                      clock.sample(clock.indexAt(pass.start)).index,
                      reason: '$reason, hold at $j',
                    );
                    holds++;
                  } else if (footageOf(pass)) {
                    final source = map.sourceAt(clock.timeAt(j)) - map.start;
                    expect(
                      frame,
                      first + onScreen(source, fps),
                      reason: '$reason, footage at $j',
                    );
                    footage++;
                  }
                }
                // A video of whole frames that ends in footage ends on the
                // last frame of the recording.
                if (cut == Duration.zero &&
                    (exact - total).abs() < 1e-3 &&
                    footageOf(passes.last)) {
                  expect(clock.sample(total - 1).index, last, reason: reason);
                  endings++;
                }
              }
            }
          }
        }
      }
      expect(footage, greaterThan(1000000));
      expect(holds, greaterThan(10000));
      expect(endings, greaterThan(100));
    },
  );

  test('repeats keep their 25, 24 and 23 frame plays', () {
    // Three plays of 24 recording frames in 72 output frames.
    final forward = [for (var i = 0; i < 24; i++) i];
    for (final kind in [
      TimeKind.replay,
      TimeKind.boomerang,
      TimeKind.stutter,
    ]) {
      final layer = Caption(
        id: 1,
        text: kind.label,
        start: Duration.zero,
        end: ms(803),
        timing: TimeEdit(kind: kind, repeats: 3),
      );
      final clock = PlaybackClock(
        TimeMap(
          layers: [layer],
          start: Duration.zero,
          end: ms(803),
          sourceFrame: testSourceFrame,
        ),
        30,
      );
      expect(
        [for (var i = 0; i < 72; i++) clock.sample(i).index],
        [
          0,
          ...forward,
          ...kind == TimeKind.boomerang ? forward.reversed : forward,
          ...forward.take(23),
        ],
        reason: kind.label,
      );
    }
  });
}
