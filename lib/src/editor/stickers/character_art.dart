part of 'sticker_pack.dart';

void _pam(Canvas c, int frame) {
  c.translate(120, 120);
  c.rotate(-.10);
  final shell = _poly([
    (-95, -32),
    (-74, -47),
    (-59, -80),
    (-23, -80),
    (-29, -47),
    (-16, -47),
    (6, -97),
    (45, -97),
    (28, -55),
    (46, -55),
    (58, -74),
    (89, -74),
    (76, -35),
    (95, -17),
    (95, 58),
    (74, 81),
    (-64, 81),
    (-95, 54),
  ]);
  _cut(c, shell, _ink);
  _fill(c, _poly([(-65, -45), (-54, -73), (-33, -73), (-40, -45)]), _violet);
  _fill(c, _poly([(-8, -45), (11, -90), (34, -90), (16, -45)]), _cyan);
  _fill(c, _poly([(50, -45), (62, -67), (79, -67), (70, -45)]), _violet);
  _fill(
    c,
    _poly([
      (-90, -25),
      (-77, -38),
      (59, -38),
      (89, -10),
      (89, 55),
      (71, 73),
      (-61, 73),
      (-90, 49),
    ]),
    _grape,
  );
  _fill(
    c,
    _poly([
      (-90, -25),
      (-77, -38),
      (59, -38),
      (78, -19),
      (78, 47),
      (62, 61),
      (-69, 61),
      (-90, 41),
    ]),
    _violet,
  );
  _line(
    c,
    Path()
      ..moveTo(-76, -11)
      ..lineTo(-65, -24)
      ..lineTo(-41, -24),
    5,
    _paper,
  );
  _fill(c, _oval(-39, 1, 9, 15), _ink);
  _fill(c, _oval(-41, -5, 3), _paper);
  const blink = [1.0, 1.0, 1.0, .7, .24, 0.0, 0.0, .24, .7, 1.0, 1.0, 1.0];
  if (blink[frame] <= .24) {
    _line(
      c,
      Path()
        ..moveTo(22, 3)
        ..quadraticBezierTo(35, -10, 49, 2),
      8,
    );
  } else {
    _fill(c, _oval(34, 1, 9, 15 * blink[frame]), _ink);
    _fill(c, _oval(32, -4, 3), _paper);
  }
  _fill(
    c,
    Path()
      ..moveTo(-25, 17)
      ..lineTo(23, 17)
      ..cubicTo(20, 55, -19, 55, -25, 17),
    _ink,
  );
  _fill(
    c,
    Path()
      ..moveTo(-12, 35)
      ..quadraticBezierTo(-1, 23, 10, 35)
      ..quadraticBezierTo(0, 44, -12, 35),
    _pink,
  );
  _fill(c, _oval(-56, 21, 11, 5), _pink);
  _fill(c, _oval(51, 21, 11, 5), _pink);
  final glow = 12 + 8 * math.sin(_phase(frame));
  _spark(c, 85, -75, glow + 7, _paper);
  _spark(c, 85, -75, glow, _lime);
}

