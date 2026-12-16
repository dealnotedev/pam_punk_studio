part of 'sticker_pack.dart';

void _dumpster(Canvas c, int frame) {
  final t = _phase(frame);
  final sway = 12 * math.sin(t);
  final flicker = 10 * math.cos(2 * t + .4);
  final fire = Path()
    ..moveTo(46, 111)
    ..quadraticBezierTo(30, 87, 43 - sway, 54 + flicker)
    ..quadraticBezierTo(53, 70, 76, 73)
    ..cubicTo(69, 42, 106 + sway, 38, 110 + sway, 26 - flicker)
    ..quadraticBezierTo(144, 40, 141, 67)
    ..quadraticBezierTo(166, 59, 170 - sway, 36 + flicker)
    ..quadraticBezierTo(196, 65, 183, 86)
    ..quadraticBezierTo(198, 82, 204 + sway, 69)
    ..quadraticBezierTo(211, 94, 196, 111)
    ..close();
  _cut(c, fire, _orange);
  _fill(
    c,
    Path()
      ..moveTo(67, 105)
      ..quadraticBezierTo(67, 87, 94, 72 + flicker / 2)
      ..quadraticBezierTo(100, 85, 109, 83)
      ..quadraticBezierTo(108, 72, 120 + sway, 56 - flicker)
      ..quadraticBezierTo(140, 92, 165, 69 + flicker / 2)
      ..lineTo(164, 105),
    _gold,
  );
  for (final (x, y) in [(33.0, 26 - sway / 2), (210.0, 34 + 6 * math.cos(t))]) {
    _spark(c, x, y, 15 + flicker / 3, _paper);
    _spark(c, x, y, 9 + flicker / 3, _gold);
  }
  for (final x in [67.0, 173.0]) {
    _cut(c, _oval(x, 206, 13), _ink);
    _fill(c, _oval(x, 206, 5), _violet);
  }
  final bin = _poly([(31, 110), (209, 110), (191, 190), (49, 190)]);
  _cut(c, bin, _blue);
  _fill(c, _poly([(41, 124), (191, 124), (177, 179), (53, 179)]), _cyan);
  _cut(c, _round(19, 99, 202, 19, 7), _cyan);
  _fill(c, _round(32, 104, 51, 5, 3), _paper);
  for (final x in [82.0, 158.0]) {
    _line(
      c,
      Path()
        ..moveTo(x - 11, 148)
        ..quadraticBezierTo(x, 130, x + 11, 148),
      8,
    );
    _fill(c, _oval(x, 161, 10, 5), _pink);
  }
  _fill(
    c,
    Path()
      ..moveTo(97, 150)
      ..lineTo(143, 150)
      ..cubicTo(140, 187, 100, 187, 97, 150),
    _ink,
  );
  _fill(c, _oval(120, 168, 10, 5), _coral);
}

void _tea(Canvas c, int frame) {
  final t = _phase(frame);
  for (final x in [76.0, 133.0]) {
    final bend = 15 * math.cos(t + x / 25);
    final curl = Path()
      ..moveTo(x, 65)
      ..cubicTo(x + 26, 46, x - 28, 44, x + bend, 24 + bend / 2);
    _line(c, curl, 24, _paper);
    _line(c, curl, 12);
  }
  _cut(c, _oval(111, 198, 93, 18), _pink);
  _fill(c, _oval(112, 196, 74, 10), _red);
  final handle = Path()
    ..moveTo(162, 113)
    ..cubicTo(234, 67, 239, 159, 152, 165);
  _line(c, handle, 39, _paper);
  _line(c, handle, 26);
  _line(c, handle, 12, _violet);
  final cup = Path()
    ..moveTo(26, 95)
    ..cubicTo(30, 230, 177, 230, 181, 95)
    ..close();
  _cut(c, cup, _grape);
  _fill(
    c,
    Path()
      ..moveTo(31, 101)
      ..cubicTo(40, 214, 161, 210, 166, 101),
    _violet,
  );
  _piece(c, _oval(103, 94, 78, 18), _paper);
  _fill(c, _oval(103, 96, 64, 11), _orange);
  _fill(c, _oval(127, 94, 22, 3), _gold);
  _line(
    c,
    Path()
      ..moveTo(70, 97)
      ..quadraticBezierTo(28, 94, 31, 143),
    5,
  );
  c.save();
  c.translate(31, 139);
  c.rotate(.16 * math.sin(t));
  _cut(c, _poly([(-12, 8), (0, -2), (12, 8), (12, 31), (-12, 31)]), _lime);
  _fill(c, _oval(0, 12, 4), _ink);
  c.restore();
  for (final x in [79.0, 136.0]) {
    final eye = Path()
      ..moveTo(x - 16, 133)
      ..lineTo(x + 16, 133)
      ..cubicTo(x + 13, 158, x - 13, 158, x - 16, 133);
    _piece(c, eye, _paper, border: 6);
    _fill(c, _oval(x + 6, 140, 7, 10), _ink);
    final y = x < 100 ? 124.0 : 123 + 3 * math.cos(t * 2);
    _line(
      c,
      Path()
        ..moveTo(x - 10, y)
        ..quadraticBezierTo(x, y - 6, x + 10, y + 1),
      5,
    );
  }
  _line(
    c,
    Path()
      ..moveTo(94, 162)
      ..quadraticBezierTo(113, 174, 127, 158),
    7,
  );
}

