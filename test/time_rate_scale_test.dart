import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/time/time_rate_scale.dart';

void main() {
  test('the seven presets remain evenly spaced with 1× at the center', () {
    const presets = [.125, .25, .5, 1.0, 2.0, 4.0, 8.0];
    expect(TimeRateScale.presets, presets);
    for (final (i, rate) in presets.indexed) {
      expect(TimeRateScale.position(rate), closeTo(i / 6, 1e-12));
      expect(TimeRateScale.nearest(i / 6), rate);
    }
  });

  test('all speed stops are reachable by pointer and by single steps', () {
    const rates = [
      .125,
      .15,
      .2,
      .25,
      .3,
      .35,
      .4,
      .45,
      .5,
      .55,
      .6,
      .65,
      .7,
      .75,
      .8,
      .85,
      .9,
      .95,
      1.0,
      1.1,
      1.2,
      1.25,
      1.3,
      1.4,
      1.5,
      1.6,
      1.7,
      1.75,
      1.8,
      1.9,
      2.0,
      2.25,
      2.5,
      2.75,
      3.0,
      3.25,
      3.5,
      3.75,
      4.0,
      4.5,
      5.0,
      5.5,
      6.0,
      6.5,
      7.0,
      7.5,
      8.0,
    ];
    for (final (i, rate) in rates.indexed) {
      final pos = TimeRateScale.position(rate);
      expect(TimeRateScale.nearest(pos), rate);
      if (i == 0) continue;
      final previous = rates[i - 1];
      final middle = (TimeRateScale.position(previous) + pos) / 2;
      expect(TimeRateScale.nearest(middle - 1e-6), previous);
      expect(TimeRateScale.nearest(middle + 1e-6), rate);
      expect(TimeRateScale.step(previous, increase: true), rate);
      expect(TimeRateScale.step(rate, increase: false), previous);
    }
    expect(TimeRateScale.nearest(-.1), rates.first);
    expect(TimeRateScale.nearest(1.1), rates.last);
    expect(TimeRateScale.step(rates.first, increase: false), rates.first);
    expect(TimeRateScale.step(rates.last, increase: true), rates.last);
    expect(TimeRateScale.step(6.498, increase: true), 6.5);
    expect(TimeRateScale.step(6.498, increase: false), 6);
  });
}