void _laugh(Canvas c, int frame) {
  final angle = _phase(frame);
  final rock = math.sin(angle);
  final squeeze = .5 - .5 * math.cos(2 * angle);
  if (frame != 0) {
    c.translate(120, 121 - 10 * squeeze);
    c.rotate(.14 * rock);
    c.translate(-120, -121);
  }
  _cut(c, _oval(120, 121, 92), _gold);
  _fill(
    c,
    Path()
      ..moveTo(47, 167)
      ..cubicTo(117, 223, 197, 155, 195, 81)
      ..cubicTo(249, 188, 104, 258, 47, 167),
    _orange,
  );
  _line(
    c,
    Path()
      ..moveTo(69, 65)
      ..quadraticBezierTo(87, 47, 113, 45),
    8,
    _paper,
  );
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.translate(120, 0);
    c.scale(sign, 1);
    _line(
      c,
      Path()
        ..moveTo(58, 78 + 6 * squeeze)
        ..lineTo(23, 96)
        ..lineTo(57, 104 - 4 * squeeze),
      10,
    );
    c.translate(3 * squeeze, 13 * squeeze + 5 * sign * rock);
    final tear = Path()
      ..moveTo(71, 109)
      ..cubicTo(136, 131, 81, 189, 70, 138)
      ..quadraticBezierTo(66, 124, 71, 109);
    _line(c, tear, 18, _paper);
    _piece(c, tear, _cyan);
    _fill(c, _oval(81, 128, 4), _paper);
    c.restore();
  }
  if (frame != 0) {
    c.translate(0, 120);
    c.scale(1, 1 - .43 * squeeze);
    c.translate(0, -120);
  }
  _piece(
    c,
    Path()
      ..moveTo(65, 120)
      ..quadraticBezierTo(119, 138, 174, 120)
      ..cubicTo(169, 212, 72, 212, 65, 120)
      ..close(),
    _ink,
  );
  _fill(
    c,
    Path()
      ..moveTo(74, 128)
      ..quadraticBezierTo(120, 143, 165, 128)
      ..lineTo(158, 143)
      ..quadraticBezierTo(117, 154, 80, 143),
    _paper,
  );
  _fill(
    c,
    Path()
      ..moveTo(93, 173)
      ..quadraticBezierTo(118, 150, 146, 173)
      ..quadraticBezierTo(117, 192, 93, 173),
    _coral,
  );
}

void _panic(Canvas c, int frame) {
  const glance = [6, 11, 12, 12, 9, -5, -13, -13, -12, -10, -3, 3];
  final angle = _phase(frame);
  final gasp = math.sin(2 * angle);
  c.translate(5 * math.sin(5 * angle), 2 * gasp);
  final puff = Path()
    ..moveTo(29, 141)
    ..cubicTo(16, 66, 109, 25, 164, 59)
    ..cubicTo(206, 78, 220, 160, 186, 194)
    ..cubicTo(159, 225, 36, 229, 29, 141);
  _cut(c, puff, _cyan);
  _fill(
    c,
    Path()
      ..moveTo(42, 166)
      ..cubicTo(97, 206, 193, 184, 200, 132)
      ..cubicTo(209, 230, 80, 233, 42, 166),
    _blue,
  );
  for (final x in [79.0, 152.0]) {
    _piece(c, _oval(x, 112, 32, 35), _paper);
    _fill(c, _oval(x + glance[frame], 108 - 6 * gasp, 6, 9), _ink);
  }
  _piece(c, _oval(120, 173, 23 - 6 * gasp, 18 + 5 * gasp), _ink);
  _fill(c, _oval(120, 181 + 5 * gasp, 13 - 4 * gasp, 5), _coral);
  for (final alert in [
    Path()
      ..moveTo(194, 61)
      ..lineTo(214 + 6 * gasp, 35 - 7 * gasp),
    Path()
      ..moveTo(172, 42)
      ..lineTo(174, 19 - 8 * gasp),
  ]) {
    _line(c, alert, 16, _paper);
    _line(c, alert, 8, _coral);
  }
  c.translate(0, 17 * (1 - math.cos(angle)));
  _cut(
    c,
    Path()
      ..moveTo(40, 30)
      ..cubicTo(-25, 107, 79, 105, 40, 30),
    _blue,
  );
  _fill(c, _oval(32, 64, 4, 7), _paper);
}

void _heart(Canvas c, int frame) {
  const pulse = [.84, .91, 1.0, .93, .87, .91, .97, .93, .88, .85, .84, .84];
  c.translate(120, 120);
  c.scale(pulse[frame]);
  final heart = Path()
    ..moveTo(0, 91)
    ..cubicTo(-25, 72, -99, 20, -99, -31)
    ..cubicTo(-99, -91, -27, -108, 0, -55)
    ..cubicTo(28, -108, 99, -91, 99, -31)
    ..cubicTo(99, 20, 25, 72, 0, 91);
  _cut(c, heart, _coral);
  _fill(
    c,
    Path()
      ..moveTo(-79, 6)
      ..quadraticBezierTo(50, 76, 85, -59)
      ..cubicTo(125, -4, 28, 63, 0, 84)
      ..quadraticBezierTo(-58, 41, -79, 6),
    _red,
  );
  _line(
    c,
    Path()
      ..moveTo(-78, -29)
      ..quadraticBezierTo(-77, -57, -50, -62),
    11,
    _paper,
  );
  _fill(c, _oval(-28, -56, 5), _paper);
  _spark(c, 44, -13, 29, _paper);
  _spark(c, 16, 11, 13, _paper);
}

