part of 'sticker_pack.dart';

void _pressF(Canvas c, int frame) {
  // The cursor leads the switch down, then the key springs back past rest.
  const travel = [0, 0, 0, 6, 24, 30, 30, 21, 5, -3, -1, 0];
  const approach = [12, 8, 2, 0, 0, 0, 0, 0, 2, 6, 10, 12];
  final press = travel[frame].toDouble();
  final top = 35 + press;
  c.translate(108, 110);
  c.rotate(-.14);
  c.translate(-108, -110);
  final key = Path()
    ..moveTo(30, 173)
    ..lineTo(41, top + 19)
    ..quadraticBezierTo(43, top, 63, top)
    ..lineTo(154, top)
    ..quadraticBezierTo(174, top, 176, top + 19)
    ..lineTo(187, 173)
    ..quadraticBezierTo(189, 193, 168, 193)
    ..lineTo(49, 193)
    ..quadraticBezierTo(28, 193, 30, 173)
    ..close();
  _cut(c, key, _grape);
  _fill(c, _poly([(36, 177), (49, top + 40), (66, top + 94)]), _violet);
  _fill(c, _round(49, 179, 115, 6, 3), press > 20 ? _lime : _cyan);
  _piece(c, _round(41, top, 135, 109, 21), _violet, border: 8);
  _fill(c, _round(49, top + 7, 119, 88, 15), _cyan);
  _line(
    c,
    Path()
      ..moveTo(57, top + 29)
      ..quadraticBezierTo(57, top + 15, 71, top + 15)
      ..lineTo(88, top + 15),
    6,
    _paper,
  );
  c.save();
  c.translate(107, top + 51);
  _word(c, 'F', press > 20 ? _lime : _paper, _grape);
  c.restore();
  for (final sign in [-1.0, 1.0]) {
    final x = sign < 0 ? 34.0 : 197.0;
    final y = top + 9 + sign * 11;
    final r = 11 + press * .45;
    _spark(c, x, y, r, _paper);
    _spark(c, x, y, r * .65, _gold);
  }
  c.translate(134 + approach[frame] * 1.5, top + 70 + approach[frame]);
  _cut(
    c,
    _poly([(0, 0), (62, 35), (39, 41), (53, 66), (34, 76), (20, 51), (3, 67)]),
    _paper,
  );
  _fill(c, _poly([(8, 15), (42, 33), (24, 36), (11, 47)]), _violet);
}

void _lag(Canvas c, int frame) {
  const signal = [3, 3, 2, 1, 0, 0, 1, 2, 1, 0, 1, 2];
  final bars = signal[frame];
  final glitch = bars == 0;
  c.translate(160, 146);
  c.rotate(-.08);
  final panel = _poly([
    (-124, -51),
    (-100, -51),
    (-100, -65),
    (111, -65),
    (111, -48),
    (128, -48),
    (128, -11),
    (112, -11),
    (112, 4),
    (135, 4),
    (135, 47),
    (101, 47),
    (101, 65),
    (-109, 65),
    (-109, 50),
    (-130, 50),
    (-130, 20),
    (-115, 20),
    (-115, 4),
    (-124, 4),
  ]);
  _cut(c, panel, _ink);
  _fill(c, _poly([(-124, -51), (-66, -51), (-66, -41), (-124, -41)]), _cyan);
  _fill(c, _poly([(62, 45), (134, 45), (134, 35), (62, 35)]), _coral);
  for (final sign in [-1.0, 1.0]) {
    final x = (glitch ? 133 : 114) * sign;
    _fill(c, _round(x - 11, sign * 26, 22, 7, 1), _paper);
    _fill(c, _round(x - 9, sign * 26 - 10, 13, 5, 1), _cyan);
  }
  // A dropped signal offsets one scan band of the lettering.
  for (final split in [false, if (glitch) true]) {
    c.save();
    if (glitch) {
      c.clipRect(
        const Rect.fromLTRB(-130, -14, 130, 8),
        clipOp: split ? ClipOp.intersect : ClipOp.difference,
      );
      c.translate(split ? 16 : -5, 0);
    }
    c.scale(1.15);
    _word(c, 'LAG', split ? _coral : _paper, glitch ? _cyan : _coral);
    c.restore();
  }
  c.translate(0, -63);
  for (var i = 3; i >= 1; i--) {
    final w = i * 16.0;
    final arc = Path()
      ..moveTo(-w, -w * .74)
      ..quadraticBezierTo(0, -w * 1.58, w, -w * .74);
    _line(c, arc, 27, _paper);
    _line(c, arc, 19);
    _line(c, arc, 10, i <= bars ? _cyan : _red);
  }
  _piece(c, _oval(0, 4, 10), glitch ? _coral : _paper, border: 6);
}

