import 'dart:math' as math;

import 'time_edit.dart';

/// Speed controls share a logarithmic scale with normal playback at the center.
abstract final class TimeRateScale {
  static const presets = [
    TimeEdit.minSpeed,
    .25,
    .5,
    1.0,
    2.0,
    4.0,
    TimeEdit.maxSpeed,
  ];

  static final stops = List<double>.unmodifiable([
    TimeEdit.minSpeed,
    .15,
    .2,
    for (var i = 5; i <= 20; i++) i / 20,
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
    for (var i = 8; i < 16; i++) i / 4,
    for (var i = 8; i <= 16; i++) i / 2,
  ]);

  static final positions = List<double>.unmodifiable(stops.map(position));

  // Keep the ramp curve and previously saved speeds continuous.
  static double position(double speed) => (math.log(speed) / math.ln2 + 3) / 6;

  static double nearest(double position) {
    for (var i = 1; i < positions.length; i++) {
      if (position < (positions[i - 1] + positions[i]) / 2) return stops[i - 1];
    }
    return stops.last;
  }

  static double step(double speed, {required bool increase}) => increase
      ? stops.firstWhere((s) => s > speed, orElse: () => stops.last)
      : stops.lastWhere((s) => s < speed, orElse: () => stops.first);
}
