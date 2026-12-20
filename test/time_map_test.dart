import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';

import 'source_frame.dart';

Duration _ms(int n) => Duration(milliseconds: n);

Caption _layer(
  int a,
  int b, {
  TimeEdit? edit,
  int? group,
  bool sound = false,
}) => Caption(
  id: a,
  text: 'Cue',
  start: _ms(a),
  end: _ms(b),
  timing: edit,
  groupId: group,
  soundId: sound ? 'pop' : null,
  soundDuration: _ms(b - a),
);

TimeMap _map(List<Caption> layers) => TimeMap(
  layers: layers,
  start: _ms(1000),
  end: _ms(5000),
  sourceFrame: testSourceFrame,
);

int _rounded(Duration value) => (value.inMicroseconds / 1000).round();

/// Where the editor shows the playhead after a press moved it to [position]
/// on [map], the cut of a recording of [recording]. The edited preview runs
/// on [clock]. At its end it rests on its last frame and reports where that
/// frame starts.
Duration _shownPlayhead(
  TimeMap map,
  PlaybackClock clock,
  Duration position, {
  required Duration recording,
}) {
  if (!map.showsEdit(position, duration: recording)) {
    return map.timelinePosition(map.timelineSource(position));
  }
  final output = position - map.start;
  return map.start +
      (output >= map.duration ? clock.timeAt(clock.indexAt(output)) : output);
}

List<(int, int)> _spans(Iterable<Caption> layers) => [
  for (final layer in layers) (_rounded(layer.start), _rounded(layer.end)),
];

/// The first output frame of every video pass and the total frame count.
List<int> _passFrames(String graph) {
  final starts = [0];
  for (final match in RegExp(
    r'tpad=stop_mode=clone:stop=(\d+),trim=end_frame=\1',
  ).allMatches(graph)) {
    starts.add(starts.last + int.parse(match.group(1)!));
  }
  return starts;
}

