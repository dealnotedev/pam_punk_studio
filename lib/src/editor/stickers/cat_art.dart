part of 'sticker_pack.dart';

// The cats share a tufted silhouette. The lower jaw stretches independently
// so opening a mouth doesn't pull the forehead or the ears down with it.
void _catHead(Canvas c, Color fur, Color shade, {double jaw = 0}) {
  final head = Path()
    ..moveTo(-84, -27)
    ..quadraticBezierTo(-89, -65, -81, -88)
    ..quadraticBezierTo(-77, -100, -63, -92)
    ..lineTo(-28, -67)
    ..quadraticBezierTo(0, -74, 28, -67)
    ..lineTo(63, -92)
    ..quadraticBezierTo(77, -100, 81, -88)
    ..quadraticBezierTo(89, -65, 84, -27)
    ..quadraticBezierTo(93, -15, 97, 10)
    ..lineTo(88, 9)
    ..lineTo(98, 32)
    ..lineTo(87, 31)
    ..cubicTo(79, 67, 48, 82 + jaw, 0, 82 + jaw)
    ..cubicTo(-48, 82 + jaw, -79, 67, -87, 31)
    ..lineTo(-98, 32)
    ..lineTo(-88, 9)
    ..lineTo(-97, 10)
    ..quadraticBezierTo(-93, -15, -84, -27)
    ..close();
  _cut(c, head, fur);
  _fill(
    c,
    Path()
      ..moveTo(-78, 43)
      ..cubicTo(-34, 81 + jaw, 54, 76 + jaw, 82, 25)
      ..cubicTo(72, 63, 42, 76 + jaw, 0, 76 + jaw)
      ..quadraticBezierTo(-57, 76 + jaw, -78, 43),
    shade,
  );
  _fill(
    c,
    _poly([(-23, -63), (23, -63), (13, -47), (4, -55), (-6, -39)]),
    shade,
  );
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.scale(sign, 1);
    _piece(
      c,
      Path()
        ..moveTo(47, -57)
        ..lineTo(69, -75)
        ..lineTo(71, -39)
        ..quadraticBezierTo(59, -51, 47, -57),
      _pink,
      border: 5,
    );
    _fill(c, _oval(62, 29, 13, 7), _pink);
    _line(
      c,
      Path()
        ..moveTo(72, 16)
        ..lineTo(86, 12)
        ..moveTo(75, 26)
        ..lineTo(92, 29),
      5,
    );
    c.restore();
  }
}

void _catNose(Canvas c, double y) {
  _line(c, _poly([(-6, y), (6, y), (0, y + 5)]), 6);
}

void _catSmile(Canvas c) {
  _line(
    c,
    Path()
      ..moveTo(-23, 24)
      ..quadraticBezierTo(-12, 40, 0, 22)
      ..quadraticBezierTo(12, 40, 23, 24),
    7,
  );
}

void _keyboardCat(Canvas c, int frame) {
  final beat = math.cos(2 * _phase(frame));
  c.save();
  c.translate(120, 97 + 5 * beat.abs());
  c.rotate(.055 * beat);
  c.scale(.84);
  _catHead(c, _cyan, _blue);
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.scale(sign, 1);
    _piece(c, _oval(36, -3, 26, 24), _paper);
    _fill(c, _oval(31, 4, 11, 14), _ink);
    _fill(c, _oval(35, -2, 4), _paper);
    _line(
      c,
      Path()
        ..moveTo(9, -14)
        ..lineTo(58, -34),
      10,
    );
    c.restore();
  }
  _catNose(c, 11);
  _piece(c, _round(-28, 26, 56, 18, 8), _paper);
  _line(
    c,
    Path()
      ..moveTo(-9, 29)
      ..lineTo(-9, 43)
      ..moveTo(9, 29)
      ..lineTo(9, 43),
    4,
  );
  c.restore();

  c.translate(0, 7);
  _cut(
    c,
    _poly([
      (35, 149),
      (205, 149),
      (220, 196),
      (220, 216),
      (20, 216),
      (20, 196),
    ]),
    _grape,
  );
  _fill(c, _poly([(35, 149), (205, 149), (220, 200), (20, 200)]), _ink);
  const colors = [_pink, _gold, _lime, _cyan, _violet, _paper];
  for (var i = 0; i < 8; i++) {
    _fill(
      c,
      _round(38 + i * 21.0, 157, 17, 14, 3),
      colors[(i + frame ~/ 2) % colors.length],
    );
  }
  for (final x in [32.0, 55.0, 166.0, 189.0]) {
    _fill(c, _round(x, 177, 19, 15, 3), _violet);
  }
  _fill(c, _round(78, 177, 84, 15, 3), _paper);
  for (final sign in [-1.0, 1.0]) {
    final lift = (1 - sign * beat) / 2;
    c.save();
    c.translate(120, 0);
    c.scale(sign, 1);
    c.translate(58 + 13 * lift, 163 - 50 * lift);
    c.rotate(.15 - .45 * lift);
    final paw = _oval(0, 0, 27 + beat.abs(), 23 - 3 * sign * beat);
    _line(c, paw, 17, _paper);
    _piece(c, paw, _cyan);
    _line(
      c,
      Path()
        ..moveTo(-9, 9)
        ..lineTo(-9, 17)
        ..moveTo(9, 9)
        ..lineTo(9, 17),
      5,
    );
    c.restore();
  }
}

