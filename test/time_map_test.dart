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
