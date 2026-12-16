part of 'sticker_pack.dart';

void _loot(Canvas c, int frame) {
  // The hinge moves first. The gem catches up, then hangs above the lid.
  const hinge = [1.0, 1.0, 1.0, 1.0, .9, .35, 0.0, 0.0, .1, .95, 1.08, 1.0];
  const rise = [1.0, .95, .9, .85, .63, .12, 0.0, 0.0, 0.0, .31, .86, 1.05];
  final gap = hinge[frame];
  final lift = rise[frame];
  c.translate(120, frame == 6 ? 133 : 126);
  c.rotate(-.05 + (frame == 7 ? .105 : 0));
  c.scale(1, frame == 6 ? .91 : 1);
  final lid = Path()
    ..moveTo(-89, 6)
    ..lineTo(-86, -27 - 32 * gap)
    ..relativeQuadraticBezierTo(2, -28, 31, -28)
    ..relativeLineTo(110, 0)
    ..relativeQuadraticBezierTo(29, 0, 31, 28)
    ..lineTo(89, 6)
    ..close();
  _cut(c, lid, _gold);
  _piece(c, _round(-66, -55 - 32 * gap, 132, 66, 14), _violet);
  _line(
    c,
    Path()
      ..moveTo(-48, -43 - 32 * gap)
      ..relativeLineTo(38, 0),
    6,
    _paper,
  );
  _piece(c, _round(-87, -6 - 40 * gap, 174, 60, 6), _ink);
  if (lift > 0) {
    _fill(
      c,
      _poly([
        (-73, 7),
        (-84, -73 * lift),
        (-41, -37 * lift),
        (-60, -87 * lift),
        (0, -42 * lift),
        (67, -91 * lift),
        (41, -33 * lift),
        (84, -65 * lift),
        (72, 7),
      ]),
      _gold,
    );
    _fill(
      c,
      _poly([
        (-40, 7),
        (-64, -46 * lift),
        (0, -21 * lift),
        (58, -51 * lift),
        (39, 7),
      ]),
      _paper,
    );
    c.save();
    c.translate(0, 14 - 83 * lift);
    c.scale(lift);
    c.rotate(.11);
    final gem = _poly([(-49, -11), (-28, -36), (28, -36), (49, -11), (0, 38)]);
    _cut(c, gem, _cyan);
    _fill(c, _poly([(-40, -8), (40, -8), (0, 31)]), _blue);
    _fill(c, _poly([(-18, -11), (0, -32), (18, -11), (0, 30)]), _cyan);
    _fill(c, _poly([(-18, -11), (0, -32), (18, -11)]), _paper);
    _line(
      c,
      Path()
        ..moveTo(-43, -11)
        ..lineTo(43, -11),
      5,
    );
    c.restore();
    for (final sign in [-1.0, 1.0]) {
      final size = (15 + sign * 6 * math.sin(_phase(frame))) * lift;
      _spark(c, sign * 85, -91, size + 6, _paper);
      _spark(c, sign * 85, -91, size, _lime);
    }
  }
  final box = _poly([
    (-90, 0),
    (90, 0),
    (85, 72),
    (75, 82),
    (-75, 82),
    (-85, 72),
  ]);
  _cut(c, box, _gold);
  _piece(c, _round(-63, 11, 126, 71, 6), _grape);
  _fill(c, _round(-59, 16, 118, 43, 5), _violet);
  _piece(c, _round(-92, -3, 184, 20, 4), _gold);
  _line(
    c,
    Path()
      ..moveTo(-78, 7)
      ..lineTo(-49, 7),
    5,
    _paper,
  );
  for (final sign in [-1.0, 1.0]) {
    _fill(c, _oval(75 * sign, 54, 5), _ink);
  }
  _piece(c, _round(-25, 8, 50, 52, 9), _gold);
  _fill(c, _oval(0, 28, 10), _ink);
  _fill(c, _poly([(-4, 30), (4, 30), (9, 48), (-9, 48)]), _ink);
}

