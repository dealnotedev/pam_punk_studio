part of 'sticker_pack.dart';

// Cool shadows keep the folds of the white fur visible against the vinyl edge.
const _ice = Color(0xffe4e6ff);
const _periwinkle = Color(0xffb2b9ed);
const _slate = Color(0xff747db8);

void _rainCat(Canvas c, int frame) {
  final t = frame * math.pi / 12;
  final breath = (1 - math.cos(t)) / 2;
  final wind = math.sin(t) - .32 * math.sin(2 * t);
  final blink = switch (frame) {
    12 || 15 => .45,
    13 || 14 => 1.0,
    _ => 0.0,
  };

  // Pivot at the paw so the shaft stays in its grip as the wind changes.
  void umbrella() {
    c.save();
    c.translate(131, 181 - 2 * breath);
    c.rotate(.043 * wind);
    c.translate(-131, -181);
  }

  void head() {
    c.save();
    c.translate(156 + 2 * breath, 123 - 6 * breath + 2 * blink);
    c.rotate(.295 - .132 * breath + .025 * wind);
  }

  void bottle() {
    c.save();
    c.translate(88 + 2 * breath, 199 - 3 * breath);
    c.rotate(-.276 + .045 * breath);
  }

  final canopy = Path()
    ..moveTo(18, 77)
    ..quadraticBezierTo(29, 40, 76, 26)
    ..lineTo(74, 19)
    ..quadraticBezierTo(76, 15, 80, 17)
    ..lineTo(83, 24)
    ..quadraticBezierTo(137, 8, 179, 30)
    ..lineTo(138, 55)
    ..lineTo(90, 71)
    ..lineTo(41, 84)
    ..close();
  final shaft = Path()
    ..moveTo(88, 66)
    ..lineTo(145, 216);
  final body = Path()
    ..moveTo(97, 117)
    ..cubicTo(53, 125, 23, 148, 17, 181)
    ..quadraticBezierTo(11, 211, 47, 218)
    ..quadraticBezierTo(98, 227, 164, 219)
    ..cubicTo(205, 215, 199, 173, 189, 130)
    ..close();
  final lift = 3 * breath;
  final arm = Path()
    ..moveTo(37, 196 - lift)
    ..quadraticBezierTo(49, 184 - lift, 72, 188 - lift)
    ..lineTo(115, 194 - lift)
    ..cubicTo(139, 198 - lift, 139, 225, 115, 226)
    ..quadraticBezierTo(75, 227, 47, 218);
  final face = Path()
    ..moveTo(-65, -54)
    ..lineTo(-32, -53)
    ..quadraticBezierTo(-11, -61, 19, -52)
    ..lineTo(54, -55)
    ..lineTo(44, -25)
    ..quadraticBezierTo(52, -10, 48, 6)
    ..lineTo(41, 19)
    ..quadraticBezierTo(32, 31, 10, 36)
    ..quadraticBezierTo(-1, 39, -14, 35)
    ..quadraticBezierTo(-55, 26, -61, 10)
    ..lineTo(-56, -24)
    ..close();
  final glass = Path()
    ..moveTo(-10, -106)
    ..lineTo(-10, -94)
    ..cubicTo(-10, -88, -29, -75, -29, -60)
    ..lineTo(-29, -25)
    ..quadraticBezierTo(-26, -17, -26, 0)
    ..lineTo(26, 0)
    ..quadraticBezierTo(26, -17, 29, -25)
    ..lineTo(29, -60)
    ..cubicTo(29, -75, 10, -88, 10, -94)
    ..lineTo(10, -106)
    ..close();
  final cap = _round(-13, -114, 26, 14, 4);

  // Lay down a single white cut line behind all the moving parts.
  _rain(c, frame);
  _fill(c, _poly([(51, 77), (118, 48), (85, 129)]), _paper);
  _line(c, body, 19, _paper);
  _line(c, arm, 18, _paper);
  umbrella();
  _line(c, canopy, 19, _paper);
  _line(c, shaft, 24, _paper);
  c.restore();
  head();
  _line(c, face, 19, _paper);
  c.restore();
  bottle();
  _line(c, glass, 18, _paper);
  _line(c, cap, 18, _paper);
  c.restore();

  umbrella();
  _canopy(c, canopy);
  _splash(c, frame);
  c.restore();
  _fill(c, body, _ice);
  _fill(c, _poly([(17, 184), (33, 153), (61, 135), (44, 173)]), _paper);
  _fill(c, _poly([(39, 194), (56, 151), (71, 189)]), _periwinkle);
  _fill(c, _poly([(117, 144), (188, 133), (194, 194)]), _periwinkle);
  _fill(
    c,
    _poly([(111, 193), (159, 188), (181, 213), (146, 219), (105, 221)]),
    _slate,
  );
  _line(c, body, 7);
  head();
  _rainCatFace(c, face, blink);
  c.restore();

  umbrella();
  _line(c, shaft, 13);
  _line(c, shaft, 5, _periwinkle);
  c.restore();
  bottle();
  _cola(c, glass, cap);
  c.restore();
  _rainCatPaws(c, arm, breath);
}