void _crown(Canvas c, int frame) {
  final tilt = math.cos(_phase(frame));
  c.translate(120, 115 + 5 * tilt);
  c.rotate(-.13 * tilt);
  final body = _poly([
    (-93, -44),
    (-45, -13),
    (0, -77),
    (43, -13),
    (93, -44),
    (66, 75),
    (-66, 75),
  ]);
  _cut(c, body, _gold);
  _fill(
    c,
    _poly([
      (-83, -32),
      (-44, 1),
      (0, -64),
      (44, 1),
      (83, -32),
      (47, 25),
      (0, -25),
      (-47, 25),
    ]),
    _orange,
  );
  _fill(c, _poly([(-66, 44), (66, 44), (61, 70), (-61, 70)]), _orange);
  _line(
    c,
    Path()
      ..moveTo(-68, 43)
      ..lineTo(68, 43),
    7,
  );
  _piece(c, _poly([(-20, 4), (0, -20), (20, 4), (0, 29)]), _pink);
  _line(
    c,
    Path()
      ..moveTo(-50, 57)
      ..lineTo(-23, 57),
    6,
    _paper,
  );
  if (frame != 0) {
    c.save();
    c.clipPath(body);
    c.translate(32.0 * (frame - 6), 0);
    c.skew(-.4, 0);
    _line(
      c,
      Path()
        ..moveTo(0, -80)
        ..lineTo(0, 80),
      24,
      const Color(0x99ffffff),
    );
    c.restore();
  }
  for (final (index, x) in const [-89.0, 0.0, 89.0].indexed) {
    final y = x == 0 ? -77.0 : -44.0;
    _line(c, _oval(x, y, 12), 16, _paper);
    _piece(c, _oval(x, y, 12), _gold);
    final glint = 24.0 - 10 * (frame - 3 * (index + 1)).abs();
    if (glint > 0) _spark(c, x, y, glint, _paper);
  }
}

void _alien(Canvas c, int frame) {
  final lift = 9 * (math.cos(_phase(frame)) - 1);
  _fill(c, _oval(120, 212, 69 + lift, 9), _paper);
  _fill(c, _oval(120, 212, 61 + lift, 5), _grape);
  c.translate(0, lift);
  final body = _poly([
    (45, 55),
    (63, 55),
    (63, 72),
    (81, 72),
    (81, 89),
    (159, 89),
    (159, 72),
    (177, 72),
    (177, 55),
    (195, 55),
    (195, 72),
    (177, 72),
    (177, 89),
    (195, 89),
    (195, 107),
    (212, 107),
    (212, 161),
    (195, 161),
    (195, 143),
    (177, 143),
    (177, 161),
    (159, 161),
    (159, 178),
    (177, 178),
    (177, 195),
    (141, 195),
    (141, 161),
    (99, 161),
    (99, 195),
    (63, 195),
    (63, 178),
    (81, 178),
    (81, 161),
    (63, 161),
    (63, 143),
    (45, 143),
    (45, 161),
    (28, 161),
    (28, 107),
    (45, 107),
    (45, 89),
    (63, 89),
    (63, 72),
    (45, 72),
  ]);
  _cut(c, body, _lime);
  _fill(
    c,
    _poly([(68, 142), (172, 142), (172, 155), (68, 155)]),
    const Color(0xff8ac644),
  );
  for (final x in [80.0, 141.0]) {
    c.drawRect(Rect.fromLTWH(x, 108, 19, 22), Paint()..color = _ink);
    c.drawRect(Rect.fromLTWH(x + 2, 109, 7, 7), Paint()..color = _paper);
  }
  _spark(c, 120, 55, 12 - lift / 2, _cyan);
}

