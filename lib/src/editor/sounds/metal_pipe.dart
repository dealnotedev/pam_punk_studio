part of 'sound_pack.dart';

// The two ends of the pipe hit at different times. The low thumps die away
// quickly, while the ringing modes keep trading places as the pipe rolls.
void _fallingPipe(_Mix m) {
  // Times below are milliseconds. Match the levels of the pitched and noisy
  // components by their RMS so narrowing a band doesn't change its loudness.
  const unit = .018;
  void band(
    double hz,
    double width,
    double level,
    int start,
    int end, {
    int rise = 1,
    double decay = 2.5,
  }) {
    // A constant-peak bandpass biquad. Scale for uniform noise in [-1, 1].
    final alpha = math.tan(math.pi * width / _rate);
    final a = 2 * math.cos(_tau * hz / _rate) / (1 + alpha);
    final b = (1 - alpha) / (1 + alpha);
    var gain = level * unit * math.sqrt(3 * alpha / (1 + alpha));
    const framesPerMs = _rate ~/ 1000;
    final offset = start * framesPerMs;
    final frames = math.min(end * framesPerMs, m._bus.length ~/ 2) - offset;
    final attack = rise * framesPerMs;
    const release = 15 * framesPerMs;
    final falloff = math.exp(-decay / frames);
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < frames; i++) {
      final x = m._noise();
      final y = x - x2 + a * y1 - b * y2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
      var sample = y * gain;
      if (i < attack) sample *= i / attack;
      if (frames - i < release) sample *= (frames - i) / release;
      final index = (offset + i) * 2;
      m._bus[index] += sample;
      m._bus[index + 1] += sample;
      gain *= falloff;
    }
  }

  // Resonances swell after contact. A little detuning gives overlapping
  // vibrations a beating edge without turning the impact into a chord.
  void ring(
    double hz,
    double level,
    int start,
    int crest,
    int end, {
    int hold = 0,
  }) {
    m.tone(
      start / 1000,
      (end - start) / 1000,
      hz,
      math.sqrt2 * unit * level,
      attack: (crest - start) / 1000,
      release: (end - crest - hold) / 1000,
      decay: 0,
      vibrato: hz * .004,
      rate: 9 + 14 * m.random(),
    );
  }

  // The first end lands flat, with a low rumble under a sustained ring.
  band(105, 42, 44, 0, 130, decay: 4);
  band(153, 17, 20, 0, 740, decay: 1.45);
  band(220, 93, 25, 0, 645, decay: 1.7);
  band(301, 157, 24, 0, 570, decay: 1.45);
  band(493, 172, 17, 0, 605);
  band(925, 90, 16, 0, 230);
  band(1320, 1320, 23, 0, 205);
  ring(522, 13, 0, 7, 84);
  ring(795, 11, 0, 16, 235);
  ring(933, 14, 0, 24, 106);
  ring(1108, 18, 0, 8, 698, hold: 372);
  ring(1610, 22, 14, 58, 212, hold: 56);
  ring(1616, 14, 147, 208, 574, hold: 164);
  ring(2098, 13, 0, 33, 488);
  ring(2633, 7, 0, 12, 605);
  ring(3197, 9, 24, 50, 185);
  ring(4426, 7, 50, 144, 315);

  // The rim catches, then skips on the floor before the second heavy hit.
  ring(1178, 5, 289, 364, 786);
  ring(2098, 19, 334, 435, 571, hold: 89);
  ring(2626, 17, 388, 438, 685, hold: 112);
  ring(2587, 9, 399, 443, 611);
  ring(3852, 16, 464, 509, 564);
  ring(3466, 13, 537, 578, 609);
  ring(2099, 32, 562, 629, 731);
  ring(1611, 10, 606, 658, 734);
  ring(2593, 16, 675, 733, 796);
  band(150, 34, 10, 395, 804, rise: 48, decay: 1.4);
  band(7518, 94, 12, 587, 924, rise: 95, decay: .85);

  // The other end lands. A short, broad knock interrupts the high ring.
  band(95, 45, 21, 710, 1020, rise: 31);
  band(257, 220, 47, 715, 1020, rise: 37, decay: 3.6);
  band(403, 112, 26, 714, 873, rise: 15);
  band(985, 1010, 24, 713, 825);
  ring(1217, 11, 710, 724, 913);
  ring(1618, 12, 745, 781, 818);
  ring(802, 11, 608, 885, 1130);
  ring(3194, 22, 779, 807, 860);
  ring(2621, 15, 756, 829, 1007);
  ring(1177, 13, 784, 873, 1021);
  ring(1609, 24, 793, 867, 1009);
  ring(2097, 15, 711, 895, 952);
  ring(3192, 11, 889, 932, 996);
  ring(2622, 11, 869, 935, 1026);

  // As the pipe rocks, first the high and then the low modes dominate.
  ring(2101, 26, 922, 989, 1141);
  ring(4475, 15, 948, 1015, 1121);
  ring(1178, 6, 983, 1117, 1279);
  ring(1617, 20, 1001, 1126, 1295);
  ring(2103, 15, 1029, 1090, 1150);
  ring(2632, 14, 1035, 1081, 1230);
  ring(803, 3, 1050, 1226, 1540);
  ring(3193, 9, 1107, 1185, 1294);
  ring(2096, 18, 1114, 1254, 1342);
  ring(2625, 17, 1209, 1230, 1303);
  ring(1613, 10, 1223, 1314, 1443);
  ring(1180, 8, 1186, 1299, 1532, hold: 112);
  ring(2108, 13, 1300, 1387, 1528);
  ring(2625, 6, 1285, 1317, 1497);
  band(1176, 8, 1.5, 1355, 1690, decay: .95);
  band(2098, 13, 2.6, 1430, 1720, decay: 1.2);
  band(1613, 14, 3.6, 1360, 1630);
  band(5507, 14, 11, 780, 1040);
  band(4468, 32, 8, 931, 1290);

  // Each collision excites a cluster of closely spaced upper modes. The
  // sharp edge fades first, leaving a much narrower metallic rattle.
  void strike(int at, double level, double edge) {
    final bright = at < 940;
    band(9500, 5700, edge, at, at + 90, decay: 3.7);
    band(1770, 1150, edge * .45, at, at + 235);
    band(525, 160, level * .11, at, at + 252);
    for (final hz in [5801, 6295, 7031, 7995, 8372, 9860]) {
      final width = bright ? 180.0 : 25.0;
      final gain = hz > 6600 && at > 690 ? .24 : .42;
      band(hz.toDouble(), width, edge * gain, at, at + 240, decay: 2.1);
    }
    for (final hz in [
      3193,
      3485,
      3514,
      3559,
      3661,
      3843,
      3970,
      4108,
      4426,
      4705,
      4944,
      5215,
      5505,
    ]) {
      final gain = hz >= 3450 && hz < 3900 ? .36 : .26;
      final width = (bright ? 24 : 4) + 12 * m.random();
      final weight = at < 1200 ? 1 : 1.65 * m.random();
      band(
        hz.toDouble(),
        width,
        level * gain * weight,
        at,
        at + 330,
        rise: 12,
        decay: 2.35,
      );
    }
  }

  strike(0, 17, 26);
  strike(47, 11, 14);
  strike(141, 11, 6);
  strike(346, 12, 7);
  strike(418, 29, 23);
  strike(489, 20, 17);
  strike(575, 17, 11);
  strike(615, 14, 10);
  strike(714, 10, 16);
  strike(785, 13, 11);
  strike(942, 21, 11);
  strike(1038, 24, 14);
  strike(1148, 16, 6);
  strike(1213, 16, 8);
  strike(1308, 10, 3);
  strike(1390, 6, 1.5);

  // While rolling, the rim chatters even when the body barely resonates.
  // Alternate the louder, hollow bounces with much lighter glancing blows.
  for (final (at, rim, body) in [
    (1568, 2.6, 2.1),
    (1615, 2.8, 6.1),
    (1682, 5.7, 6.4),
    (1802, 4.5, 1.9),
    (1920, 5.3, 4.1),
    (2049, 2.9, 1.3),
    (2205, 1.7, .75),
    (2266, 1.8, .5),
    (2370, 2.2, 1.15),
    (2467, .9, 1.75),
    (2542, 1.25, 1.05),
    (2685, .58, .37),
    (2830, .73, .35),
    (2891, .68, .25),
    (3009, .36, .43),
    (3155, .14, .1),
    (3360, .05, .04),
  ]) {
    strike(at, rim, rim * (at < 1700 ? .21 : .52));
    for (final (hz, gain) in [
      (803, .15),
      (1178, .53),
      (1615, .49),
      (2099, .51),
      (2626, .27),
    ]) {
      final pitch = hz + 22 * m.random() - 11;
      final crest = at + 12 + (m.random() * 45).round();
      ring(pitch, gain * body * .72, at, crest, at + 163);
      band(hz.toDouble(), 11, gain * body, at, at + 216, decay: 1.42);
    }
  }

  // Short, bright taps as an edge catches the floor between bounces.
  band(1190, 310, 22, 714, 750, decay: 2);
  band(4730, 105, 14, 942, 1001, decay: 1.8);
  band(5220, 47, 14, 1038, 1103, decay: 1.9);
  band(4410, 152, 8, 1148, 1205);
  band(5810, 117, 9, 1213, 1260);
  ring(1179, 5, 1642, 1703, 1755);
  ring(4109, 4.5, 1676, 1709, 1758);
  ring(1610, 3.5, 1704, 1764, 1814);
  ring(1170, 3.8, 1847, 1904, 1959);
  ring(1619, 3.1, 1885, 1930, 2050);
  ring(4945, .45, 2781, 2882, 3038);
  band(11250, 1600, 1.9, 1802, 1880, decay: 2);
}