void _rainCatFace(Canvas c, Path face, double blink) {
  const blush = Color(0xffffb2c9);
  const mist = Color(0xffcdd3f8);
  _fill(c, face, _paper);
  _fill(c, _poly([(-65, -54), (-32, -53), (-36, -30)]), _ice);
  _fill(c, _poly([(-56, -43), (-40, -33), (-52, -23)]), _periwinkle);
  _fill(c, _poly([(-56, -43), (-47, -32), (-52, -23)]), blush);
  _fill(c, _poly([(19, -52), (54, -55), (24, -30)]), mist);
  _fill(c, _poly([(44, -45), (38, -23), (26, -32)]), _periwinkle);
  _fill(c, _poly([(44, -45), (34, -32), (38, -23)]), blush);

  // The planes meet along the bridge of the nose, between the slanted eyes.
  _fill(c, _poly([(-36, -30), (8, -39), (-9, 1)]), _ice);
  _fill(c, _poly([(-36, -30), (-46, 5), (-24, -12)]), _ice);
  _fill(c, _poly([(8, -39), (19, -52), (24, -30), (2, -6)]), _ice);
  _fill(c, _poly([(24, -30), (12, 5), (8, 19), (2, -6)]), mist);
  _fill(c, _poly([(-9, 1), (2, -6), (8, 19)]), _ice);
  _fill(
    c,
    _poly([
      (24, -30),
      (44, -25),
      (49, -4),
      (48, 6),
      (41, 19),
      (29, 28),
      (10, 36),
      (-8, 35),
      (12, 21),
      (12, 5),
    ]),
    _ice,
  );
  _fill(
    c,
    _poly([(49, -4), (47, 6), (41, 19), (29, 28), (10, 36), (21, 19)]),
    _periwinkle,
  );
  _fill(
    c,
    _poly([(-61, 10), (-46, 5), (-23, 24), (8, 36), (-14, 35), (-48, 22)]),
    mist,
  );
  _line(c, face, 7);

  for (final side in [-1.0, 1.0]) {
    c.save();
    c.scale(side, 1);
    final eye = Path()
      ..moveTo(11, 5)
      ..lineTo(14, 5 * blink)
      ..lineTo(32, -6 + 8 * blink)
      ..quadraticBezierTo(20, 5 + 4 * blink, 11, 5)
      ..close();
    _piece(c, eye, _ink, border: 1.6);
    _line(
      c,
      Path()
        ..moveTo(18, 12)
        ..lineTo(31, 9)
        ..moveTo(15.5, 18)
        ..lineTo(25.5, 19.5),
      3,
    );
    c.restore();
  }
  final nose = _poly([(-7, 18), (10, 18), (2, 26)]);
  _fill(c, nose, const Color(0xffff92ad));
  _fill(c, _poly([(2, 18), (10, 18), (2, 26)]), _coral);
  _line(c, nose, 2.6);
}

