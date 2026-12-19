import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';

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

TimeMap _map(List<Caption> layers) =>
    TimeMap(layers: layers, start: _ms(1000), end: _ms(5000));

int _rounded(Duration value) => (value.inMicroseconds / 1000).round();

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
          expect(
            clock.trimSource(at, end: end),
            expected,
            reason: '$kind at $at',
          );
          expect(
            clock.trimPosition(at, end: end),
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
          TimeMap(layers: [layer], start: _ms(1000), end: end).timelineEnd,
          hold.end + (kind == TimeKind.pause ? end - layer.start : _ms(0)),
          reason: '$kind at $at',
        );
        expect(
          clock.trimPosition(at, end: true),
          greaterThanOrEqualTo(hold.end),
        );
      }
      // Ending exactly where the hold starts leaves it out.
      final before = clock.trimSource(hold.start, end: true);
      expect(layer.intersectsTrim(_ms(1000), before), isFalse);
      expect(clock.trimPosition(hold.start, end: true), hold.start);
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
          final position = clock.trimPosition(at, end: end);
          expect(
            (position - at).inMicroseconds.abs(),
            lessThanOrEqualTo(2),
            reason: '${edit.kind} at $at',
          );
        }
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
    );
    final reverse = map(TimeKind.reverse);
    expect(reverse.timelinePosition(bonk.start), _ms(5200));
    expect(_spans(reverse.project([bonk])), [(5200, 5600)]);
    // Forward, backward and forward again: each play shows the hit frame.
    expect(_spans(map(TimeKind.boomerang).project([bonk])), [
      (5000, 5400),
      (6400, 6800),
      (7400, 7800),
    ]);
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
    );
    expect(_spans(pause.project([beep])), [(4000, 6600)]);
    // An ordinary sound effect still keeps its own length.
    final slow = TimeMap(
      layers: [
        _layer(3800, 5050, edit: TimeEdit.defaults(TimeKind.slowMotion)),
      ],
      start: Duration.zero,
      end: _ms(10000),
    );
    expect(_spans(slow.project([_layer(4000, 4600, sound: true)])), [
      (4200, 4800),
    ]);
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
      at: _ms(1000),
      start: Duration.zero,
      end: _ms(10000),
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
    TimeMap cut(int start, int end) =>
        TimeMap(layers: [replay], start: _ms(start), end: _ms(end));
    expect(_spans(cut(0, 10000).project([title])), [(5200, 6400)]);
    // The cut removes 0.3 s from each play. The title still starts with
    // the second play.
    final late = cut(4300, 10000);
    expect(late.plan!.passes[1].start, _ms(900));
    expect(_spans(late.project([title])), [(900, 1800)]);
    final early = cut(0, 4900);
    expect(early.plan!.passes[2].start, _ms(4900));
    expect(_spans(early.project([title])), [(4900, 5800)]);
    // A member on the part of the first play that was cut away disappears.
    expect(late.project([_layer(4000, 4250, group: group)]), isEmpty);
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
    );
    final trimmed = TimeMap(
      layers: [freeze],
      start: _ms(2000),
      end: _ms(10000),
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
    // The preview clock places the same pass edges on its own grid.
    final clock = PlaybackClock(map, fps);
    expect(
      clock.sample(starts[1] - 1).index,
      isNot(clock.sample(starts[1]).index),
    );
    expect(clock.sample(starts[1]).index, clock.sample(starts[2] - 1).index);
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

  test('a frame step on the edited playhead shows the next result frame', () {
    const fps = 30.0;
    // A dragged trim start lands on an arbitrary microsecond.
    final map = TimeMap(
      layers: [
        _layer(74000, 76000, edit: TimeEdit.defaults(TimeKind.slowMotion)),
      ],
      start: const Duration(microseconds: 72012300),
      end: _ms(80000),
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
    Duration ending(Duration end) =>
        TimeMap(layers: [freeze], start: Duration.zero, end: end).timelineEnd;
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