void _ghost(Canvas c, int frame) {
  final angle = _phase(frame);
  final wave = 12 * math.sin(angle);
  final lift = 5 * (1 - math.cos(angle));
  c.translate(wave * .4, -lift);
  final body = Path()
    ..moveTo(26, 179)
    ..lineTo(38, 96)
    ..cubicTo(52, -4, 196, -1, 202, 98)
    ..quadraticBezierTo(201, 148, 219, 160 + wave)
    ..cubicTo(212, 202 + wave, 175, 181, 168, 167)
    ..cubicTo(159, 216 - wave, 125, 209 - wave, 108, 185)
    ..cubicTo(83, 241 + wave, 18, 218, 26, 179);
  _cut(c, body, _violet);
  _fill(
    c,
    Path()
      ..moveTo(37, 168)
      ..lineTo(46, 94)
      ..cubicTo(52, 27, 145, 4, 184, 66)
      ..cubicTo(208, 144 + wave, 151, 144, 147, 123)
      ..cubicTo(107, 190 - wave, 109, 126, 91, 155)
      ..quadraticBezierTo(54, 207, 37, 168),
    _paper,
  );
  final eye = switch (frame) {
    5 || 7 => 13.0,
    6 => 3.0,
    _ => 21.0,
  };
  _fill(c, _oval(91, 92, 12, eye), _ink);
  _fill(c, _oval(154, 86, 12, eye), _ink);
  _fill(c, _oval(126, 126, 14 + lift * .6, 18 + lift), _ink);
  _fill(c, _oval(72, 123, 12, 6), _pink);
  _fill(c, _oval(172, 114, 12, 6), _pink);
  _spark(c, 68, 72, 12 + wave * .5, _violet);
}

void _gamepad(Canvas c, int frame) {
  final tilt = math.sin(_phase(frame));
  if (frame != 0) {
    c.translate(160, 126 - 14 * tilt.abs());
    c.rotate(.07 * tilt);
    c.scale(1 - .03 * tilt.abs());
    c.translate(-160, -126);
  }
  final body = Path()
    ..moveTo(18, 169)
    ..lineTo(40, 91)
    ..quadraticBezierTo(53, 47, 96, 50)
    ..lineTo(224, 50)
    ..quadraticBezierTo(269, 47, 281, 91)
    ..lineTo(302, 169)
    ..cubicTo(313, 223, 264, 234, 238, 202)
    ..lineTo(209, 167)
    ..lineTo(111, 167)
    ..lineTo(83, 202)
    ..cubicTo(49, 237, 4, 218, 18, 169);
  _cut(c, body, _grape);
  _fill(
    c,
    Path()
      ..moveTo(34, 167)
      ..lineTo(47, 93)
      ..quadraticBezierTo(57, 52, 98, 56)
      ..lineTo(220, 56)
      ..quadraticBezierTo(259, 55, 271, 90)
      ..lineTo(286, 160)
      ..quadraticBezierTo(289, 195, 255, 167)
      ..lineTo(225, 141)
      ..lineTo(93, 141)
      ..lineTo(66, 170)
      ..quadraticBezierTo(33, 200, 34, 167),
    _violet,
  );
  _line(
    c,
    Path()
      ..moveTo(67, 79)
      ..quadraticBezierTo(76, 67, 106, 67),
    6,
    _paper,
  );
  c.save();
  c.translate(6 * tilt, 0);
  _piece(
    c,
    _poly([
      (82, 83),
      (102, 83),
      (102, 104),
      (122, 104),
      (122, 124),
      (102, 124),
      (102, 145),
      (82, 145),
      (82, 124),
      (62, 124),
      (62, 104),
      (82, 104),
    ]),
    _paper,
  );
  c.restore();
  for (final (index, (x, y, color)) in const [
    (223.0, 86.0, _gold),
    (249.0, 111.0, _coral),
    (223.0, 136.0, _lime),
    (197.0, 111.0, _cyan),
  ].indexed) {
    final pressed = index == frame ~/ 3 && frame % 3 != 0;
    if (pressed) _fill(c, _oval(x, y, 17), _paper);
    _piece(c, _oval(x, y, pressed ? 9 : 12), color, border: 6);
  }
  _line(
    c,
    Path()
      ..moveTo(148, 88)
      ..lineTo(169, 88),
    9,
  );
  _fill(c, _oval(143 + 4 * tilt, 119, 5, 7), _ink);
  _fill(c, _oval(172 + 4 * tilt, 119, 5, 7), _ink);
  _line(
    c,
    Path()
      ..moveTo(146, 132)
      ..quadraticBezierTo(158, 144, 170, 132),
    5,
  );
}
