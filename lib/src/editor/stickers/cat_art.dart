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

void _yesCat(Canvas c, int frame) => _tabbyCat(c, nod: frame.toDouble());

void _noCat(Canvas c, int frame) {
  // The second pose mirrors the whole head, including the tilt of the ears.
  if (frame == 1) {
    c.translate(240, 0);
    c.scale(-1, 1);
  }
  _tabbyCat(c, turned: true);
}

void _tabbyCat(Canvas c, {double nod = 0, bool turned = false}) {
  const fur = Color(0xff9e794a);
  const stripe = Color(0xff684122);
  const chin = Color(0xff816948);
  const cream = Color(0xffbea06f);
  const russet = Color(0xff774223);
  const shadow = Color(0xff432616);
  const eye = Color(0xff1b120c);

  c.translate(0, 6 * nod);
  final bottom = 216 - 5 * nod;
  final head = Path()
    ..moveTo(31, 63)
    ..quadraticBezierTo(29, 44, 36, 28)
    ..quadraticBezierTo(39, 22, 47, 27)
    ..lineTo(65, 38)
    ..quadraticBezierTo(79, 31, 94, 29)
    ..lineTo(101, 21)
    ..lineTo(111, 26)
    ..quadraticBezierTo(146, 15, 179, 29)
    ..lineTo(198, 17)
    ..quadraticBezierTo(206, 12, 209, 23)
    ..quadraticBezierTo(214, 39, 211, 57)
    ..cubicTo(227, 80, 226, 129, 221, 157)
    ..cubicTo(215, 203, 175, bottom, 118, bottom)
    ..cubicTo(48, bottom, 21, 190, 17, 152)
    ..cubicTo(12, 118, 14, 85, 31, 63)
    ..close();
  _line(c, head, 22, _paper);
  _fill(c, head, fur);
  c.save();
  c.clipPath(head);
  final jaw = 134 + 18 * nod;
  _fill(
    c,
    Path()
      ..moveTo(14, jaw - 23)
      ..cubicTo(65, jaw + 40, 184, jaw + 28, 227, jaw - 39)
      ..lineTo(226, 220)
      ..lineTo(14, 220),
    chin,
  );
  _fill(
    c,
    Path()
      ..moveTo(14, jaw - 7)
      ..quadraticBezierTo(46, jaw + 29, 108, jaw + 42)
      ..lineTo(96, jaw + 47)
      ..quadraticBezierTo(154, jaw + 49, 211, jaw + 2)
      ..quadraticBezierTo(182, jaw + 39, 147, jaw + 53)
      ..lineTo(159, jaw + 55)
      ..quadraticBezierTo(84, jaw + 89, 14, jaw + 12),
    const Color(0xff59442f),
  );
  final brow = 46 + 10 * nod;
  _fill(
    c,
    Path()
      ..moveTo(79, 28)
      ..lineTo(100, 21)
      ..quadraticBezierTo(88, 33, 86, brow)
      ..lineTo(80, brow - 5)
      ..lineTo(75, brow + 4)
      ..close()
      ..moveTo(112, 20)
      ..lineTo(144, 14)
      ..lineTo(126, brow + 10)
      ..lineTo(121, brow)
      ..lineTo(111, brow + 9)
      ..close()
      ..moveTo(149, 18)
      ..lineTo(173, 23)
      ..lineTo(153, brow - 3)
      ..lineTo(155, brow - 11)
      ..lineTo(148, brow - 6),
    stripe,
  );
  for (final side in [-1.0, 1.0]) {
    c.save();
    c.translate(120, 88 + 15 * nod - 4 * side);
    c.scale(side, 1);
    _fill(c, _poly([(108, -21), (70, 4), (110, -4)]), stripe);
    _fill(c, _poly([(107, 5), (83, 14), (108, 15)]), stripe);
    c.restore();
  }
  c.restore();
  _line(c, head, 9);
  _fill(c, _poly([(41, 51), (42, 35), (57, 44)]), shadow);
  _fill(c, _poly([(188, 34), (201, 25), (204, 47)]), shadow);

  // The far eye is smaller and lower in the tilted, wide-angle view.
  for (final side in [-1.0, 1.0]) {
    final x = turned ? 116 + side * 62 : 116 + side * (60 + 3 * nod);
    final y = (turned ? 61 : 63) - side * 5 + 13 * nod;
    final r = turned && side < 0 ? 15.5 : 19 + 2 * side;
    _fill(c, _oval(x, y, r + 1, r - 3 + 3 * nod), eye);
    _fill(c, _oval(x - 6, y - 5, 3.5), _paper);
  }

  c.translate(111, 90 + 19 * nod);
  c.rotate(-.055);
  // The nose swings farther than the cheeks in the wide-angle view.
  final noseX = turned ? -10.0 : 0.0;
  _fill(
    c,
    Path()
      ..moveTo(-74, 46)
      ..quadraticBezierTo(-8, 102, 89, 43)
      ..quadraticBezierTo(20, 28, -74, 46),
    eye,
  );
  final lip = Path()
    ..moveTo(-74, 44)
    ..cubicTo(-63, 59, noseX - 26, 66, noseX, 54)
    ..cubicTo(noseX + 29, 65, 70, 60, 89, 42);
  _fill(
    c,
    Path.from(lip)
      ..cubicTo(112, 6, 43, -8, 0, -2)
      ..cubicTo(-42, -7, -95, 10, -74, 44),
    cream,
  );
  _line(
    c,
    Path()
      ..moveTo(noseX, 54)
      ..lineTo(noseX, 16),
    6,
    shadow,
  );
  _line(c, lip, 6, eye);
  for (final side in [-1.0, 1.0]) {
    c.save();
    c.scale(side, 1);
    _fill(c, _oval(37, 26, 3), stripe);
    _fill(c, _oval(47, 34, 3), stripe);
    _line(
      c,
      Path()
        ..moveTo(55, 21)
        ..lineTo(81, 16)
        ..moveTo(58, 31)
        ..lineTo(82, 32),
      4,
      shadow,
    );
    c.restore();
  }

  c.translate(noseX, 0);
  final nose = Path()
    ..moveTo(-38, -6)
    ..cubicTo(-38, -22, 36, -24, 38, -8)
    ..cubicTo(39, 3, 14, 24, 0, 24)
    ..cubicTo(-12, 24, -37, 4, -38, -6)
    ..close();
  _fill(c, nose, russet);
  _line(c, nose, 6, shadow);
  _line(
    c,
    Path()
      ..moveTo(-19, -9)
      ..quadraticBezierTo(-12, -12, -3, -12),
    4,
    fur,
  );
  for (final side in [-1.0, 1.0]) {
    c.save();
    c.scale(side, 1);
    _fill(
      c,
      Path()
        ..moveTo(11, 12)
        ..cubicTo(16, -2, 28, -5, 33, 2)
        ..lineTo(23, 12)
        ..quadraticBezierTo(19, 9, 11, 12),
      eye,
    );
    c.restore();
  }
}