void _clutch(Canvas c, int frame) {
  final flap = math.cos(_phase(frame));
  c.translate(160, 120 + 5 * flap);
  for (final sign in [-1.0, 1.0]) {
    c.save();
    c.scale(sign, 1);
    c.translate(40, -23);
    c.rotate(-.18 * flap);
    final wing = Path()
      ..moveTo(0, -25)
      ..quadraticBezierTo(67, -34, 90, -67)
      ..quadraticBezierTo(97, -40, 75, -19)
      ..lineTo(92, -23)
      ..quadraticBezierTo(87, 8, 57, 14)
      ..lineTo(71, 19)
      ..quadraticBezierTo(55, 45, 3, 36)
      ..close();
    _cut(c, wing, _cyan);
    _fill(
      c,
      Path()
        ..moveTo(5, -19)
        ..quadraticBezierTo(62, -28, 84, -50)
        ..quadraticBezierTo(76, -21, 37, -8)
        ..lineTo(76, -12)
        ..quadraticBezierTo(58, 8, 9, 10),
      _paper,
    );
    c.restore();
  }
  final shield = _poly([
    (-62, -48),
    (0, -77),
    (62, -48),
    (53, 38),
    (0, 83),
    (-53, 38),
  ]);
  _cut(c, shield, _gold);
  _fill(c, _poly([(-46, 34), (46, 34), (0, 73)]), _orange);
  _fill(c, _poly([(-20, 44), (20, 44), (0, 62)]), _paper);
  final r = 18 + 6 * flap;
  _spark(c, 0, -62, r + 6, _ink);
  _spark(c, 0, -62, r, _paper);
  c.rotate(-.075 + .04 * math.sin(_phase(frame)));
  c.scale(.955 + .035 * flap);
  final ribbon = _poly([
    (-143, -40),
    (142, -40),
    (128, 0),
    (138, 42),
    (-142, 42),
    (-130, 0),
  ]);
  _cut(c, ribbon, _grape);
  c.scale(.69, .81);
  _word(c, 'CLUTCH!', _lime, _coral);
}

void _buffering(Canvas c, int frame) {
  final angle = _phase(frame);
  final bob = 3 * math.sin(angle);
  c.translate(0, bob);
  final frog = Path()
    ..moveTo(19, 156)
    ..quadraticBezierTo(19, 137, 36, 120)
    ..cubicTo(25, 61, 91, 51, 107, 95)
    ..quadraticBezierTo(120, 92, 133, 95)
    ..cubicTo(149, 51, 215, 61, 204, 120)
    ..quadraticBezierTo(221, 137, 221, 156)
    ..cubicTo(221, 235, 19, 235, 19, 156);
  _cut(c, frog, _lime);
  _fill(
    c,
    Path()
      ..moveTo(32, 174)
      ..quadraticBezierTo(116, 213, 207, 174)
      ..cubicTo(184, 222, 55, 222, 32, 174),
    const Color(0xff8ac644),
  );
  for (final sign in [-1.0, 1.0]) {
    final x = 120 + sign * 51;
    _piece(c, _oval(x, 111, 28, 31), _paper);
    _fill(
      c,
      _oval(
        x + sign * 7 + 6 * math.cos(angle),
        108 + 8 * math.sin(angle),
        7,
        10,
      ),
      _ink,
    );
    _fill(c, _oval(x + 4 * sign, 155, 14, 7), _pink);
  }
  _piece(
    c,
    Path()
      ..moveTo(118, 164)
      ..lineTo(149, 164)
      ..cubicTo(160, 212 + bob, 114, 206 + bob, 118, 164),
    _coral,
    border: 6,
  );
  _line(
    c,
    Path()
      ..moveTo(133, 169)
      ..lineTo(134, 179),
    5,
    _red,
  );
  _line(
    c,
    Path()
      ..moveTo(80, 164)
      ..lineTo(160, 164),
    8,
  );
  c.translate(120, 50 - 2 * bob);
  _cut(c, _oval(0, 0, 31), _ink);
  c.rotate(angle);
  for (var i = 0; i < 8; i++) {
    _fill(c, _oval(0, -21, 3.5 + i * .6), i > 4 ? _cyan : _blue);
    c.rotate(math.pi / 4);
  }
}