void _popCat(Canvas c, int frame) {
  const poses = [1.0, .95, .87, .42, .0, .0, .0, .0, .0, .27, .85, 1.08];
  final pop = poses[frame];
  c.translate(120, 120 - 6 * pop);
  c.scale(1.04 - .08 * pop, .90 + .11 * pop);
  _catHead(c, _gold, _orange, jaw: 18 * pop);
  for (final x in [-44.0, 44.0]) {
    final y = -4 - 13 * pop;
    if (frame == 5) {
      _line(
        c,
        Path()
          ..moveTo(x - 14, y)
          ..lineTo(x + 14, y),
        8,
      );
    } else {
      _fill(c, _oval(x, y, 17, 18 + 3 * pop), _ink);
      _fill(c, _oval(x - 5, y - 7, 6), _paper);
      _fill(c, _oval(x + 6, y + 6, 3), _paper);
    }
  }
  _catNose(c, 8 - 22 * pop);
  if (pop == 0) {
    _catSmile(c);
    return;
  }
  c.translate(0, 28 + 12 * pop);
  c.scale(.5 + .5 * pop, pop);
  _fill(c, _oval(0, 0, 52, 44), _ink);
  _fill(
    c,
    Path()
      ..moveTo(-35, 20)
      ..quadraticBezierTo(-12, -5, 0, 9)
      ..quadraticBezierTo(19, 0, 35, 20)
      ..cubicTo(24, 42, -24, 42, -35, 20),
    _coral,
  );
  _fill(c, _oval(-14, 17, 9, 4), _pink);
  _fill(c, _poly([(-33, -26), (-17, -31), (-20, -14)]), _paper);
}

void _susCat(Canvas c, int frame) {
  const glances = [
    1.0,
    1.0,
    1.0,
    .6,
    -.75,
    -1.0,
    -1.0,
    -1.0,
    -1.0,
    -.65,
    .8,
    1.0,
  ];
  final glance = glances[frame];
  c.translate(120, 126);
  c.rotate(-.065 * math.cos(_phase(frame)));
  _catHead(c, _violet, _grape);
  c.translate(5 * glance, 0);
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.scale(sign, 1);
    final brow = -glance * sign;
    final eye = Path()
      ..moveTo(10, 0)
      ..lineTo(63, -9 - 7 * brow)
      ..cubicTo(64, 31, 9, 29, 10, 0);
    _fill(c, eye, _paper);
    c.save();
    c.clipPath(eye);
    _fill(c, _oval(36 + 15 * sign * glance, 4, 12, 17), _ink);
    _fill(c, _oval(38 + 15 * sign * glance, 3, 3), _paper);
    c.restore();
    _line(c, eye, 6);
    _line(
      c,
      Path()
        ..moveTo(10, -16 - 6 * brow)
        ..quadraticBezierTo(41, -27 - 17 * brow, 60, -24 - 8 * brow),
      8,
    );
    c.restore();
  }
  _catNose(c, 15);
  _line(
    c,
    Path()
      ..moveTo(-19, 45)
      ..quadraticBezierTo(-9, 31, 13, 40)
      ..lineTo(23, 37),
    7,
  );
}

void _vibeCat(Canvas c, int frame) {
  final angle = _phase(frame);
  c.save();
  c.translate(120, 137 + 9 * math.cos(2 * angle));
  c.rotate(.16 * math.sin(angle));
  c.scale(.83);
  _catHead(c, _coral, _red);
  final band = Path()
    ..moveTo(-96, -4)
    ..cubicTo(-106, -149, 106, -149, 96, -4);
  _line(c, band, 38, _paper);
  _line(c, band, 24);
  _line(c, band, 10, _gold);
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.scale(sign, 1);
    _line(
      c,
      Path()
        ..moveTo(19, -11)
        ..quadraticBezierTo(33, 9, 53, -15),
      9,
    );
    _cut(c, _round(75, -32, 40, 81, 18), _violet);
    _piece(c, _round(87, -21, 29, 59, 14), _cyan);
    _line(
      c,
      Path()
        ..moveTo(99, -8)
        ..lineTo(99, 7),
      6,
      _paper,
    );
    c.restore();
  }
  _catNose(c, 6);
  _catSmile(c);
  c.restore();

  for (final sign in [-1.0, 1.0]) {
    final bounce = math.sin(angle) * sign;
    c.save();
    c.translate(120 + 91 * sign, 46 + 12 * bounce);
    c.rotate(-.21 + .22 * bounce);
    final note = _oval(-5, 11, 12, 10)
      ..addPath(
        _poly([(1, 10), (1, -22), (20, -16), (20, -4), (8, -9), (8, 10)]),
        Offset.zero,
      );
    _line(c, note, 12, _paper);
    _fill(c, note, sign < 0 ? _grape : _blue);
    c.restore();
  }
}