void _canopy(Canvas c, Path canopy) {
  const fabric = Color(0xff31325a);
  const sheen = Color(0xff52568e);
  final brim = Path()
    ..moveTo(18, 77)
    ..quadraticBezierTo(29, 68, 43, 74)
    ..quadraticBezierTo(59, 50, 88, 55)
    ..quadraticBezierTo(104, 33, 135, 41)
    ..quadraticBezierTo(154, 27, 179, 30);
  _fill(c, canopy, fabric);
  _fill(c, _poly([(18, 77), (49, 43), (78, 26), (55, 42), (43, 74)]), sheen);
  _fill(c, _poly([(78, 26), (129, 18), (159, 23), (135, 41)]), sheen);
  _fill(c, _poly([(47, 69), (54, 51), (82, 28), (68, 42)]), sheen);
  _fill(c, _poly([(78, 26), (117, 29), (135, 41)]), fabric);
  _fill(
    c,
    Path.from(brim)
      ..lineTo(138, 55)
      ..lineTo(90, 71)
      ..lineTo(41, 84),
    _ink,
  );
  _line(
    c,
    Path()
      ..moveTo(43, 74)
      ..quadraticBezierTo(49, 39, 80, 25)
      ..lineTo(88, 55)
      ..moveTo(80, 25)
      ..quadraticBezierTo(111, 20, 135, 41),
    4,
  );
  _line(c, brim, 5);
  _line(
    c,
    Path()
      ..moveTo(43, 73)
      ..lineTo(65, 70)
      ..lineTo(88, 65)
      ..lineTo(113, 49)
      ..lineTo(135, 41)
      ..moveTo(88, 65)
      ..lineTo(86, 55),
    3,
    _slate,
  );
  _line(c, canopy, 7);
  _line(
    c,
    Path()
      ..moveTo(77, 19)
      ..lineTo(79, 25),
    4,
    _slate,
  );
  _line(
    c,
    Path()
      ..moveTo(33, 63)
      ..quadraticBezierTo(39, 52, 54, 44)
      ..moveTo(91, 31)
      ..lineTo(100, 32),
    3.5,
    _cyan,
  );
}

void _rainCatPaws(Canvas c, Path arm, double breath) {
  // The front leg wraps around the bottle. The far paw hooks over the shaft.
  _fill(c, arm, _paper);
  _fill(
    c,
    _poly([
      (34, 197 - 3 * breath),
      (55, 189 - 3 * breath),
      (47, 207),
      (81, 215),
      (113, 212),
      (131, 206),
      (126, 223),
      (98, 226),
      (64, 222),
      (47, 216),
      (35, 209),
    ]),
    _ice,
  );
  _line(c, arm, 6);
  _line(
    c,
    Path()
      ..moveTo(112, 224)
      ..quadraticBezierTo(116, 219, 113, 213)
      ..moveTo(99, 224)
      ..lineTo(100, 214),
    4,
  );
  c.save();
  c.translate(0, -2 * breath);
  final paw = Path()
    ..moveTo(179, 182)
    ..cubicTo(159, 171, 142, 164, 127, 167)
    ..cubicTo(106, 171, 107, 198, 127, 201)
    ..lineTo(152, 202)
    ..lineTo(165, 216);
  _fill(c, paw, _paper);
  _fill(
    c,
    _poly([
      (115, 190),
      (131, 193),
      (147, 188),
      (156, 172),
      (179, 182),
      (187, 200),
      (165, 216),
      (152, 202),
      (123, 200),
    ]),
    _ice,
  );
  _fill(
    c,
    _poly([(149, 202), (157, 189), (181, 210), (165, 216)]),
    _periwinkle,
  );
  _line(c, paw, 6);
  _line(
    c,
    Path()
      ..moveTo(114, 179)
      ..lineTo(123, 178)
      ..moveTo(114, 189)
      ..lineTo(123, 188),
    4,
  );
  c.restore();
}

void _rain(Canvas c, int frame) {
  // Each drop picks up speed and stretches before it clears the silhouette.
  final drop = Path()
    ..moveTo(0, -12)
    ..cubicTo(1, -7, 6, 2, 6, 7)
    ..cubicTo(6, 15, -6, 15, -6, 7)
    ..cubicTo(-6, 2, -1, -7, 0, -12);
  for (final (x, y, distance, offset) in const [
    (17.0, 96.0, 44.0, 4),
    (201.0, 10.0, 54.0, 3),
    (213.0, 141.0, 73.0, 6),
  ]) {
    final progress = (frame + offset) % 8 / 8;
    if (progress == 0) continue;
    final size = math.sin(progress * math.pi);
    final fall = distance * progress * (.55 + .45 * progress);
    c.save();
    c.translate(x + .16 * fall, y + fall);
    c.rotate(-.16);
    c.scale(size, size * (.65 + progress));
    _line(c, drop, 10, _paper);
    _piece(c, drop, _cyan, border: 3.5);
    _fill(c, _oval(-1.5, 7, 1.6), _paper);
    c.restore();
  }
}

