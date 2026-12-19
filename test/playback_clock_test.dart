import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';

import 'source_frame.dart';

Duration ms(int value) => Duration(milliseconds: value);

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
}
