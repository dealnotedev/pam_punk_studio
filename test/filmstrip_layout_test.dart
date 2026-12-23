import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/filmstrip_layout.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';

import 'source_frame.dart';

Duration ms(int value) => Duration(milliseconds: value);

TimeMap _map(TimeKind kind, {int hold = 1000}) => TimeMap(
  layers: [
    Caption(
      id: 1,
      text: kind.label,
      start: ms(2000),
      end: ms(3000),
      timing: TimeEdit.defaults(kind).copyWith(hold: ms(hold)),
    ),
  ],
  start: ms(1000),
  end: ms(4000),
  sourceFrame: testSourceFrame,
);

void main() {
  test(
    'the filmstrip aligns a pause and the original margins with the ruler',
    () {
      final map = _map(TimeKind.pause, hold: 1750);
      final strip = FilmstripLayout(
        map,
        (start: Duration.zero, end: ms(6750)),
        12,
        30,
        timelineDuration: map.timelineDuration(ms(5000)),
      );
      expect(strip.positions, hasLength(12));
      expect(strip.holds, [(start: ms(2000), end: ms(3750))]);
      var cursor = 0;
      for (final (index, position) in strip.positions.indexed) {
        final next = cursor + strip.widths[index];
        if (cursor < 2000000) {
          expect(next, lessThanOrEqualTo(2000000));
          expect(position, lessThan(ms(2000)));
        } else if (cursor < 3750000) {
          expect(next, lessThanOrEqualTo(3750000));
          expect(position, ms(2000));
        } else {
          expect(position, greaterThan(ms(2000)));
        }
        cursor = next;
      }
      expect(cursor, 6750000);
      expect(strip.positions.first, lessThan(ms(1000)));
      expect(strip.positions.last, greaterThan(ms(4000)));
      expect(strip.positions.last, lessThan(ms(5000)));
    },
  );

  test('tiles stop at the recording while the ruler keeps its scale', () {
    final map = _map(TimeKind.speedUp);
    final window = (start: ms(1500), end: ms(6500));
    final cut = FilmstripLayout(map, window, 10, 30);
    expect(cut.positions, everyElement(lessThan(map.end)));
    expect(
      cut.widths.reduce((a, b) => a + b),
      (map.timelineEnd - window.start).inMicroseconds,
    );

    final duration = map.timelineDuration(ms(5000));
    final strip = FilmstripLayout(
      map,
      window,
      10,
      30,
      timelineDuration: duration,
    );
    expect(strip.positions, hasLength(10));
    expect(strip.positions.last, greaterThan(map.end));
    expect(strip.positions, everyElement(lessThan(ms(5000))));
    expect(
      strip.widths.reduce((a, b) => a + b),
      (duration - window.start).inMicroseconds,
    );

    final blank = FilmstripLayout(
      map,
      (start: duration, end: window.end),
      10,
      30,
      timelineDuration: duration,
    );
    expect(blank.positions, isEmpty);
    expect(blank.widths, isEmpty);
    expect(blank.bands, isEmpty);
  });

  test('zoomed tiles sample the frames in playback order for every mode', () {
    List<int> frames(TimeKind kind) {
      final map = _map(kind);
      final strip = FilmstripLayout(
        map,
        (start: ms(2000), end: map.timelineEnd - ms(1000)),
        4,
        8,
      );
      return [for (final t in strip.positions) t.inMilliseconds ~/ 125];
    }

    expect(frames(TimeKind.pause), [16, 16, 18, 22]);
    expect(frames(TimeKind.freezeFrame), [16, 16, 16, 16]);
    expect(frames(TimeKind.reverse), [22, 20, 18, 16]);
    expect(frames(TimeKind.replay), [18, 22, 18, 22]);
    expect(frames(TimeKind.stutter), [20, 20, 20, 20]);
    expect(frames(TimeKind.boomerang), [19, 22, 16, 21]);
    expect(frames(TimeKind.slowMotion), [17, 19, 21, 23]);
    expect(frames(TimeKind.speedUp), [16, 18, 20, 22]);
    // At 8 fps seven output frames fall inside the 0.8 s ramp. Its four
    // slot centers land on output frames 0, 2, 4 and 5.
    expect(frames(TimeKind.speedRamp), [16, 17, 19, 20]);
  });

  test('every pass of a time edit gets a band and a freeze marks its skip', () {
    final resume = ms(7000) + const Duration(microseconds: 1);
    final map = TimeMap(
      layers: [
        Caption(
          id: 1,
          text: 'Slow',
          start: ms(2000),
          end: ms(3000),
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
        Caption(
          id: 2,
          text: 'Replay',
          start: ms(4000),
          end: ms(5000),
          timing: TimeEdit.defaults(TimeKind.replay),
        ),
        Caption(
          id: 3,
          text: 'Freeze',
          start: ms(6000),
          end: ms(6500),
          timing: TimeEdit.defaults(TimeKind.freezeFrame),
        ),
        Caption(
          id: 4,
          text: 'Pause',
          start: ms(7000),
          end: ms(7000) + TimeKind.pause.duration,
          timing: TimeEdit.defaults(TimeKind.pause),
        ),
        // The resumed microsecond before Slow Motion is ordinary footage,
        // never a second play of the pause.
        Caption(
          id: 5,
          text: 'Slow',
          start: resume,
          end: resume + ms(1000),
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
      ],
      start: ms(1000),
      end: ms(9000),
      sourceFrame: testSourceFrame,
    );
    final strip = FilmstripLayout(
      map,
      (start: Duration.zero, end: map.timelineEnd),
      24,
      30,
    );
    expect(
      [
        for (final band in strip.bands)
          (band.edit.kind, band.pass, band.count, band.start, band.end),
      ],
      [
        (TimeKind.slowMotion, 1, 1, ms(2000), ms(4000)),
        (TimeKind.replay, 1, 2, ms(5000), ms(6000)),
        (TimeKind.replay, 2, 2, ms(6000), ms(7000)),
        (TimeKind.freezeFrame, 1, 1, ms(8000), ms(9000)),
        (TimeKind.pause, 1, 1, ms(9500), ms(10500)),
        (TimeKind.slowMotion, 1, 1, resume + ms(3500), resume + ms(5500)),
      ],
    );
    // The pause resumes the same frame. Only the freeze skips footage.
    expect(strip.holds, [
      (start: ms(8000), end: ms(9000)),
      (start: ms(9500), end: ms(10500)),
    ]);
    expect(strip.skips, [ms(9000)]);
    // A zoomed window keeps only the visible passes.
    final zoomed = FilmstripLayout(
      map,
      (start: ms(6500), end: ms(8500)),
      8,
      30,
    );
    expect(
      [for (final band in zoomed.bands) (band.edit.kind, band.pass)],
      [(TimeKind.replay, 2), (TimeKind.freezeFrame, 1)],
    );
  });
}
