import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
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

void main() {
  test('trim boundaries advance through reverse and repeated sections without jumping', () {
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
        expect(
          clock.trimSource(at),
          _ms(2000 + 100 * i),
          reason: '$kind at $at',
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
    expect(map.visualInsertionRange(_ms(5950), _ms(900)), (
      start: _ms(5950),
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
      final layers = map.project([
        _layer(900, 2100),
        _layer(2200, 2400),
        _layer(2500, 2850, sound: true),
      ]);
      expect(
        layers.map((c) => (c.start.inMilliseconds, c.end.inMilliseconds)),
        [(-100, 2000), (2000, 2350)],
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
}