void _extraLife(Canvas c, int frame) {
  final angle = _phase(frame);
  final turn = math.cos(angle).abs();
  final arc = math.sin(angle);
  c.save();
  c.translate(120 + 12 * arc, 88 + 14 * arc * arc);
  c.rotate(-.16);
  _cut(c, _oval(0, 0, 12 + turn * 60, 71), _orange);
  if (turn < .1) {
    _line(
      c,
      Path()
        ..moveTo(0, -40)
        ..lineTo(0, 6),
      7,
      _gold,
    );
  } else {
    c.translate(-9 * math.sin(2 * angle), 0);
    c.scale(turn, 1);
    _piece(c, _oval(0, 0, 67), _gold);
    _piece(c, _oval(0, 0, 51), _orange, border: 5);
    _line(
      c,
      Path()
        ..moveTo(-53, -24)
        ..quadraticBezierTo(-44, -48, -17, -56),
      7,
      _paper,
    );
    const steps = <(double, double)>[
      (6, -42),
      (6, -31),
      (13, -31),
      (13, -20),
      (36, -20),
      (36, -9),
      (26, -9),
      (26, 0),
      (17, 0),
      (17, 10),
      (24, 10),
      (24, 21),
      (12, 21),
      (12, 12),
    ];
    final star = _poly([
      ...steps,
      for (final (x, y) in steps.reversed) (-x, y),
    ]);
    _piece(c, star, _paper, border: 5);
  }
  c.restore();
  for (final sign in [-1.0, 1.0]) {
    final r = 17 + 8 * sign * arc;
    _spark(c, 120 + sign * 85, 73 - sign * 26, r + 7, _paper);
    _spark(c, 120 + sign * 85, 73 - sign * 26, r, _cyan);
  }
  c.translate(120, 168 + 4 * arc);
  c.rotate(-.09);
  _cut(
    c,
    _poly([(-99, 44), (-88, -45), (98, -45), (90, 36), (76, 44)]),
    _grape,
  );
  c.scale(.96, .87);
  _word(c, '1UP', _lime, _cyan);
}

void _critical(Canvas c, int frame) {
  const pulse = [1.0, .97, .91, .93, .99, .96, .9, .88, .87, .86, .87, .92];
  final angle = _phase(frame);
  final beat = pulse[frame];
  c.save();
  c.translate(115 + 3 * math.sin(4 * angle), 99);
  c.rotate(-.10 + .05 * math.cos(3 * angle));
  c.scale(beat);
  final heart = Path()
    ..moveTo(0, 76)
    ..cubicTo(-38, 44, -92, 11, -92, -30)
    ..cubicTo(-93, -87, -32, -98, 0, -54)
    ..cubicTo(34, -99, 92, -84, 92, -30)
    ..cubicTo(92, 11, 47, 40, 0, 76)
    ..close();
  _cut(c, heart, _coral);
  _fill(
    c,
    Path()
      ..moveTo(-59, 19)
      ..quadraticBezierTo(22, 49, 87, -37)
      ..quadraticBezierTo(91, 1, 0, 69),
    _red,
  );
  _line(
    c,
    Path()
      ..moveTo(-73, -46)
      ..quadraticBezierTo(-66, -63, -46, -62),
    7,
    _paper,
  );
  for (final sign in [-1.0, 1.0]) {
    final x = 31 * sign;
    _piece(c, _oval(x, -18, 24, 25), _paper);
    _fill(c, _oval(x - sign * 4 + 3 * math.sin(3 * angle), -10, 6, 9), _ink);
    _line(
      c,
      Path()
        ..moveTo(15 * sign, -50)
        ..lineTo(43 * sign, -40),
      9,
    );
  }
  _line(
    c,
    Path()
      ..moveTo(-24, 25)
      ..lineTo(-12, 15)
      ..lineTo(0, 24)
      ..lineTo(12, 15)
      ..lineTo(24, 25),
    8,
  );
  c.restore();
  c.save();
  c.translate(197, 51 + 13 * math.sin(angle));
  c.rotate(-.19);
  _cut(
    c,
    Path()
      ..moveTo(0, -25)
      ..cubicTo(-53, 43, 51, 43, 0, -25),
    _cyan,
  );
  _fill(c, _oval(-6, 8, 4, 6), _paper);
  c.restore();
  _cut(c, _round(20, 181, 200, 34, 9), _ink);
  for (var i = 0; i < 8; i++) {
    _fill(
      c,
      _round(26 + 24.0 * i, 187, 20, 22, 3),
      i == 0
          ? Color.lerp(_red, _coral, (beat - .86) * 7)!
          : const Color(0xff37324f),
    );
  }
  c.translate(120, 159);
  c.scale(.75, .55);
  _word(c, '1HP', _paper, _red);
}