void _kernel(Canvas c, double x, double y, double angle) {
  c.save();
  c.translate(x, y);
  c.rotate(angle);
  final puff = Path()
    ..moveTo(-11, -9)
    ..cubicTo(-12, -25, 14, -23, 12, -8)
    ..cubicTo(29, -6, 18, 19, 6, 12)
    ..cubicTo(-2, 26, -19, 13, -15, 7)
    ..cubicTo(-26, 5, -23, -11, -11, -9);
  _line(c, puff, 16, _paper);
  _piece(c, puff, _gold, border: 6);
  _fill(c, _oval(-1, -10, 6, 4), _paper);
  _fill(c, _oval(3, 4, 7, 6), _orange);
  c.restore();
}

void _popcorn(Canvas c, int frame) {
  final t = _phase(frame);
  for (var i = 0; i < 3; i++) {
    final phase = t + i * math.pi * 2 / 3;
    final lift = (1 + math.cos(phase)) / 2;
    _kernel(c, 120 + (i - 1) * (37 + lift * 36), 88 - lift * 54, phase);
  }
  final heap = Path()
    ..moveTo(47, 98)
    ..cubicTo(15, 76, 52, 49, 68, 69)
    ..quadraticBezierTo(81, 41, 103, 64)
    ..quadraticBezierTo(133, 40, 143, 69)
    ..quadraticBezierTo(170, 47, 180, 74)
    ..cubicTo(197, 60, 225, 86, 193, 100)
    ..close();
  _cut(c, heap, _gold);
  for (final (x, y) in [(84.0, 73.0), (120.0, 73.0), (162.0, 76.0)]) {
    _fill(c, _oval(x, y, 8, 5), _orange);
    _fill(c, _oval(x + 5, y - 8, 5, 3), _paper);
  }
  _cut(c, _poly([(43, 98), (197, 98), (175, 215), (65, 215)]), _red);
  _fill(c, _poly([(50, 105), (190, 105), (172, 198), (67, 198)]), _coral);
  for (final i in [-1.0, 0.0, 1.0]) {
    final top = 120 + 48 * i;
    final bottom = 120 + 34 * i;
    _fill(
      c,
      _poly([
        (top - 12, 106),
        (top + 12, 106),
        (bottom + 8, 210),
        (bottom - 8, 210),
      ]),
      _paper,
    );
  }
  _cut(c, _round(33, 92, 174, 19, 6), _paper);
  for (final x in [90.0, 150.0]) {
    _piece(c, _oval(x, 139, 31, 34), _paper, border: 8);
    final look = x + 8 * math.sin(t);
    _fill(c, _oval(look, 138, 18, 22), _ink);
    _fill(c, _oval(look - 5, 129, 6), _paper);
    _fill(c, _oval(look + 9, 145, 3), _cyan);
  }
  _fill(c, _oval(120, 186, 11, 12 + 4 * math.cos(t)), _ink);
}

void _meltdown(Canvas c, int frame) {
  final t = _phase(frame);
  final sag = 7 * math.sin(t);
  final drip = 12 * math.cos(t);
  final goo = Path()
    ..moveTo(34, 110)
    ..cubicTo(36, -3, 200, -4, 199, 105)
    ..lineTo(199, 141 + drip)
    ..cubicTo(199, 159 + drip, 175, 159 + drip, 175, 141 + drip)
    ..cubicTo(175, 127, 158, 126, 158, 145)
    ..lineTo(158, 171)
    ..cubicTo(158, 190, 220, 168, 220, 192)
    ..cubicTo(220, 215, 174, 199, 148, 212)
    ..cubicTo(120, 226, 91, 207, 62, 207)
    ..cubicTo(9, 207, 9, 179, 49, 176)
    ..cubicTo(86, 173, 73, 122, 63, 122)
    ..cubicTo(54, 122, 60, 149 - drip, 46, 149 - drip)
    ..cubicTo(29, 149 - drip, 34, 133 - drip, 34, 110);
  _cut(c, goo, _gold);
  _fill(
    c,
    Path()
      ..moveTo(38, 196)
      ..cubicTo(89, 200, 99, 182, 99, 167 + sag)
      ..cubicTo(99, 157 + sag, 118, 157 + sag, 118, 170 + sag)
      ..cubicTo(118, 213, 184, 183, 211, 192)
      ..cubicTo(166, 194, 157, 204, 124, 210)
      ..cubicTo(105, 210, 66, 199, 38, 196),
    _orange,
  );
  _line(
    c,
    Path()
      ..moveTo(68, 73)
      ..quadraticBezierTo(81, 47, 109, 44),
    9,
    _paper,
  );
  _fill(c, _oval(128, 44, 5), _paper);
  final sweat = Path()
    ..moveTo(185, 27 + sag)
    ..cubicTo(144, 83 + sag, 226, 83 + sag, 185, 27 + sag);
  _cut(c, sweat, _cyan);
  _fill(c, _oval(181, 54 + sag, 4, 6), _paper);
  for (final (x, y) in [(84.0, 88.0), (151.0, 98 + sag)]) {
    _fill(
      c,
      Path()
        ..moveTo(x - 11, y)
        ..lineTo(x + 11, y + 4)
        ..cubicTo(x + 10, y + 35, x - 10, y + 31, x - 11, y),
      _ink,
    );
    _line(
      c,
      Path()
        ..moveTo(x - 16, y)
        ..lineTo(x + 16, y + 5),
      6,
    );
  }
  _line(
    c,
    Path()
      ..moveTo(85, 128)
      ..cubicTo(110, 116, 113, 164 + sag, 140, 140 + sag),
    9,
  );
  _fill(c, _oval(70, 188, 13, 4), _paper);
  _fill(c, _oval(97, 187, 5, 4), _paper);
}