void main() {
  test('a trim edge inside a reverse or repeat snaps to the nearer edge', () {
    for (final kind in [
      TimeKind.reverse,
      TimeKind.replay,
      TimeKind.boomerang,
      TimeKind.stutter,
    ]) {
      final edit = _layer(2000, 4000, edit: TimeEdit.defaults(kind));
      final clock = _map([edit]);
      final section = clock.timelineSpans(edit).single;
      for (var i = 0; i <= 20; i++) {
        final at = section.start + (section.end - section.start) * (i / 20);
        // Cutting part of a pass would change every pass and the frames
        // before the handle, so the edit stays whole or leaves the cut.
        final expected = i * 2 < 20 ? _ms(2000) : _ms(4000);
        for (final end in [false, true]) {
          final source = clock.trimSource(at, end: end);
          expect(source, expected, reason: '$kind at $at');
          expect(
            clock.timelinePosition(source),
            expected == _ms(2000) ? section.start : section.end,
            reason: '$kind at $at',
          );
        }
      }
    }
  });

  test('a trim end inside a hold keeps the whole hold', () {
    for (final kind in [TimeKind.pause, TimeKind.freezeFrame]) {
      final edit = _layer(
        2000,
        kind == TimeKind.pause ? 2000 : 2500,
        edit: TimeEdit(kind: kind, hold: _ms(2000)),
      );
      final layer = kind == TimeKind.pause
          ? edit.copyWith(end: edit.start + TimeKind.pause.duration)
          : edit;
      final clock = _map([layer]);
      final hold = clock.timelineSpans(layer).single;
      expect(hold.end - hold.start, _ms(2000), reason: kind.name);
      for (final at in [_ms(2100), _ms(2800), _ms(3900)]) {
        final end = clock.trimSource(at, end: true);
        expect(layer.intersectsTrim(_ms(1000), end), isTrue, reason: '$at');
        expect(
          TimeMap(
            layers: [layer],
            start: _ms(1000),
            end: end,
            sourceFrame: testSourceFrame,
          ).timelineEnd,
          hold.end + (kind == TimeKind.pause ? end - layer.start : _ms(0)),
          reason: '$kind at $at',
        );
        expect(clock.timelinePosition(end), greaterThanOrEqualTo(hold.end));
      }
      // Ending exactly where the hold starts leaves it out.
      final before = clock.trimSource(hold.start, end: true);
      expect(layer.intersectsTrim(_ms(1000), before), isFalse);
      expect(clock.timelinePosition(before), hold.start);
    }
  });

  test('a trim edge inside a speed change stays under the pointer', () {
    for (final edit in [
      TimeEdit.defaults(TimeKind.slowMotion),
      TimeEdit.defaults(TimeKind.speedUp),
      TimeEdit.defaults(TimeKind.speedRamp),
    ]) {
      final layer = _layer(2000, 3000, edit: edit);
      final clock = _map([layer]);
      final span = clock.timelineSpans(layer).single;
      for (var i = 0; i <= 10; i++) {
        final at = span.start + (span.end - span.start) * (i / 10);
        for (final end in [false, true]) {
          final position = clock.timelinePosition(
            clock.trimSource(at, end: end),
          );
          expect(
            (position - at).inMicroseconds.abs(),
            lessThanOrEqualTo(2),
            reason: '${edit.kind} at $at',
          );
        }
      }
    }
  });

  test('a trim handle and the cut agree after a speed change', () {
    // Each speed change directly followed by a hold or repeat, as dragged on
    // the filmstrip and committed by the editor.
    for (final speed in [
      TimeKind.slowMotion,
      TimeKind.speedUp,
      TimeKind.speedRamp,
    ]) {
      for (final kind in [
        TimeKind.reverse,
        TimeKind.replay,
        TimeKind.boomerang,
        TimeKind.stutter,
        TimeKind.freezeFrame,
        TimeKind.pause,
      ]) {
        final layers = [
          _layer(0, 1000, edit: TimeEdit.defaults(speed)),
          Caption(
            id: 2,
            text: kind.label,
            start: _ms(1000),
            end: kind == TimeKind.pause
                ? _ms(1000) + TimeKind.pause.duration
                : _ms(2000),
            timing: TimeEdit.defaults(kind),
          ),
        ];
        final clock = TimeMap(
          layers: layers,
          start: Duration.zero,
          end: _ms(6000),
          sourceFrame: testSourceFrame,
        );
        final boundary = clock.timelineSpans(layers[1]).single.start;
        final last = clock.timelineSpans(layers[1]).single.end;
        final pointers = [
          boundary,
          for (var at = Duration.zero; at <= last; at += _ms(50)) at,
        ];
        for (final pointer in pointers) {
          final reason = '${speed.name} then ${kind.name} at $pointer';
          // The end handle shows where the cut ends. A cut inside a Speed
          // Ramp ramps over what remains, so only check it from the edge.
          final end = clock.timelinePosition(
            clock.trimSource(pointer, end: true),
          );
          final source = clock.trimSource(end, end: true);
          final cut = TimeMap(
            layers: layers,
            start: Duration.zero,
            end: source,
            sourceFrame: testSourceFrame,
          );
          if (speed != TimeKind.speedRamp || pointer >= boundary) {
            expect(
              (cut.timelineEnd - end).inMicroseconds.abs(),
              lessThanOrEqualTo(1000),
              reason: reason,
            );
          }
          // The start handle shows where the cut starts.
          final start = clock.timelinePosition(clock.trimSource(pointer));
          expect(
            (clock.timelinePosition(clock.trimSource(start)) - start)
                .inMicroseconds
                .abs(),
            lessThanOrEqualTo(1000),
            reason: reason,
          );
        }
        // An end right where the edit starts leaves all of it out.
        expect(
          clock.trimSource(boundary, end: true),
          _ms(1000),
          reason: '${speed.name} then ${kind.name}',
        );
      }
    }
  });

  test(
    'trim snaps to either side of the pause without losing the resumed frame',
    () {
      final pause = _layer(2000, 2001, edit: TimeEdit.defaults(TimeKind.pause));
      final clock = _map([pause]);
      final left = clock.trimSource(_ms(2000));
      final right = clock.trimSource(_ms(3000));
      expect(clock.trimSource(_ms(2200)), left);
      expect(clock.trimSource(_ms(2700)), right);
      expect(left, _ms(2000));
      expect(right, left + const Duration(microseconds: 1));
      expect(pause.intersectsTrim(left, _ms(5000)), isTrue);
      expect(pause.intersectsTrim(right, _ms(5000)), isFalse);
      expect(pause.intersectsTrim(_ms(1000), right), isTrue);
      expect(clock.timelineSource(_ms(3000)), left);
    },
  );

  test(
    'a 3.2 s sound crosses the last 1.57 s of a hold and the next speed edit',
    () {
      for (final kind in [TimeKind.pause, TimeKind.freezeFrame]) {
        final map = _map([
          _layer(
            2000,
            2200,
            edit: TimeEdit(kind: kind, hold: _ms(2360)),
          ),
          _layer(2200, 2820, edit: TimeEdit.defaults(TimeKind.slowMotion)),
        ]);
        final range = map.insertionRange(_ms(2790), _ms(3200));
        expect(range.start, _ms(2790));
        expect(range.end - range.start, _ms(3200), reason: kind.name);
        expect(map.insertionRange(_ms(4100), _ms(100)).end, _ms(4200));
        final tail = map.insertionRange(map.timelineEnd - _ms(500), _ms(3200));
        expect(tail.end - tail.start, _ms(500));
      }
    },
  );

  test('new visual layers start at the cursor and fit the remaining hold', () {
    final map = _map([
      _layer(2000, 2001, edit: TimeEdit.defaults(TimeKind.pause)),
    ]);
    expect(map.visualInsertionRange(_ms(2250), _ms(2000)), (
      start: _ms(2250),
      end: _ms(3000),
    ));
    expect(map.visualInsertionRange(_ms(2800), _ms(100)), (
      start: _ms(2800),
      end: _ms(2900),
    ));
    expect(map.visualInsertionRange(_ms(3000), _ms(1000)), (
      start: _ms(3000),
      end: _ms(4000),
    ));
    // On the last frame of the result a new layer moves back to fit.
    expect(map.visualInsertionRange(_ms(5950), _ms(900)), (
      start: _ms(5100),
      end: _ms(6000),
    ));
  });

  test('overlays can run independently inside a hold and a single replay', () {
    final map = _map([
      _layer(2000, 2001, edit: TimeEdit.defaults(TimeKind.pause)),
      _layer(3000, 4000, edit: TimeEdit.defaults(TimeKind.replay)),
    ]);
    final title = _layer(2200, 2450).copyWith(outputTime: true);
    final sound = _layer(2600, 2800, sound: true).copyWith(outputTime: true);
    final second = _layer(5250, 5750).copyWith(outputTime: true);
    final tail = _layer(6550, 6800).copyWith(outputTime: true);
    final overlays = [title, sound, second, tail];
    expect(
      map
          .project(overlays)
          .map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)),
      [(1200, 1450), (1600, 1800), (4250, 4750), (5550, 5800)],
    );
    for (final layer in overlays) {
      expect(map.timelineSpans(layer), [layer]);
    }
  });

  test('result ruler keeps trim margins and expands only the held frame', () {
    final pause = _layer(2000, 2500, edit: TimeEdit.defaults(TimeKind.pause));
    final map = _map([pause]);
    expect(map.timelineSource(_ms(800)), _ms(800));
    expect(map.timelineSource(_ms(2350)), _ms(2000));
    expect(map.timelineSource(_ms(3000)), _ms(2000));
    expect(map.timelineSource(_ms(6200)), _ms(5200));
    expect(map.timelinePosition(_ms(5200)), _ms(6200));
    final bar = map.timelineSpans(pause).single;
    expect((bar.start, bar.end), (_ms(2000), _ms(3000)));
    final later = map.timelineSpans(_layer(3100, 3900)).single;
    expect((later.start, later.end), (_ms(4100), _ms(4900)));
  });

  test('edits outside the cut and bypassed edits leave all source timestamps alone', () {
    final edit = TimeEdit.defaults(TimeKind.slowMotion);
    final layers = [
      _layer(500, 1000, edit: edit),
      _layer(2300, 2700, edit: edit).copyWith(bypassed: true),
      _layer(5000, 5900, edit: edit),
      _layer(1200, 1900),
    ];
    final map = _map(layers);
    expect(map.plan, isNull);
    expect(map.project(layers), same(layers));
    expect(map.duration, _ms(4000));
  });

  test('linear ramps are reversible at fractional and extreme rates', () {
    for (final (a, b) in [
      (.125, 8.0),
      (8.0, .125),
      (.5, 1.5),
      (1.00001, 1.0),
      (.2, .2),
    ]) {
      final map = _map([
        _layer(
          2000,
          4000,
          edit: TimeEdit(kind: TimeKind.speedRamp, speed: a, endSpeed: b),
        ),
      ]);
      final pass = map.plan!.passes[1];
      expect(pass.output.inMicroseconds, (4000000 / (a + b)).round());
      for (var ms = 0; ms <= 2000; ms += 5) {
        final src = _ms(2000 + ms);
        expect(
          (map.sourceAt(map.outputAt(src)) - src).inMicroseconds.abs(),
          lessThanOrEqualTo(5),
        );
      }
      expect(map.sourceAt(map.duration), _ms(5000));
    }
  });

  test('repeat and reverse seek use source time and have a half-open end', () {
    final map = _map([
      _layer(1500, 2500, edit: TimeEdit.defaults(TimeKind.boomerang)),
    ]);
    expect(map.duration, _ms(6000));
    expect(map.sourceAt(_ms(1499)), _ms(2499));
    expect(map.sourceAt(_ms(1500)).inMicroseconds, 2499999);
    expect(map.sourceAt(_ms(2499)).inMicroseconds, 1500999);
    expect(map.sourceAt(_ms(2500)), _ms(1500));
    expect(map.outputAt(_ms(1800)), _ms(800));
    expect(map.outputAt(_ms(2500)), _ms(3500));
    final projected = map.project([_layer(1600, 1800)]);
    expect(
      projected.map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)),
      [(600, 800), (2200, 2400), (2600, 2800)],
    );
  });

  test(
    'one preset spans a replay while independent audio fires in each pass',
    () {
      final map = _map([
        _layer(2000, 3000, edit: TimeEdit.defaults(TimeKind.replay), group: 2),
      ]);
      final layers = map.project([
        _layer(2500, 3000, group: 2),
        _layer(2200, 2500, group: 2, sound: true),
        _layer(2200, 2500, sound: true),
      ]);
      expect(
        layers.map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)),
        [(2000, 3000), (1400, 1700), (1200, 1500), (2200, 2500)],
      );
    },
  );

  test(
    'freeze keeps the held visual, moves the next cue and mutes the recording',
    () {
      final map = _map([
        _layer(2000, 2500, edit: TimeEdit.defaults(TimeKind.freezeFrame)),
      ]);
      expect(map.sourceAt(_ms(1900)), _ms(2000));
      expect(map.plan!.passes[1].mute, isTrue);
      // Footage skipped by the freeze keeps its place on the hold.
      final layers = map.project([
        _layer(900, 2100),
        _layer(2200, 2400),
        _layer(2500, 2850, sound: true),
      ]);
      expect(
        layers.map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)),
        [(-100, 2000), (1400, 1800), (2000, 2350)],
      );
    },
  );

  test('pause adds a silent hold and resumes at the exact source position', () {
    final map = _map([
      _layer(
        2000,
        2500,
        edit: TimeEdit(kind: TimeKind.pause, hold: _ms(1500)),
      ),
    ]);
    expect(map.duration, _ms(5500));
    expect(map.sourceAt(_ms(999)), _ms(1999));
    expect(map.sourceAt(_ms(1000)), _ms(2000));
    expect(map.sourceAt(_ms(2499)), _ms(2000));
    expect(map.sourceAt(_ms(2500)), _ms(2000));
    expect(map.sourceAt(_ms(2501)), _ms(2001));
    expect(map.sourceAt(_ms(5499)), _ms(4999));
    expect(map.outputAt(_ms(2000)), _ms(1000));
    expect(map.outputAt(_ms(2001)), _ms(2501));
    expect(map.outputAt(_ms(2500)), _ms(3000));
  });

  test('pause keeps visible layers and fires each sound just once', () {
    final map = _map([
      _layer(2000, 2500, edit: TimeEdit.defaults(TimeKind.pause)),
    ]);
    final layers = map.project([
      _layer(1900, 2000),
      _layer(1900, 2100),
      _layer(2000, 2100),
      _layer(2000, 2100, sound: true),
      _layer(2200, 2400, sound: true),
    ]);
    expect(layers.map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)), [
      (900, 1000),
      (900, 2100),
      (1000, 2100),
      (1000, 1100),
      (2200, 2400),
    ]);
  });

  test('only a pause anchored inside the trim adds time', () {
    final edit = TimeEdit.defaults(TimeKind.pause);
    final map = _map([
      _layer(800, 1100, edit: edit),
      _layer(1200, 1600, edit: edit).copyWith(bypassed: true),
      _layer(4900, 5200, edit: edit),
    ]);
    expect(map.duration, _ms(5000));
    expect(map.sourceAt(_ms(1)), _ms(1001));
    expect(map.sourceAt(_ms(4900)), _ms(4900));
    expect(map.sourceAt(_ms(4999)), _ms(4999));
    expect(_map([_layer(900, 1500, edit: edit)]).plan, isNull);
    expect(
      _map([_layer(1000, 1500, edit: edit)]).sourceAt(_ms(999)),
      _ms(1000),
    );
  });

  test('pause reserves only its anchor on the source track', () {
    final pause = _layer(2000, 2500, edit: TimeEdit.defaults(TimeKind.pause));
    final next = _layer(2500, 3000, edit: TimeEdit.defaults(TimeKind.speedUp));
    expect(
      () => _map([pause, next.copyWith(start: _ms(2000))]),
      throwsFormatException,
    );
    final resumed = _map([pause, next.copyWith(start: _ms(2400))]);
    expect(resumed.sourceAt(_ms(2500)), _ms(2600));
    final map = _map([pause, next]);
    expect(map.sourceAt(_ms(2499)), _ms(2499));
    expect(map.sourceAt(_ms(2600)), _ms(2700));
    expect(map.duration, _ms(4750));
  });

  test('speed boundaries do not split a running caption or retune a sound', () {
    final map = _map([
      _layer(2000, 3000, edit: TimeEdit.defaults(TimeKind.slowMotion)),
    ]);
    final layers = map.project([
      _layer(1200, 4000),
      _layer(2400, 2600, sound: true),
    ]);
    expect(layers.map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)), [
      (200, 4000),
      (1800, 2000),
    ]);
  });

  test('a sound in a backward pass fires when its first frame is shown', () {
    final bonk = _layer(5000, 5400, sound: true);
    TimeMap map(TimeKind kind) => TimeMap(
      layers: [_layer(4500, 5700, edit: TimeEdit.defaults(kind))],
      start: Duration.zero,
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    );
    final reverse = map(TimeKind.reverse);
    expect(reverse.timelinePosition(bonk.start), _ms(5200));
    // Backward, the hit frame shows one source frame before the playhead
    // passes its start, at 5.167 s.
    expect(_spans(reverse.project([bonk])), [(5167, 5567)]);
    // Forward, backward and forward again: each play shows the hit frame.
    expect(_spans(map(TimeKind.boomerang).project([bonk])), [
      (5000, 5400),
      (6367, 6767),
      (7400, 7800),
    ]);
  });

  test('a sound on the first frame of a final Reverse plays on its last '
      'frame', () {
    final hit = _layer(9000, 9500, sound: true);
    for (final (to, end) in [(10000, 10000), (11000, 10000)]) {
      // A Reverse that ends the cut, also when the cut ends inside it.
      final map = TimeMap(
        layers: [_layer(9000, to, edit: TimeEdit.defaults(TimeKind.reverse))],
        start: Duration.zero,
        end: _ms(end),
        sourceFrame: testSourceFrame,
      );
      final cue = map.project([hit]).single;
      expect(cue.start, greaterThanOrEqualTo(map.duration - testSourceFrame));
      expect(cue.start, lessThan(map.duration));
      expect(cue.end - cue.start, _ms(500));
      expect(map.includes(hit), isTrue);
      expect(_spans(map.timelineSpans(hit)), [(9967, 10467)]);
    }
  });

  test('a backward pass fires a cue on the output frame that shows its '
      'frame', () {
    const fps = 30.0;
    Duration frame(int index) =>
        Duration(microseconds: (index * 1000000 / fps).round());
    // Reverse over source frames 135 to 170, in the middle of the cut.
    final map = TimeMap(
      layers: [_layer(4500, 5700, edit: TimeEdit.defaults(TimeKind.reverse))],
      start: Duration.zero,
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    );
    final clock = PlaybackClock(map, fps);
    for (final hit in [135, 150, 170]) {
      final cue = map.project([
        Caption(
          id: hit,
          text: 'Hit',
          start: frame(hit),
          end: frame(hit) + _ms(200),
          soundId: 'pop',
          soundDuration: _ms(200),
        ),
      ]).single;
      final shown = [
        for (var output = 135; output < 171; output++)
          if (clock.sample(output).index == hit) output,
      ];
      expect(shown, hasLength(1), reason: 'frame $hit');
      expect(
        (cue.start - clock.timeAt(shown.single)).inMicroseconds.abs(),
        lessThanOrEqualTo(1),
        reason: 'frame $hit',
      );
    }
  });

  test(
    'a sound already playing when an edit repeats or reverses fires once',
    () {
      final roll = _layer(2000, 3680, sound: true);
      for (final kind in [
        TimeKind.replay,
        TimeKind.reverse,
        TimeKind.boomerang,
        TimeKind.stutter,
      ]) {
        final map = _map([_layer(3000, 3900, edit: TimeEdit.defaults(kind))]);
        expect(_spans(map.project([roll])), [(1000, 2680)], reason: kind.name);
        expect(map.timelineSpans(roll), hasLength(1), reason: kind.name);
      }
    },
  );

  test('a censor beep covers the same footage as the word it hides', () {
    final beep = Caption(
      id: 9,
      text: 'Censor beep',
      start: _ms(4000),
      end: _ms(4600),
      soundId: SoundSource.censorId,
      soundDuration: _ms(600),
      duck: 1,
    );
    final word = _layer(4000, 4600);
    for (final kind in [
      TimeKind.slowMotion,
      TimeKind.speedUp,
      TimeKind.replay,
      TimeKind.reverse,
      TimeKind.boomerang,
    ]) {
      final map = TimeMap(
        layers: [_layer(3800, 5050, edit: TimeEdit.defaults(kind))],
        start: Duration.zero,
        end: _ms(10000),
        sourceFrame: testSourceFrame,
      );
      final cues = map.project([beep]);
      expect(_spans(cues), _spans(map.project([word])), reason: kind.name);
      for (final cue in cues) {
        expect(cue.validSound, isTrue, reason: kind.name);
        expect(cue.soundDuration, cue.end - cue.start, reason: kind.name);
      }
    }
    // The beep keeps sounding through a pause inside the word and covers
    // the rest of the word after the hold.
    final pause = TimeMap(
      layers: [
        _layer(
          4300,
          4301,
          edit: TimeEdit(kind: TimeKind.pause, hold: _ms(2000)),
        ),
      ],
      start: Duration.zero,
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    );
    expect(_spans(pause.project([beep])), [(4000, 6600)]);
    // An ordinary sound effect still keeps its own length.
    final slow = TimeMap(
      layers: [
        _layer(3800, 5050, edit: TimeEdit.defaults(TimeKind.slowMotion)),
      ],
      start: Duration.zero,
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    );
    expect(_spans(slow.project([_layer(4000, 4600, sound: true)])), [
      (4200, 4800),
    ]);
  });

  test('a censor beep grouped with a time edit covers its footage in every '
      'pass', () {
    const group = 3;
    final beep = Caption(
      id: 9,
      text: 'Censor beep',
      start: _ms(4250),
      end: _ms(4750),
      soundId: SoundSource.censorId,
      soundDuration: _ms(500),
      duck: 1,
    );
    final word = _layer(4250, 4750);
    for (final kind in [
      TimeKind.replay,
      TimeKind.boomerang,
      TimeKind.stutter,
      TimeKind.reverse,
      TimeKind.slowMotion,
    ]) {
      final edit = _layer(4000, 5000, edit: TimeEdit.defaults(kind));
      final grouped = TimeMap(
        layers: [edit.copyWith(groupId: group, groupName: 'Bleep')],
        start: Duration.zero,
        end: _ms(10000),
        sourceFrame: testSourceFrame,
      );
      final alone = TimeMap(
        layers: [edit],
        start: Duration.zero,
        end: _ms(10000),
        sourceFrame: testSourceFrame,
      );
      final cues = grouped.project([
        beep.copyWith(groupId: group, groupName: 'Bleep'),
      ]);
      expect(_spans(cues), _spans(alone.project([word])), reason: kind.name);
      expect(_spans(cues), _spans(alone.project([beep])), reason: kind.name);
      expect(cues.every((cue) => cue.validSound), isTrue, reason: kind.name);
    }
  });

  test('a beep placed on the video never plays before the playhead and '
      'keeps its length', () {
    const frame = Duration(microseconds: 33334);
    const slack = Duration(microseconds: 20);
    const us = Duration(microseconds: 1);
    Caption edit(TimeKind kind, Duration from, int length, int id) => Caption(
      id: id,
      text: kind.label,
      start: from,
      end: kind == TimeKind.pause ? from + us : from + _ms(length),
      timing: TimeEdit.defaults(kind),
    );
    // Why a beep on [range] does not play from where its bar lands, moved
    // toward [direction] or added at [at], with all of its footage, or
    // null when it does.
    String? late(
      TimeMap map,
      ({Duration start, Duration end}) range,
      Duration at,
      int? direction,
    ) {
      final length = range.end - range.start;
      final heard = map.project([
        Caption(
          id: 9,
          text: 'Censor beep',
          start: range.start,
          end: range.end,
          soundId: SoundSource.censorId,
          soundDuration: length,
        ),
      ])..sort((x, y) => x.start.compareTo(y.start));
      // Where its bar lands. A new beep plays nothing across the playhead.
      // Earlier plays of a repeat end before it.
      final Duration? bar;
      if (direction == null) {
        final next = heard.where((h) => h.end > at + slack);
        bar = next.isEmpty || next.first.start < at - slack
            ? null
            : next.first.start;
      } else if (direction > 0) {
        bar = heard.where((h) => h.start >= at - slack).firstOrNull?.start;
      } else {
        bar = heard.where((h) => h.start <= at + slack).lastOrNull?.start;
      }
      if (bar == null) return 'plays at ${_spans(heard)}';
      final landed = bar;
      // All of its footage plays from its bar on.
      for (var k = 0; k < 4; k++) {
        final footage = range.start + length * ((k + .5) / 4);
        final shown = map.project([
          _layer(0, 1).copyWith(start: footage, end: footage + _ms(1)),
        ]);
        if (!shown.any((s) => s.start >= landed - slack)) {
          return 'plays $footage before its bar $landed';
        }
      }
      return null;
    }

    // Every kind of time edit before and after a backward play, short and
    // long, also cut off by the start or the end of the clip, or ending it
    // like a Boomerang at the end of the recording.
    final backward = [TimeKind.reverse, TimeKind.boomerang];
    final failures = <String>[];
    var fallbacks = 0;
    for (final (first, second) in {
      for (final kind in TimeKind.values) (kind, null),
      for (final kind in TimeKind.values)
        for (final other in backward) ...[(kind, other), (other, kind)],
    }) {
      for (final a in [300, 1500]) {
        for (final b in second == null ? [0] : [300, 1500]) {
          final one = edit(first, _ms(2000), a, 1);
          final layers = [one, if (second != null) edit(second, one.end, b, 2)];
          for (final cut in [
            (start: _ms(1000), end: _ms(9000)),
            (start: _ms(2000 + a ~/ 2), end: _ms(9000)),
            (start: _ms(1000), end: layers.last.end),
            if (second != null)
              (start: _ms(1000), end: layers.last.start + _ms(b ~/ 2)),
          ]) {
            final map = TimeMap(
              layers: layers,
              start: cut.start,
              end: cut.end,
              sourceFrame: testSourceFrame,
            );
            if (map.plan == null) continue;
            for (
              var position = cut.start;
              position < map.timelineEnd;
              position += _ms(40)
            ) {
              for (final length in [_ms(300), _ms(1000)]) {
                // Like a beep added at the playhead, moved toward the end of
                // the video or moved toward its start.
                for (final direction in [null, 1, -1]) {
                  final range = map.footageAt(
                    position,
                    length,
                    frame: frame,
                    direction: direction,
                  );
                  final at = position - map.start;
                  final what =
                      '$first $a ${second ?? ''} $b, cut ${cut.start}-'
                      '${cut.end}, at $at, $length, $direction: $range';
                  if (range.end - range.start != length) {
                    failures.add('$what keeps no length');
                    continue;
                  }
                  // A new beep gets footage that plays in the clip. Only
                  // after a still frame or edit that ends the clip does
                  // none play, and the editor then adds nothing.
                  if (direction == null && range.start >= cut.end) {
                    if (map.timeInsertionSource(position, frame: frame) <
                        cut.end) {
                      failures.add('$what plays nowhere');
                    }
                    continue;
                  }
                  // Footage past the end of the clip never plays.
                  if (range.end > cut.end) continue;
                  final problem = late(map, range, at, direction);
                  if (problem == null) continue;
                  // Where no other footage of the clip can play whole from
                  // the playhead on, such as late in a Boomerang that ends
                  // the clip, a new beep on a backward play still ends on
                  // the frame at the playhead, so it plays from there.
                  final shown = map.timelineSource(position);
                  final mirror =
                      direction == null &&
                      map.playsBackward(position) &&
                      (range.end - shown - us).abs() <= us;
                  // Other footage is neither that of the backward play nor
                  // what a Freeze & Skip holds silently.
                  final taken = [
                    for (final l in layers)
                      if (l.start <= shown && shown < l.end ||
                          l.timing!.kind == TimeKind.freezeFrame)
                        l,
                  ];
                  var room = false;
                  for (
                    var from = cut.start;
                    mirror && !room && from + length <= cut.end;
                    from += _ms(20)
                  ) {
                    final other = (start: from, end: from + length);
                    room =
                        taken.every(
                          (l) => other.start >= l.end || other.end <= l.start,
                        ) &&
                        late(map, other, at, null) == null;
                  }
                  if (mirror && !room) {
                    fallbacks++;
                  } else {
                    failures.add('$what $problem');
                  }
                }
              }
            }
          }
        }
      }
    }
    expect(failures, isEmpty);
    expect(fallbacks, isPositive);
  });

  test('layers on footage skipped by a Freeze Frame appear on the hold', () {
    final map = _map([
      _layer(2000, 2500, edit: TimeEdit.defaults(TimeKind.freezeFrame)),
    ]);
    final flash = _layer(2100, 2450);
    expect(_spans(map.project([flash])), [(1200, 1900)]);
    final bar = map.timelineSpans(flash).single;
    expect((bar.start, bar.end), (_ms(2200), _ms(2900)));
    expect(map.includes(flash), isTrue);
    expect(_spans(map.project([_layer(2100, 2300, sound: true)])), [
      (1200, 1400),
    ]);
  });

  test('ungrouping a freeze preset keeps every member playing', () {
    SoundSource sound(String id, int ms) => SoundSource(
      id: id,
      label: id,
      category: 'test',
      samples: Int16List(96 * ms),
    );
    final preset = FunPreset.builtIns({
      'crack': sound('crack', 400),
      'trombone': sound('trombone', 2150),
    }).firstWhere((p) => p.id == 'directed-by');
    final placed = preset.place(
      position: _ms(1000),
      timeline: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: _ms(10000),
        sourceFrame: testSourceFrame,
      ),
    );
    var id = 1;
    final grouped = [
      for (final layer in placed.layers)
        layer.copyWith(id: id++, groupId: 7, groupName: preset.name),
    ];
    final ungrouped = [
      for (final layer in grouped) layer.copyWith(clearGroup: true),
    ];
    Set<String> played(List<Caption> layers) => TimeMap(
      layers: layers,
      start: Duration.zero,
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    ).project(layers).map((l) => l.text).toSet();
    expect(played(grouped), hasLength(placed.layers.length - 1));
    expect(played(ungrouped), played(grouped));
  });

  test('trimming into a grouped Replay keeps each member on its play', () {
    const group = 7;
    final replay = Caption(
      id: 1,
      text: 'Replay',
      start: _ms(4000),
      end: _ms(5200),
      timing: TimeEdit.defaults(TimeKind.replay),
      groupId: group,
    );
    // The second half of the recipe: the whole second play.
    final title = _layer(4600, 5200, group: group);
    TimeMap cut(int start, int end) => TimeMap(
      layers: [replay],
      start: _ms(start),
      end: _ms(end),
      sourceFrame: testSourceFrame,
    );
    expect(_spans(cut(0, 10000).project([title])), [(5200, 6400)]);
    // The cut removes 0.3 s from each play. The title still starts with
    // the second play.
    final late = cut(4300, 10000);
    expect(late.plan!.passes[1].start, _ms(900));
    expect(_spans(late.project([title])), [(900, 1800)]);
    final early = cut(0, 4900);
    expect(early.plan!.passes[2].start, _ms(4900));
    expect(_spans(early.project([title])), [(4900, 5800)]);
    // Members read their timestamps as progress through the whole
    // performance. 4.0-4.15 s is the first 0.3 s of the first play, which
    // the cut removed, so it disappears.
    final hidden = _layer(4000, 4150, group: group);
    expect(late.project([hidden]), isEmpty);
    expect(late.includes(hidden), isFalse);
    // 4.0-4.25 s reaches 0.2 s past the new start of the first play.
    expect(_spans(late.project([_layer(4000, 4250, group: group)])), [
      (0, 200),
    ]);
    // An end inside the first half of the repeat keeps the title on what
    // remains of the second play, without a jump at 4.6 s.
    for (final (end, expected) in [
      (4500, (4500, 5000)),
      (4600, (4600, 5200)),
      (4601, (4601, 5202)),
    ]) {
      final map = cut(0, end);
      expect(_spans(map.project([title])), [expected], reason: '$end');
      expect(map.includes(title), isTrue, reason: '$end');
    }
  });

  test('a typed trim inside a repeat keeps preset members on their play', () {
    SoundSource sound(String id, int ms) => SoundSource(
      id: id,
      label: id,
      category: 'test',
      samples: Int16List(96 * ms),
    );
    final presets = FunPreset.builtIns({
      'zip': sound('zip', 300),
      'pop': sound('pop', 200),
    });
    List<Caption> placed(String id) {
      final preset = presets.firstWhere((p) => p.id == id);
      var next = 1;
      return [
        for (final layer
            in preset
                .place(
                  position: _ms(4000),
                  timeline: TimeMap(
                    layers: const [],
                    start: Duration.zero,
                    end: _ms(12000),
                    sourceFrame: testSourceFrame,
                  ),
                )
                .layers)
          layer.copyWith(id: next++, groupId: 7, groupName: preset.name),
      ];
    }

    // What plays, by member, and whether each member counts as in the cut.
    Map<String, List<(int, int)>> play(
      List<Caption> layers,
      int start,
      int end,
    ) {
      final map = TimeMap(
        layers: layers,
        start: _ms(start),
        end: _ms(end),
        sourceFrame: testSourceFrame,
      );
      final result = <String, List<(int, int)>>{};
      for (final layer in layers.where((l) => !l.isTime)) {
        final name = layer.isSound
            ? layer.soundId!
            : layer.isEffect
            ? 'zoom ${layer.start.inMilliseconds}'
            : layer.text;
        final spans = _spans(map.project([layer]));
        expect(map.includes(layer), spans.isNotEmpty, reason: name);
        result.update(name, (l) => [...l, ...spans], ifAbsent: () => spans);
      }
      return result;
    }

    // Instant Replay: two plays of 4.0-5.2 s. The title and the zoom are
    // the whole second play, the zip fires on 5.0 s in the first play.
    final instant = placed('instant-replay');
    for (final end in [4200, 4500, 4600, 4601]) {
      final second = (end, end + (end - 4000));
      final plays = play(instant, 0, end);
      expect(plays['REPLAY'], [second], reason: '$end');
      expect(plays['zoom 4600'], [second], reason: '$end');
      // The zip's frame was cut away, so it does not fire.
      expect(plays['zip'], isEmpty, reason: '$end');
    }
    expect(play(instant, 0, 5001)['zip'], [(5000, 5300)]);
    final late = play(instant, 4300, 12000);
    expect(late['REPLAY'], [(900, 1800)]);
    expect(late['zip'], [(700, 1000)]);

    // What just happened?: three plays of 4.0-4.9 s, one caption each.
    final what = placed('what-just-happened');
    final short = play(what, 0, 4200);
    expect(short['WAIT.'], [(4000, 4200)]);
    expect(short['WHAT JUST'], [(4200, 4400)]);
    expect(short['HAPPENED?!'], [(4400, 4600)]);
    expect(short['zoom 4300'], [(4200, 4400)]);
    expect(short['zoom 4600'], [(4400, 4600)]);
    expect(short['pop'], [(4000, 4200), (4200, 4400), (4400, 4600)]);
    final trimmed = play(what, 4350, 12000);
    expect(trimmed['WAIT.'], [(0, 550)]);
    expect(trimmed['WHAT JUST'], [(550, 1100)]);
    expect(trimmed['HAPPENED?!'], [(1100, 1650)]);
    // Each pop is on the first frame of its play, which the cut removed.
    expect(trimmed['pop'], isEmpty);
  });

  test('trimming a grouped ramp keeps its title and only the cues whose '
      'first frame survives', () {
    const ramp = TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 1.5);
    // The ramp lasts four seconds. At 1 s and 3 s of playback it has
    // consumed 625 ms and 2625 ms of footage respectively.
    final map = TimeMap(
      layers: [_layer(1000, 5000, edit: ramp, group: 7)],
      start: _ms(1625),
      end: _ms(3625),
      sourceFrame: testSourceFrame,
    );
    final title = _layer(2000, 4000, group: 7);
    final cue = _layer(2000, 2300, group: 7, sound: true);
    final early = _layer(1900, 2200, group: 7, sound: true);
    expect(map.includes(early), isFalse);
    expect(map.includes(cue), isTrue);
    expect(_spans(map.project([title, cue, early])), [(0, 2000), (0, 300)]);
    expect(_spans(map.timelineSpans(title)), [(1625, 3625)]);
  });

  test('trimming into a grouped Freeze Frame keeps members on the hold', () {
    const group = 7;
    final freeze = Caption(
      id: 1,
      text: 'Freeze',
      start: _ms(1000),
      end: _ms(3450),
      timing: const TimeEdit(
        kind: TimeKind.freezeFrame,
        hold: Duration(milliseconds: 3100),
      ),
      groupId: group,
    );
    final credit = _layer(1490, 3350, group: group);
    final whole = TimeMap(
      layers: [freeze],
      start: Duration.zero,
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    );
    final trimmed = TimeMap(
      layers: [freeze],
      start: _ms(2000),
      end: _ms(10000),
      sourceFrame: testSourceFrame,
    );
    final before = whole.project([credit]).single;
    final after = trimmed.project([credit]).single;
    final hold = whole.plan!.passes[1].start;
    expect(after.start, before.start - hold);
    expect(after.end, before.end - hold);
  });

  test('new layers at the end of the result keep a useful length', () {
    final map = _map([
      _layer(3000, 4000, edit: TimeEdit.defaults(TimeKind.slowMotion)),
    ]);
    expect(map.timelineEnd, _ms(6000));
    // The playhead rests on the last 30 fps frame after playback.
    final last = map.timelineEnd - const Duration(microseconds: 33334);
    expect(map.visualInsertionRange(last, _ms(2000)), (
      start: _ms(4000),
      end: _ms(6000),
    ));
    expect(map.insertionRange(last, _ms(1500)), (
      start: _ms(4500),
      end: _ms(6000),
    ));
    // A short sound that still fits starts at the playhead.
    expect(map.insertionRange(last, _ms(20)).start, last);
    // On the last frame of a hold, a caption covers the hold instead.
    final pause = _map([
      _layer(2000, 2001, edit: TimeEdit.defaults(TimeKind.pause)),
    ]);
    expect(
      pause.visualInsertionRange(
        _ms(3000) - const Duration(microseconds: 33334),
        _ms(2000),
      ),
      (start: _ms(2000), end: _ms(3000)),
    );
  });

  test('the playhead keeps its play when another edit changes', () {
    final replay = _layer(2000, 3000, edit: TimeEdit.defaults(TimeKind.replay));
    final slow = _layer(
      4000,
      4500,
      edit: TimeEdit.defaults(TimeKind.slowMotion),
    );
    final early = _layer(
      1200,
      1400,
      edit: TimeEdit.defaults(TimeKind.slowMotion),
    );
    final before = _map([early, replay, slow]);
    // Second play of the replay, 0.5 s into it.
    final second = before.plan!.passes[4];
    expect(second.from, _ms(1000));
    final output = second.start + _ms(500);
    // Removing a later edit keeps the result time.
    expect(_map([early, replay]).remapOutput(before, output), output);
    // Removing an earlier edit keeps the second play, 0.2 s sooner.
    expect(_map([replay, slow]).remapOutput(before, output), output - _ms(200));
    // Without the replay the frame has only one play.
    expect(_map([early, slow]).remapOutput(before, output), isNull);
    // The middle of a hold keeps its elapsed time.
    final pause = _layer(2000, 2001, edit: TimeEdit.defaults(TimeKind.pause));
    final held = _map([pause, slow]);
    expect(held.plan!.passes[1].freeze, isTrue);
    expect(_map([pause]).remapOutput(held, _ms(1500)), _ms(1500));
    expect(_map([early, pause]).remapOutput(held, _ms(1500)), _ms(1700));
  });

  test('the preview resumes on the same play, or else on the first one', () {
    final replay = _layer(2000, 3000, edit: TimeEdit.defaults(TimeKind.replay));
    final slow = _layer(
      4000,
      4500,
      edit: TimeEdit.defaults(TimeKind.slowMotion),
    );
    final before = _map([replay, slow]);
    // 0.5 s into the second play shows the recording at 2.5 s.
    final output = before.plan!.passes[2].start + _ms(500);
    final source = before.timelineSource(before.start + output);
    expect(source, _ms(2500));
    // Undo of the Slow Motion keeps the second play.
    expect(_map([replay]).resumeOutput(before, output, source), output);
    // Without the Replay, the frame plays once.
    final plain = _map([slow]);
    expect(plain.resumeOutput(before, output, source), plain.outputAt(source));
    // A preview that was not edited starts from the frame.
    expect(
      _map([replay]).resumeOutput(null, output, source),
      _map([replay]).outputAt(source),
    );
  });

  test('edit passes, layers and effects switch on the same export frame', () {
    // A 144 fps recording paused on source frame 145, exported at 60 fps.
    const sourceFps = 144.0;
    const fps = 60.0;
    final at = Duration(microseconds: (145 * 1000000 / sourceFps).round());
    final pause = Caption(
      id: 1,
      text: 'Pause',
      start: at,
      end: at + TimeKind.pause.duration,
      timing: const TimeEdit(kind: TimeKind.pause, hold: Duration(seconds: 1)),
    );
    final map = TimeMap(
      layers: [pause],
      start: Duration.zero,
      end: const Duration(seconds: 10),
      sourceFrame: testSourceFrame,
    );
    final hold = map.plan!.passes[1];
    final range = map.visualInsertionRange(
      map.start + hold.start,
      const Duration(seconds: 3),
    );
    expect(range.end, map.start + hold.end);
    final caption = map.project([
      Caption(
        id: 2,
        text: 'Wait for it',
        start: range.start,
        end: range.end,
        outputTime: true,
      ),
    ]).single;
    final graph = TimeFilters(map.plan!)
        .prepareVideo('60', fps, pixels: 1080 * 1920, sourceFps: sourceFps)
        .graph;
    final starts = _passFrames(graph);
    expect(starts, hasLength(4));
    final overlay = FrameGrid(
      Duration.zero,
      map.duration,
      fps,
    ).span(caption.start, caption.end)!;
    expect((overlay.first, overlay.end), (starts[1], starts[2]));
    // The preview clock places the same pass edges on its own grid. The
    // pause freezes the frame on screen at its start, so the footage moves
    // up to the frame before the hold, stops for the whole hold and moves
    // on at its end, without skipping or repeating a recording frame.
    final clock = PlaybackClock(map, fps);
    final held = clock.sample(starts[1]).index;
    expect(clock.sample(starts[1] - 2).index, held - 1);
    for (var i = starts[1] - 1; i < starts[2]; i++) {
      expect(clock.sample(i).index, held, reason: 'Output frame $i');
    }
    expect(clock.sample(starts[2]).index, held + 1);
  });

  test('pass edges match layer edges at fractional output phases', () {
    for (final fps in [30.0, 59.94, 60.0]) {
      for (var shift = 0; shift < 40; shift++) {
        final from = 1000 + shift * 7;
        final map = TimeMap(
          layers: [
            _layer(
              from,
              from + 1,
              edit: TimeEdit(kind: TimeKind.pause, hold: _ms(503 + shift)),
            ),
            _layer(
              from + 400,
              from + 900,
              edit: TimeEdit.defaults(TimeKind.slowMotion),
            ),
          ],
          start: Duration.zero,
          end: _ms(4000),
          sourceFrame: testSourceFrame,
        );
        final graph = TimeFilters(map.plan!)
            .prepareVideo('$fps', fps, pixels: 320 * 180)
            .graph;
        final grid = FrameGrid(Duration.zero, map.duration, fps);
        final starts = _passFrames(graph);
        final passes = map.plan!.passes;
        expect(starts, hasLength(passes.length + 1));
        for (final (i, pass) in passes.indexed) {
          expect(
            starts[i],
            grid.boundary(pass.start),
            reason: '$fps fps, shift $shift, pass $i',
          );
        }
      }
    }
  });

  test('expensive frame reordering uses one scratch copy and ordinary clips stay in memory', () {
    final map = _map([
      _layer(2000, 3000, edit: TimeEdit.defaults(TimeKind.boomerang)),
    ]);
    final filters = TimeFilters(map.plan!);
    expect(
      filters.video('60', 60, pixels: 960 * 540),
      isNot(contains('pamloop')),
    );
    final graph = filters.video('60', 60, pixels: 3840 * 2160);
    expect(graph, contains('pamloop=slot=1:plays=3:backwards=2'));
    expect('pamloop'.allMatches(graph), hasLength(1));
  });

  test('disk backed repeats give every play the frames the preview shows', () {
    // A repeat that ends the cut. Its plays can differ by a frame while the
    // total still equals the source length times the plays.
    final cases = [
      for (final fps in [30.0, 60.0])
        for (final kind in [TimeKind.replay, TimeKind.boomerang])
          for (final plays in kind == TimeKind.replay ? [2, 3] : [3])
            for (var ms = 700; ms <= 1500; ms += 7) (fps, kind, plays, ms),
      (30.0, TimeKind.replay, 3, 803),
    ];
    var looped = 0, uneven = 0;
    for (final (fps, kind, plays, ms) in cases) {
      final reason = '${kind.name} x$plays, $ms ms at $fps fps';
      final map = TimeMap(
        layers: [
          _layer(
            0,
            ms,
            edit: TimeEdit(kind: kind, repeats: plays),
          ),
        ],
        start: Duration.zero,
        end: _ms(ms),
        sourceFrame: testSourceFrame,
      );
      final passes = map.plan!.passes;
      final grid = FrameGrid(Duration.zero, map.duration, fps);
      final spans = [
        for (final pass in passes)
          grid.boundary(pass.end) - grid.boundary(pass.start),
      ];
      final graph = TimeFilters(map.plan!)
          .video('$fps', fps, pixels: 3840 * 2160);
      final loop = RegExp(
        r'trim=start_frame=(\d+):end_frame=(\d+),'
        r'pamloop=slot=0:plays=(\d+):backwards=\d+,setpts=N'
        r"(?:,tpad=stop_mode=clone:stop=1,setpts='ceil\(([^']*)\))?",
      ).firstMatch(graph);
      // Shorter intervals stay in memory and retime each pass on its own.
      if (loop == null) continue;
      looped++;
      final length = int.parse(loop[2]!) - int.parse(loop[1]!);
      expect(int.parse(loop[3]!), passes.length, reason: reason);
      final retime = loop[4];
      if (spans.every((span) => span == length)) {
        expect(retime, isNull, reason: reason);
        continue;
      }
      uneven++;
      // Each play is stretched or squeezed onto its own output span.
      expect(retime, isNotNull, reason: reason);
      expect(
        [
          for (final term in RegExp(
            r'clip\(N-\d+,0,(\d+)\)\*(\d+)/(\d+)',
          ).allMatches(retime!))
            (int.parse(term[1]!), int.parse(term[2]!), int.parse(term[3]!)),
        ],
        [for (final span in spans) (length, span, length)],
        reason: reason,
      );
    }
    expect(looped, greaterThan(cases.length ~/ 2));
    expect(uneven, greaterThan(0));
    // The case the preview clock shows as 25, 24 and 23 frames.
    final graph = TimeFilters(
      TimeMap(
        layers: [
          _layer(
            0,
            803,
            edit: const TimeEdit(kind: TimeKind.replay, repeats: 3),
          ),
        ],
        start: Duration.zero,
        end: _ms(803),
        sourceFrame: testSourceFrame,
      ).plan!,
    ).video('30', 30, pixels: 3840 * 2160);
    expect(
      graph,
      contains(
        "setpts='ceil(clip(N-0,0,24)*25/24+clip(N-24,0,24)*24/24"
        "+clip(N-48,0,24)*23/24-0.000001)'",
      ),
    );
  });

  test('a frame step on the edited playhead shows the next result frame', () {
    const fps = 30.0;
    // A dragged trim start lands on an arbitrary microsecond.
    final map = TimeMap(
      layers: [
        _layer(74000, 76000, edit: TimeEdit.defaults(TimeKind.slowMotion)),
      ],
      start: const Duration(microseconds: 72012300),
      end: _ms(80000),
      sourceFrame: testSourceFrame,
    );
    final clock = PlaybackClock(map, fps);
    for (final frame in [0, 12, 90]) {
      final position = map.start + clock.timeAt(frame);
      final next = map.stepFrame(position, fps, 1);
      expect(clock.indexAt(next - map.start), frame + 1, reason: '$frame');
      final back = map.stepFrame(next, fps, -1);
      expect(clock.indexAt(back - map.start), frame, reason: '$frame');
    }
    // The margins keep the recording's own frames.
    expect(
      map.stepFrame(_ms(1000), fps, 1),
      const Duration(microseconds: 1033333),
    );
    expect(
      map.stepFrame(map.timelineEnd, fps, 1) - map.timelineEnd,
      const Duration(microseconds: 33333),
    );
  });

  test('every keyboard step of the trim end changes the edited clip', () {
    final freeze = _layer(
      10000,
      10500,
      edit: TimeEdit.defaults(TimeKind.freezeFrame),
    );
    Duration ending(Duration end) => TimeMap(
      layers: [freeze],
      start: Duration.zero,
      end: end,
      sourceFrame: testSourceFrame,
    ).timelineEnd;
    var end = _ms(10200);
    final results = [ending(end)];
    for (var i = 0; i < 4; i++) {
      final next = stepTrimEdge(
        [freeze],
        start: Duration.zero,
        end: end,
        endEdge: true,
        direction: -1,
        frameRate: 30,
        bounds: (min: _ms(1000), max: _ms(60000)),
      );
      expect(next, isNotNull);
      end = next!;
      results.add(ending(end));
    }
    // The first press removes the whole hold, then each press is a frame.
    expect(results.first, _ms(11000));
    expect(results[1], _ms(10000));
    for (var i = 1; i < results.length; i++) {
      expect(results[i], lessThan(results[i - 1]));
    }
    expect(results[1] - results[2], const Duration(microseconds: 33333));
    // Stepping forward again brings the freeze back in one press.
    final back = stepTrimEdge(
      [freeze],
      start: Duration.zero,
      end: _ms(10000),
      endEdge: true,
      direction: 1,
      frameRate: 30,
      bounds: (min: _ms(1000), max: _ms(60000)),
    );
    expect(ending(back!), _ms(11000));
    // An edge on its limit cannot move.
    expect(
      stepTrimEdge(
        [freeze],
        start: Duration.zero,
        end: _ms(60000),
        endEdge: true,
        direction: 1,
        frameRate: 30,
        bounds: (min: _ms(1000), max: _ms(60000)),
      ),
      isNull,
    );
  });

  test('keyboard steps bring an edit just outside the cut back whole', () {
    // A 12 s recording at 30 fps. The editor steps every key through
    // timelineKeyStep, also when no time edit is left in the cut.
    const frame = Duration(microseconds: 33333);
    const twelve = Duration(seconds: 12);
    Duration? step(
      List<Caption> layers, {
      required Duration start,
      required Duration end,
      required bool endEdge,
      required int direction,
    }) => timelineKeyStep(
      endEdge ? TimelineTarget.end : TimelineTarget.start,
      direction,
      ruler: TimeMap(
        layers: layers,
        start: start,
        end: end,
        sourceFrame: testSourceFrame,
      ),
      duration: twelve,
      minimumRange: const Duration(seconds: 1),
      playhead: Duration.zero,
      frameRate: 30,
    );
    bool planned(List<Caption> layers, Duration start, Duration end) =>
        TimeMap(
          layers: layers,
          start: start,
          end: end,
          sourceFrame: testSourceFrame,
        ).plan !=
        null;

    // The only Replay at 10-11.2 s and the end at 11.2 s.
    final replay = [
      _layer(10000, 11200, edit: TimeEdit.defaults(TimeKind.replay)),
    ];
    var end = step(
      replay,
      start: Duration.zero,
      end: _ms(11200),
      endEdge: true,
      direction: -1,
    )!;
    expect(end, _ms(10000));
    expect(planned(replay, Duration.zero, end), isFalse);
    end = step(
      replay,
      start: Duration.zero,
      end: end,
      endEdge: true,
      direction: 1,
    )!;
    expect(end, _ms(11200));

    // Approaching from outside: plain frames, then the whole repeat.
    end = _ms(9900);
    final ends = <Duration>[];
    for (var i = 0; i < 4; i++) {
      end = step(
        replay,
        start: Duration.zero,
        end: end,
        endEdge: true,
        direction: 1,
      )!;
      ends.add(end);
    }
    expect(ends.take(3).map((e) => (e - _ms(9900)).inMicroseconds), [
      frame.inMicroseconds,
      2 * frame.inMicroseconds + 1,
      3 * frame.inMicroseconds + 1,
    ]);
    expect(ends.last, _ms(11200));

    // Freeze & Skip at 10-10.5 s leaves and returns in one press each.
    final freeze = [
      _layer(10000, 10500, edit: TimeEdit.defaults(TimeKind.freezeFrame)),
    ];
    end = step(
      freeze,
      start: Duration.zero,
      end: _ms(10500),
      endEdge: true,
      direction: -1,
    )!;
    expect(end, _ms(10000));
    expect(
      step(freeze, start: Duration.zero, end: end, endEdge: true, direction: 1),
      _ms(10500),
    );

    // The start edge with a Replay at 1-2.2 s.
    final early = [
      _layer(1000, 2200, edit: TimeEdit.defaults(TimeKind.replay)),
    ];
    final start = step(
      early,
      start: _ms(1000),
      end: twelve,
      endEdge: false,
      direction: 1,
    )!;
    expect(start, _ms(2200));
    expect(planned(early, start, twelve), isFalse);
    expect(
      step(early, start: start, end: twelve, endEdge: false, direction: -1),
      _ms(1000),
    );
  });

  test('the shortest clip moves a dragged trim edge out of a repeat', () {
    // A Replay at 6-7.2 s ends the cut, which plays it at 6-8.4 s on the
    // ruler. A clip needs 100 ms.
    final replay = [
      _layer(6000, 7200, edit: TimeEdit.defaults(TimeKind.replay)),
    ];
    final map = TimeMap(
      layers: replay,
      start: Duration.zero,
      end: _ms(7200),
      sourceFrame: testSourceFrame,
    );
    expect(map.timelineEnd, _ms(8400));
    // The start dragged far right snaps to the end of the Replay, which the
    // shortest clip does not allow. It stops at the Replay's start instead
    // of inside it, on the ruler and in the cut.
    expect(map.timelinePosition(map.trimSource(_ms(8300))), _ms(8400));
    expect(
      map.timelinePosition(
        trimEdgeAt(
          TimelineTarget.start,
          _ms(8300),
          ruler: map,
          duration: _ms(7200),
          minimumRange: _ms(100),
        ),
      ),
      _ms(6000),
    );
    expect(
      clampTrimEdge(
        replay,
        _ms(7200),
        bounds: (min: Duration.zero, max: _ms(7100)),
      ),
      _ms(6000),
    );
    // The end, held 100 ms after a start at the Replay's start, keeps the
    // whole Replay.
    final early = TimeMap(
      layers: replay,
      start: _ms(6000),
      end: _ms(12000),
      sourceFrame: testSourceFrame,
    );
    expect(
      early.timelinePosition(
        trimEdgeAt(
          TimelineTarget.end,
          _ms(6050),
          ruler: early,
          duration: _ms(12000),
          minimumRange: _ms(100),
        ),
      ),
      _ms(8400),
    );
    expect(
      clampTrimEdge(
        replay,
        _ms(6000),
        bounds: (min: _ms(6100), max: _ms(12000)),
      ),
      _ms(7200),
    );
    // Without a repeat in the way, the limits apply as they are.
    expect(
      clampTrimEdge(
        replay,
        _ms(5000),
        bounds: (min: Duration.zero, max: _ms(4000)),
      ),
      _ms(4000),
    );
    expect(
      map.timelinePosition(
        trimEdgeAt(
          TimelineTarget.start,
          _ms(5000),
          ruler: map,
          duration: _ms(7200),
          minimumRange: _ms(3200),
        ),
      ),
      _ms(4000),
    );
  });

  test('a dragged trim edge keeps the shortest clip in recording time', () {
    // A clip needs 100 ms of the recording, however long it plays. The
    // handle shows where trimEdgeAt sets the cut, and so does the release.
    const minimum = Duration(milliseconds: 100);
    const duration = Duration(seconds: 12);
    Duration edge(TimelineTarget target, Duration position, TimeMap ruler) =>
        trimEdgeAt(
          target,
          position,
          ruler: ruler,
          duration: duration,
          minimumRange: minimum,
        );
    // A Replay at 2.0-2.08 s and a Reverse at 2.08-2.15 s in a cut of
    // 1.99-2.2 s. The end stops 100 ms of recording after the start, which
    // is inside the Reverse, so the cut keeps the whole Reverse.
    final repeats = [
      _layer(2000, 2080, edit: TimeEdit.defaults(TimeKind.replay)),
      _layer(2080, 2150, edit: TimeEdit.defaults(TimeKind.reverse)),
    ];
    final cut = TimeMap(
      layers: repeats,
      start: _ms(1990),
      end: _ms(2200),
      sourceFrame: testSourceFrame,
    );
    expect(edge(TimelineTarget.end, Duration.zero, cut), _ms(2150));
    // Every kind of time edit across the limit of either edge.
    for (final kind in TimeKind.values) {
      final whole = switch (kind) {
        TimeKind.slowMotion || TimeKind.speedUp || TimeKind.speedRamp => false,
        _ => true,
      };
      for (final (start, end) in [(2010, 3500), (1000, 2990), (2000, 2210)]) {
        for (final target in [TimelineTarget.start, TimelineTarget.end]) {
          final isEnd = target == TimelineTarget.end;
          final limit = isEnd ? start + 100 : end - 100;
          for (var from = limit - 160; from <= limit + 20; from += 20) {
            final to = kind == TimeKind.pause ? from : from + 150;
            if (from < start || to > end) continue;
            final layers = [
              Caption(
                id: 1,
                text: 'Cue',
                start: _ms(from),
                end: kind == TimeKind.pause
                    ? _ms(from) + TimeKind.pause.duration
                    : _ms(to),
                timing: TimeEdit.defaults(kind),
              ),
            ];
            final ruler = TimeMap(
              layers: layers,
              start: _ms(start),
              end: _ms(end),
              sourceFrame: testSourceFrame,
            );
            final reason = '${kind.label} at $from-$to ms, cut $start-$end ms';
            final near = ruler.timelinePosition(_ms(limit));
            for (final position in [
              Duration.zero,
              for (var step = -60; step <= 60; step += 3) near + _ms(step),
              ruler.timelinePosition(_ms(from)),
              ruler.timelinePosition(_ms(to)),
              duration + (ruler.timelineEnd - ruler.end),
            ]) {
              final landed = edge(target, position, ruler);
              final why = '$reason, $target at $position';
              // At least the shortest clip, never inside a hold or repeat.
              expect(
                isEnd ? landed - ruler.start : ruler.end - landed,
                greaterThanOrEqualTo(minimum),
                reason: why,
              );
              expect(
                landed >= Duration.zero && landed <= duration,
                isTrue,
                reason: why,
              );
              if (whole) {
                expect(
                  landed <= layers.single.start || landed >= layers.single.end,
                  isTrue,
                  reason: why,
                );
              }
              // The new cut ends or starts exactly there.
              final next = TimeMap(
                layers: layers,
                start: isEnd ? ruler.start : landed,
                end: isEnd ? landed : ruler.end,
                sourceFrame: testSourceFrame,
              );
              expect(
                isEnd
                    ? next.trimSource(next.timelineEnd, end: true)
                    : next.trimSource(next.start),
                landed,
                reason: why,
              );
            }
          }
        }
      }
    }
  });

  test('a trim handle dragged into the margins never stops inside a hold or '
      'repeat there', () {
    // The margins show the recording without its time edits. An edit just
    // outside the cut of 1-4 s still plays whole once the handle takes it
    // in: the handle goes to its nearer edge, and an end keeps a whole
    // hold, like a press of an arrow key skips the whole edit.
    Duration edge(TimelineTarget target, Duration position, TimeMap ruler) =>
        trimEdgeAt(
          target,
          position,
          ruler: ruler,
          duration: const Duration(seconds: 10),
          minimumRange: _ms(100),
        );
    for (final kind in TimeKind.values) {
      if (kind == TimeKind.pause) continue;
      final whole = switch (kind) {
        TimeKind.slowMotion || TimeKind.speedUp || TimeKind.speedRamp => false,
        _ => true,
      };
      final hold = kind == TimeKind.freezeFrame;
      for (final target in [TimelineTarget.start, TimelineTarget.end]) {
        final isEnd = target == TimelineTarget.end;
        // Right after the cut for the end handle, right before it for the
        // start handle.
        final edit = isEnd
            ? _layer(4000, 4600, edit: TimeEdit.defaults(kind))
            : _layer(400, 1000, edit: TimeEdit.defaults(kind));
        final ruler = TimeMap(
          layers: [edit],
          start: _ms(1000),
          end: _ms(4000),
          sourceFrame: testSourceFrame,
        );
        for (final (part, nearer) in [(.25, edit.start), (.75, edit.end)]) {
          final source = edit.start + (edit.end - edit.start) * part;
          final landed = edge(
            target,
            isEnd ? ruler.timelineEnd + source - ruler.end : source,
            ruler,
          );
          final reason = '${kind.label}, $target at $source';
          expect(
            landed,
            !whole
                ? source
                : hold && isEnd
                ? edit.end
                : nearer,
            reason: reason,
          );
        }
      }
    }
  });

  test('the shortest clip never stops a keyboard trim step inside a '
      'repeat', () {
    // The cut is exactly the Replay at 10-11.2 s, and a clip needs 100 ms.
    final replay = [
      _layer(10000, 11200, edit: TimeEdit.defaults(TimeKind.replay)),
    ];
    Duration? step(TimelineTarget target, int direction) => timelineKeyStep(
      target,
      direction,
      ruler: TimeMap(
        layers: replay,
        start: _ms(10000),
        end: _ms(11200),
        sourceFrame: testSourceFrame,
      ),
      duration: _ms(12000),
      minimumRange: _ms(100),
      playhead: Duration.zero,
      frameRate: 30,
    );
    // Neither edge can move into the Replay, so neither moves.
    expect(step(TimelineTarget.end, -1), isNull);
    expect(step(TimelineTarget.start, 1), isNull);
    // Away from the Replay the edges still move.
    expect(step(TimelineTarget.end, 1), stepTimelineFrame(_ms(11200), 30, 1));
    expect(
      step(TimelineTarget.start, -1),
      stepTimelineFrame(_ms(10000), 30, -1),
    );
  });

  test('the playhead key steps on the ruler it shows', () {
    const second = Duration(seconds: 1);
    Duration? step(List<Caption> layers, Duration playhead, int direction) =>
        timelineKeyStep(
          TimelineTarget.playhead,
          direction,
          ruler: TimeMap(
            layers: layers,
            start: _ms(1010),
            end: second * 9,
            sourceFrame: testSourceFrame,
          ),
          duration: second * 12,
          minimumRange: second,
          playhead: playhead,
          frameRate: 30,
        );
    // Without a time edit in the cut, on the recording's own frames.
    expect(step(const [], second * 5, 1), stepTimelineFrame(second * 5, 30, 1));
    expect(step(const [], second * 12, 1), isNull);
    expect(step(const [], Duration.zero, -1), isNull);
    // With one, on the edited clip's frames from the cut start.
    final slow = [
      _layer(6000, 7000, edit: TimeEdit.defaults(TimeKind.slowMotion)),
    ];
    expect(
      step(slow, second * 5, 1),
      _ms(1010) + stepTimelineFrame(_ms(3990), 30, 1),
    );
    // Counting from the cut start differs from the recording's frames here.
    expect(
      stepTimelineFrame(second * 5, 30, 1),
      isNot(_ms(1010) + stepTimelineFrame(_ms(3990), 30, 1)),
    );
    // The ruler ends a second later than the recording, after the Slow
    // Motion. The playhead stops at either end of it.
    expect(step(slow, second * 13, 1), isNull);
    expect(step(slow, second * 13, -1), stepTimelineFrame(second * 13, 30, -1));
    expect(step(slow, Duration.zero, -1), isNull);
    expect(
      step(slow, Duration.zero, 1),
      stepTimelineFrame(Duration.zero, 30, 1),
    );
  });

  test('the playhead steps back from a cut that starts with a Reverse', () {
    // The video starts on the last frame of the Reverse, which lies ahead
    // in the recording. Left still moves into the margin before the cut.
    final reverse = [
      _layer(5000, 6200, edit: TimeEdit.defaults(TimeKind.reverse)),
    ];
    final ruler = TimeMap(
      layers: reverse,
      start: _ms(5000),
      end: _ms(8000),
      sourceFrame: testSourceFrame,
    );
    Duration? step(Duration playhead, int direction) => timelineKeyStep(
      TimelineTarget.playhead,
      direction,
      ruler: ruler,
      duration: _ms(12000),
      minimumRange: _ms(100),
      playhead: playhead,
      frameRate: 30,
    );
    var playhead = _ms(5000);
    for (final expected in [4966667, 4933333, 4900000]) {
      playhead = step(playhead, -1)!;
      expect(playhead, Duration(microseconds: expected));
    }
    expect(step(_ms(5000), 1), stepTimelineFrame(_ms(5000), 30, 1));
    expect(
      ruler.stepFrame(_ms(5000), 30, -1),
      stepTimelineFrame(_ms(5000), 30, -1),
    );
  });

  test('the playhead key moves one frame across cut edges off the frame '
      'grid', () {
    // A dragged trim lands on any microsecond. A step from a margin used to
    // take the next frame of the recording into the cut, which jumped almost
    // a second over a Reverse that the cut starts or ends with.
    const fps = 30.0;
    final frame = stepTimelineFrame(Duration.zero, fps, 1);
    const tick = Duration(microseconds: 1);
    bool onGrid(Duration time) =>
        stepTimelineFrame(stepTimelineFrame(time, fps, -1), fps, 1) == time;
    for (final kind in TimeKind.values) {
      final length = kind == TimeKind.pause
          ? TimeKind.pause.duration
          : _ms(900);
      for (final (start, end) in [
        (2010000, 5010000),
        (2005000, 4990000),
        (2033333, 5049000),
        (2000000, 5020000),
      ]) {
        for (final first in [true, false]) {
          final from = first
              ? Duration(microseconds: start)
              : Duration(microseconds: end) - length;
          final edits = [
            Caption(
              id: 1,
              text: 'Cue',
              start: from,
              end: from + length,
              timing: TimeEdit.defaults(kind),
            ),
          ];
          final ruler = TimeMap(
            layers: edits,
            start: Duration(microseconds: start),
            end: Duration(microseconds: end),
            sourceFrame: testSourceFrame,
          );
          final low = ruler.start - _ms(200);
          final high = ruler.timelineEnd + _ms(200);
          for (final direction in [1, -1]) {
            final reason =
                '${kind.label} ${first ? 'starts' : 'ends'} the cut '
                '$start-$end, direction $direction';
            var playhead = direction > 0 ? low : high;
            final stops = <Duration>{};
            while (direction > 0 ? playhead < high : playhead > low) {
              final next = timelineKeyStep(
                TimelineTarget.playhead,
                direction,
                ruler: ruler,
                duration: const Duration(seconds: 12),
                minimumRange: _ms(100),
                playhead: playhead,
                frameRate: fps,
              )!;
              // One frame of the ruler at most, in the pressed direction.
              final moved = (next - playhead) * direction;
              expect(moved, greaterThan(Duration.zero), reason: reason);
              expect(moved, lessThanOrEqualTo(frame + tick), reason: reason);
              // On the edited clip's frames from the cut start, on the
              // recording's frames in the margins, or on a cut edge.
              final grid = next <= ruler.start
                  ? onGrid(next)
                  : next < ruler.timelineEnd
                  ? onGrid(next - ruler.start)
                  : onGrid(next - ruler.timelineEnd + ruler.end);
              expect(
                grid || next == ruler.start || next == ruler.timelineEnd,
                isTrue,
                reason: '$reason, at $next',
              );
              stops.add(next);
              playhead = next;
            }
            expect(
              stops,
              containsAll([ruler.start, ruler.timelineEnd]),
              reason: reason,
            );
          }
          // Selecting a bar can put the playhead a microsecond inside the
          // cut. A press toward the nearer edge stops there too.
          for (final (playhead, direction, edge) in [
            (ruler.start + tick, -1, ruler.start),
            (ruler.timelineEnd - tick, 1, ruler.timelineEnd),
          ]) {
            expect(
              timelineKeyStep(
                TimelineTarget.playhead,
                direction,
                ruler: ruler,
                duration: const Duration(seconds: 12),
                minimumRange: _ms(100),
                playhead: playhead,
                frameRate: fps,
              ),
              edge,
              reason:
                  '${kind.label} ${first ? 'starts' : 'ends'} the cut '
                  '$start-$end, from $playhead toward $direction',
            );
          }
        }
      }
    }
  });

  test('the playhead key rests on the end of the cut and goes on into the '
      'margin', () {
    // The edited preview has no frame at the end of the cut. It rests on its
    // last frame there and reports where that frame starts, which is earlier,
    // so a press onto the end would show the playhead move back. The end of
    // the cut belongs to the recording after it.
    const fps = 30.0;
    final layers = [
      _layer(2000, 3000, edit: TimeEdit.defaults(TimeKind.slowMotion)),
    ];
    for (final end in [5000, 5010, 5020, 5033]) {
      final map = TimeMap(
        layers: layers,
        start: _ms(1000),
        end: _ms(end),
        sourceFrame: testSourceFrame,
      );
      final clock = PlaybackClock(map, fps);
      Duration shown(Duration position) =>
          _shownPlayhead(map, clock, position, recording: _ms(8000));

      for (final direction in [1, -1]) {
        var playhead = map.timelineEnd + _ms(200) * -direction;
        final stops = <Duration>[];
        for (var press = 0; press < 12; press++) {
          final reason = 'cut end $end ms, press $press toward $direction';
          final next = timelineKeyStep(
            TimelineTarget.playhead,
            direction,
            ruler: map,
            duration: _ms(8000),
            minimumRange: _ms(100),
            playhead: playhead,
            frameRate: fps,
          )!;
          final now = shown(next);
          expect(now, next, reason: reason);
          expect(
            (now - playhead).inMicroseconds.sign,
            direction,
            reason: reason,
          );
          stops.add(now);
          playhead = now;
        }
        expect(stops, contains(map.timelineEnd), reason: 'cut end $end ms');
      }
    }
  });

  test('without a margin after the cut, the end of the ruler shows the last '
      'frame of the video', () {
    // An 8 s recording cut at 6-8 s ends with an edit over 7.4-8 s, so no
    // recording follows the cut. The recording's last frame, 239, would
    // show the first frame of a Reverse there. The edited clip shows its
    // own last frame instead, and the playhead rests on that frame, like at
    // the end of playback. A cut from 5.99 s makes the Reverse clip 2.01 s
    // long, so the frame grid has a step at 2 s, after that last frame.
    const fps = 30.0;
    const recording = Duration(seconds: 8);
    final frame = stepTimelineFrame(Duration.zero, fps, 1);
    const tick = Duration(microseconds: 1);
    for (final (kind, last, cut) in [
      (TimeKind.reverse, 222, 6000),
      (TimeKind.freezeFrame, 222, 6000),
      (TimeKind.boomerang, 239, 6000),
      (TimeKind.slowMotion, 239, 6000),
      for (final kind in TimeKind.values) (kind, null, 5990),
    ]) {
      final reason = '${kind.label} cut at $cut ms';
      final layers = [_layer(7400, 8000, edit: TimeEdit.defaults(kind))];
      final map = TimeMap(
        layers: layers,
        start: _ms(cut),
        end: recording,
        sourceFrame: testSourceFrame,
      );
      final clock = PlaybackClock(map, fps);
      final end = map.timelineEnd;
      expect(map.showsEdit(end, duration: recording), isTrue, reason: reason);
      if (last != null) {
        expect(
          clock.sample(clock.indexAt(map.duration)).index,
          last,
          reason: reason,
        );
      }
      // With more recording after the cut, the end of the cut shows it.
      expect(
        map.showsEdit(end, duration: recording + tick),
        isFalse,
        reason: reason,
      );
      Duration? step(Duration playhead, int direction) => timelineKeyStep(
        TimelineTarget.playhead,
        direction,
        ruler: map,
        duration: recording,
        minimumRange: _ms(100),
        playhead: playhead,
        frameRate: fps,
      );
      final rest = map.start + clock.timeAt(clock.indexAt(map.duration));
      expect(
        _shownPlayhead(map, clock, end, recording: recording),
        rest,
        reason: reason,
      );
      // Each press moves the playhead on by at most a frame, where it shows,
      // until it stops on that frame or a step of the frame grid after it.
      var playhead = end - _ms(200);
      var presses = 0;
      for (
        var next = step(playhead, 1);
        next != null;
        next = step(playhead, 1)
      ) {
        final now = _shownPlayhead(map, clock, next, recording: recording);
        expect(now, next, reason: '$reason, press $presses');
        expect(next - playhead, greaterThan(Duration.zero), reason: reason);
        expect(
          next - playhead,
          lessThanOrEqualTo(frame + tick),
          reason: reason,
        );
        playhead = now;
        expect(++presses, lessThan(10), reason: reason);
      }
      expect(playhead, greaterThanOrEqualTo(rest), reason: reason);
      expect(end - playhead, lessThanOrEqualTo(frame + tick), reason: reason);
      if (cut == 6000) expect(playhead, rest, reason: reason);
    }
  });

  test('keyboard steps stop where a pause starts and skip a reverse', () {
    const bounds = (min: Duration.zero, max: Duration(seconds: 60));
    final pause = Caption(
      id: 1,
      text: 'Cue',
      start: _ms(10000),
      end: _ms(10000) + TimeKind.pause.duration,
      timing: TimeEdit(kind: TimeKind.pause, hold: _ms(2000)),
    );
    Duration? step(
      List<Caption> layers,
      Duration edge,
      int direction, {
      bool end = true,
    }) => stepTrimEdge(
      layers,
      start: end ? Duration.zero : edge,
      end: end ? edge : _ms(60000),
      endEdge: end,
      direction: direction,
      frameRate: 30,
      bounds: bounds,
    );
    // The first press back from the end of the hold leaves the pause out and
    // keeps the frame before it.
    expect(step([pause], pause.end, -1), pause.start);
    expect(step([pause], pause.start, 1), pause.end);

    final reverse = _layer(
      10000,
      11200,
      edit: TimeEdit.defaults(TimeKind.reverse),
    );
    for (final end in [true, false]) {
      expect(step([reverse], reverse.end, -1, end: end), reverse.start);
      expect(step([reverse], reverse.start, 1, end: end), reverse.end);
    }
    // A bypassed edit does not stop the step.
    final off = reverse.copyWith(bypassed: true);
    expect(
      step([off], reverse.end, -1),
      reverse.end - const Duration(microseconds: 33333),
    );
  });
}