void _rage(Canvas c, int frame) {
  final angle = _phase(frame);
  final flick = math.sin(angle * 2);
  final flare = math.cos(angle * 3);
  final fire = Path()
    ..moveTo(46, 147)
    ..cubicTo(11, 112, 43, 80, 36 + 9 * flare, 50 + 9 * flick)
    ..quadraticBezierTo(67, 61, 67, 85)
    ..cubicTo(91, 61, 79, 38, 129 + 14 * flick, 24 - 8 * flare)
    ..cubicTo(112, 50, 153, 61, 145, 80)
    ..quadraticBezierTo(172, 72, 174 - 10 * flick, 39 + 11 * flare)
    ..cubicTo(181, 56, 234, 108, 191, 146)
    ..close();
  _cut(c, fire, _orange);
  _fill(
    c,
    Path()
      ..moveTo(54, 135)
      ..lineTo(51, 87)
      ..lineTo(79, 105)
      ..quadraticBezierTo(88, 75, 110 - 9 * flare, 53 + 9 * flick)
      ..quadraticBezierTo(115, 88, 139, 97)
      ..lineTo(181 + 9 * flick, 71 - 9 * flare)
      ..lineTo(185, 135),
    _gold,
  );
  c.translate(120 + 4 * flare, 144 + 4 * flick);
  c.rotate(.066 * math.cos(5 * angle) - .06);
  final pad = Path()
    ..moveTo(-95, 29)
    ..lineTo(-80, -25)
    ..quadraticBezierTo(-74, -47, -51, -47)
    ..lineTo(51, -47)
    ..quadraticBezierTo(74, -47, 80, -25)
    ..lineTo(95, 29)
    ..cubicTo(103, 60, 73, 73, 55, 50)
    ..lineTo(40, 31)
    ..lineTo(-40, 31)
    ..lineTo(-55, 50)
    ..cubicTo(-73, 73, -103, 60, -95, 29);
  _cut(c, pad, _red);
  _fill(
    c,
    Path()
      ..moveTo(-86, 22)
      ..lineTo(-74, -23)
      ..quadraticBezierTo(-70, -42, -50, -42)
      ..lineTo(50, -42)
      ..quadraticBezierTo(70, -42, 74, -23)
      ..lineTo(86, 22)
      ..quadraticBezierTo(90, 46, 67, 35)
      ..lineTo(46, 18)
      ..lineTo(-46, 18)
      ..lineTo(-67, 35)
      ..quadraticBezierTo(-90, 46, -86, 22),
    _coral,
  );
  _line(
    c,
    Path()
      ..moveTo(-65, -23)
      ..quadraticBezierTo(-61, -34, -49, -34),
    6,
    _paper,
  );
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.scale(sign, 1);
    _piece(
      c,
      Path()
        ..moveTo(6, -11)
        ..lineTo(37, -29)
        ..cubicTo(43, -3, 15, 7, 6, -11),
      _paper,
      border: 6,
    );
    _fill(c, _oval(20, -10, 5, 7), _ink);
    _line(
      c,
      Path()
        ..moveTo(4, -10)
        ..lineTo(37, -30),
      8,
    );
    c.restore();
  }
  _piece(c, _round(-21, 8, 42, 18 - 4 * flick, 8), _paper, border: 6);
  _line(
    c,
    Path()
      ..moveTo(0, 9)
      ..lineTo(0, 22 - 4 * flick),
    4,
  );
  final cross = Path()
    ..moveTo(-61, -10)
    ..lineTo(-61, 13)
    ..moveTo(-73, 1)
    ..lineTo(-49, 1);
  _line(c, cross, 17);
  _line(c, cross, 8, _paper);
  for (final (x, y, color) in [
    (61.0, -12.0, _gold),
    (74.0, 1.0, _lime),
    (61.0, 14.0, _pink),
    (48.0, 1.0, _cyan),
  ]) {
    _piece(c, _oval(x, y, 6), color, border: 4);
  }
}