void _splash(Canvas c, int frame) {
  // Catch a raindrop on the canopy and kick it back up in two smaller arcs.
  final f = (frame + 5) % 12;
  if (f > 7) return;
  if (f < 3) {
    final streak = Path()
      ..moveTo(37 + f * 1.0, 15 + f * 7.0)
      ..relativeLineTo(2, 11);
    _line(c, streak, 13, _paper);
    _line(c, streak, 8);
    _line(c, streak, 4, _cyan);
    return;
  }
  final t = (f - 2) / 6;
  for (final side in [-1.0, 1.0]) {
    final x = 41 - 13 * t + 17 * side * t;
    final y = 43 - (80 + 20 * side) * t * (1 - t) - 4 * t;
    final r = (4 + side) * (1 - t * t);
    final splash = _oval(x, y, r);
    _line(c, splash, 2 * r, _paper);
    _piece(c, splash, _cyan, border: r * .75);
  }
}

void _cola(Canvas c, Path glass, Path cap) {
  const cherry = Color(0xfff32844);
  _fill(c, glass, _ink);
  _fill(
    c,
    _poly([
      (-10, -101),
      (10, -101),
      (10, -94),
      (25, -71),
      (-24, -71),
      (-10, -94),
    ]),
    _periwinkle,
  );
  _fill(c, _poly([(-21, -71), (-7, -94), (-5, -71)]), _paper);
  _fill(c, _poly([(3, -95), (10, -95), (25, -71), (12, -71)]), _slate);
  _fill(
    c,
    _poly([(-25, -62), (-20, -71), (-9, -71), (-13, -58), (-10, 1), (-19, 1)]),
    const Color(0xff62506b),
  );

  c.save();
  c.clipPath(glass);
  final label = Path()
    ..moveTo(-29, -62)
    ..quadraticBezierTo(0, -57, 29, -62)
    ..lineTo(29, -23)
    ..quadraticBezierTo(0, -18, -29, -23)
    ..close();
  _fill(c, label, cherry);
  _fill(c, _poly([(13, -60), (29, -62), (29, -23), (16, -21)]), _red);
  _fill(c, _poly([(-23, -61), (-13, -60), (-11, -21), (-21, -22)]), _coral);
  _colaScript(c);
  c.restore();
  _line(c, glass, 6);
  _line(
    c,
    Path()
      ..moveTo(-18, -70)
      ..lineTo(-20, -67),
    3,
    _paper,
  );
  _fill(c, cap, cherry);
  _fill(c, _round(4, -113, 8, 12, 2), _red);
  _line(c, cap, 5);
  _line(
    c,
    Path()
      ..moveTo(-6, -109)
      ..lineTo(-6, -105),
    3,
    _paper,
  );
}

// Hand-letter the label so it scales with the glass without a script font.
void _colaScript(Canvas c) {
  c.save();
  c.translate(-23.5, -51.5);
  c.scale(.47);
  final capital = Path()
    ..moveTo(16, 12)
    ..cubicTo(24, -3, 15, -4, 8, 7)
    ..cubicTo(-1, 21, -1, 47, 15, 35);
  final loop = Path()
    ..moveTo(5, 2)
    ..cubicTo(-4, 12, 2, 27, 9, 12)
    ..cubicTo(12, 5, 10, -4, 5, 2);
  final a = Path.from(loop)
    ..moveTo(11, 0)
    ..cubicTo(9, 9, 4, 25, 14, 15);
  final letters = Path.from(capital)
    ..addPath(loop, const Offset(12, 12))
    ..moveTo(19, 16)
    ..quadraticBezierTo(19, 24, 27, 15)
    ..moveTo(32, 18)
    ..cubicTo(34, -2, 14, 36, 29, 30)
    ..lineTo(35, 24)
    ..addPath(a, const Offset(34, 12))
    ..moveTo(49, 15)
    ..lineTo(52, 15)
    ..addPath(capital, const Offset(52, 0))
    ..addPath(loop, const Offset(65, 12))
    ..moveTo(72, 15)
    ..cubicTo(77, 31, 98, -11, 86, 2)
    ..cubicTo(79, 10, 75, 45, 87, 24)
    ..addPath(a, const Offset(86, 12));
  _line(c, letters, 3.1, _paper);
  _fill(
    c,
    Path()
      ..moveTo(8, 40)
      ..quadraticBezierTo(36, 24, 51, 40)
      ..quadraticBezierTo(32, 35, 8, 40),
    _paper,
  );
  c.restore();
}
