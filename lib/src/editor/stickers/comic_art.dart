part of 'sticker_pack.dart';

// Lettering is drawn as shapes to keep spacing and counters at every scale.
final _letters = <String, Path>{
  '1': _poly([
    (1, 13),
    (20, 0),
    (34, 0),
    (34, 57),
    (48, 57),
    (48, 72),
    (1, 72),
    (1, 57),
    (17, 57),
    (17, 21),
    (1, 30),
  ]),
  'A':
      _poly([
          (0, 72),
          (0, 11),
          (11, 0),
          (37, 0),
          (48, 11),
          (48, 72),
          (31, 72),
          (31, 48),
          (17, 48),
          (17, 72),
        ])
        ..addRect(const Rect.fromLTWH(17, 15, 14, 18))
        ..fillType = PathFillType.evenOdd,
  'C': _poly([
    (11, 0),
    (38, 0),
    (48, 10),
    (48, 26),
    (31, 26),
    (31, 15),
    (17, 15),
    (17, 57),
    (31, 57),
    (31, 46),
    (48, 46),
    (48, 62),
    (38, 72),
    (11, 72),
    (0, 61),
    (0, 11),
  ]),
  'F': _poly([
    (0, 0),
    (48, 0),
    (48, 15),
    (17, 15),
    (17, 29),
    (42, 29),
    (42, 44),
    (17, 44),
    (17, 72),
    (0, 72),
  ]),
  'L': _poly([(0, 0), (17, 0), (17, 57), (48, 57), (48, 72), (0, 72)]),
  'T': _poly([
    (0, 0),
    (48, 0),
    (48, 15),
    (33, 15),
    (33, 72),
    (15, 72),
    (15, 15),
    (0, 15),
  ]),
  'G': _poly([
    (11, 0),
    (38, 0),
    (48, 10),
    (48, 22),
    (31, 22),
    (31, 15),
    (17, 15),
    (17, 57),
    (31, 57),
    (31, 44),
    (24, 44),
    (24, 30),
    (48, 30),
    (48, 61),
    (37, 72),
    (11, 72),
    (0, 61),
    (0, 11),
  ]),
  '!': _poly([(0, 0), (23, 0), (19, 47), (4, 47)])
    ..addRect(const Rect.fromLTWH(3, 55, 17, 17)),
  'N': _poly([
    (0, 72),
    (0, 0),
    (17, 0),
    (33, 37),
    (33, 0),
    (48, 0),
    (48, 72),
    (31, 72),
    (15, 35),
    (15, 72),
  ]),
  'O':
      _poly([
          (10, 0),
          (38, 0),
          (48, 10),
          (48, 62),
          (38, 72),
          (10, 72),
          (0, 62),
          (0, 10),
        ])
        ..addRect(const Rect.fromLTWH(17, 15, 14, 42))
        ..fillType = PathFillType.evenOdd,
  'P':
      _poly([
          (0, 0),
          (38, 0),
          (48, 10),
          (48, 37),
          (38, 47),
          (17, 47),
          (17, 72),
          (0, 72),
        ])
        ..addRect(const Rect.fromLTWH(17, 15, 14, 17))
        ..fillType = PathFillType.evenOdd,
  'E': _poly([
    (0, 0),
    (48, 0),
    (48, 15),
    (17, 15),
    (17, 28),
    (41, 28),
    (41, 43),
    (17, 43),
    (17, 57),
    (48, 57),
    (48, 72),
    (0, 72),
  ]),
  'B':
      _poly([
          (0, 0),
          (37, 0),
          (47, 10),
          (47, 30),
          (41, 35),
          (48, 42),
          (48, 62),
          (38, 72),
          (0, 72),
        ])
        ..addRect(const Rect.fromLTWH(17, 14, 13, 14))
        ..addRect(const Rect.fromLTWH(17, 43, 14, 15))
        ..fillType = PathFillType.evenOdd,
  'R':
      _poly([
          (0, 0),
          (38, 0),
          (48, 10),
          (48, 35),
          (39, 44),
          (50, 72),
          (31, 72),
          (22, 47),
          (17, 47),
          (17, 72),
          (0, 72),
        ])
        ..addRect(const Rect.fromLTWH(17, 15, 14, 17))
        ..fillType = PathFillType.evenOdd,
  'U': _poly([
    (0, 0),
    (17, 0),
    (17, 57),
    (31, 57),
    (31, 0),
    (48, 0),
    (48, 62),
    (38, 72),
    (10, 72),
    (0, 62),
  ]),
  'H': _poly([
    (0, 0),
    (17, 0),
    (17, 28),
    (31, 28),
    (31, 0),
    (48, 0),
    (48, 72),
    (31, 72),
    (31, 44),
    (17, 44),
    (17, 72),
    (0, 72),
  ]),
};

void _word(
  Canvas c,
  String text,
  Color face,
  Color depth, {
  double Function(int)? lift,
}) {
  final word = Path()..fillType = PathFillType.evenOdd;
  final width = text.length * 57 - (text.endsWith('!') ? 34 : 9);
  for (var i = 0; i < text.length; i++) {
    word.addPath(
      _letters[text[i]]!,
      Offset(i * 57 - width / 2, -36 - (lift?.call(i) ?? 0)),
    );
  }
  c.skew(-.09, 0);
  c.translate(0, -2);
  final base = word.shift(const Offset(2, 9));
  _line(c, base, 13);
  _fill(c, base, depth);
  _line(c, word, 10);
  _fill(c, word, face);
}

final _halftone = _burstDots();

Path _burstDots() {
  final dots = Path();
  for (var i = 0; i < 17; i++) {
    for (var j = 0; j < 8; j++) {
      dots.addOval(
        Rect.fromCircle(
          center: Offset(i * 19.0 + (j.isOdd ? 9 : 0), j * 19.0 + 85),
          radius: 1 + j * .6,
        ),
      );
    }
  }
  return dots;
}

void _gg(Canvas c, int frame) {
  // The ink burst winds up before the lettering punches forward.
  const recoil = [0, 2, 5, 6, 7, 9, 13, 18, 13, 1, 3, 2];
  final squeeze = recoil[frame] / 100;
  c.save();
  c.translate(160 * squeeze, 120 * squeeze);
  c.scale(1 - squeeze);
  final burst = _poly([
    (16, 140),
    (57, 111),
    (24, 77),
    (86, 80),
    (70, 31),
    (132, 56),
    (158, 15),
    (184, 56),
    (237, 23),
    (238, 68),
    (295, 51),
    (264, 98),
    (303, 133),
    (249, 140),
    (273, 185),
    (207, 165),
    (193, 219),
    (149, 181),
    (103, 218),
    (102, 171),
    (46, 193),
    (71, 143),
  ]);
  _cut(c, burst, _lime);
  c.clipPath(burst);
  _fill(c, _halftone, const Color(0x55101126));
  c.restore();
  c.translate(159, 113);
  c.rotate(-.19 + .085 * math.sin(_phase(frame)));
  c.scale(1.32 - squeeze + (frame == 9 ? .18 : 0));
  _word(c, 'GG!', _paper, _cyan);
}

void _nope(Canvas c, int frame) {
  const shake = [0, 8, 10, 3, -8, -10, -4, 5, 6, 0, -3, -2];
  final swing = shake[frame].toDouble();
  c.save();
  if (swing != 0) {
    c.translate(160, 120);
    c.rotate(-.035 * swing);
    c.translate(-160, -120);
  }
  _cut(c, _oval(160, 120, 99), _coral);
  _piece(c, _oval(160, 120, 70), _ink);
  _line(
    c,
    Path()
      ..moveTo(101, 63)
      ..lineTo(219, 177),
    29,
    _coral,
  );
  _line(
    c,
    Path()
      ..moveTo(89, 80)
      ..quadraticBezierTo(109, 43, 146, 39),
    5,
    _paper,
  );
  c.restore();
  c.translate(160 + swing, 118);
  c.rotate(-.23 + .018 * swing);
  final plate = _poly([
    (-132, -38),
    (-118, -54),
    (136, -54),
    (128, 38),
    (111, 54),
    (-142, 54),
  ]);
  _cut(c, plate, _red);
  _word(c, 'NOPE', _paper, _coral);
}

void _bruh(Canvas c, int frame) {
  final angle = _phase(frame);
  c.translate(160, 105 - 4 * (1 - math.cos(angle)));
  c.rotate(.055 - .045 * math.sin(angle));
  final bubble = Path()
    ..moveTo(-110, -73)
    ..lineTo(113, -73)
    ..quadraticBezierTo(138, -73, 138, -45)
    ..lineTo(138, 45)
    ..quadraticBezierTo(138, 75, 108, 75)
    ..lineTo(69, 75)
    ..lineTo(79, 109)
    ..lineTo(14, 75)
    ..lineTo(-106, 75)
    ..quadraticBezierTo(-138, 75, -138, 45)
    ..lineTo(-138, -40)
    ..quadraticBezierTo(-138, -73, -110, -73)
    ..close();
  _cut(c, bubble, _violet);
  _line(
    c,
    Path()
      ..moveTo(-113, -56)
      ..lineTo(-72, -56),
    5,
    _paper,
  );
  _line(
    c,
    Path()
      ..moveTo(-60, -56)
      ..lineTo(-54, -56),
    5,
    _paper,
  );
  _line(
    c,
    Path()
      ..moveTo(58, 58)
      ..lineTo(108, 58)
      ..quadraticBezierTo(122, 58, 122, 45),
    8,
    _grape,
  );
  const bounce = [0, 6, 15, 12, 4, -5, -3, 0, 0, 0, 0, 0];
  _word(
    c,
    'BRUH',
    _paper,
    _cyan,
    lift: (i) => bounce[(frame - i) % bounce.length].toDouble(),
  );
}

void _huh(Canvas c, int frame) {
  _cut(
    c,
    _poly([
      (19, 93),
      (62, 78),
      (54, 29),
      (112, 51),
      (146, 17),
      (162, 61),
      (215, 54),
      (194, 116),
      (222, 148),
      (169, 162),
      (148, 216),
      (106, 184),
      (52, 213),
      (60, 154),
      (23, 148),
      (41, 123),
    ]),
    _pink,
  );
  final hook = Path()
    ..moveTo(46, 90)
    ..cubicTo(34, 30, 137, 22, 137, 80)
    ..cubicTo(137, 106, 101, 112, 105, 135)
    ..lineTo(74, 138)
    ..cubicTo(64, 103, 104, 99, 101, 79)
    ..cubicTo(99, 64, 75, 66, 76, 87)
    ..close();
  const hop = [0, -3, 10, 21, 15, 1, -4, -1, 0, 0, 0, 0];
  final question = hop[frame].toDouble();
  final surprise = hop[(frame - 4) % hop.length].toDouble();
  c.save();
  c.translate(-question * .8, question * .75);
  c.skew(question * .006, 0);
  _piece(c, hook, _paper, border: 10);
  c.restore();
  _piece(c, _oval(94, 164 + question * .45, 15), _paper, border: 10);
  c.save();
  c.translate(surprise * .9, -surprise * .7);
  c.skew(-surprise * .006, 0);
  _piece(
    c,
    _poly([(145, 67), (191, 73), (164, 142), (142, 137)]),
    _gold,
    border: 10,
  );
  c.restore();
  _piece(c, _oval(147, 165 - surprise * .5, 15), _gold, border: 10);
}

void _pointer(Canvas c, int frame) {
  final pulse = .5 - .5 * math.cos(_phase(frame));
  for (var i = 0; i < 3; i++) {
    final offset = 17 + i * 19.0;
    _line(
      c,
      Path()
        ..moveTo(offset + 11, 92)
        ..lineTo(offset, 148),
      12,
      _paper,
    );
    _line(
      c,
      Path()
        ..moveTo(offset + 11, 92)
        ..lineTo(offset, 148),
      6,
      i == frame ~/ 4 ? _lime : _coral,
    );
  }
  c.translate(pulse * 29, 0);
  _cut(
    c,
    _poly([
      (83, 77),
      (171, 77),
      (171, 26),
      (275, 120),
      (171, 214),
      (171, 163),
      (66, 163),
    ]),
    _coral,
  );
  _fill(
    c,
    _poly([
      (75, 157),
      (85, 139),
      (194, 139),
      (194, 164),
      (259, 113),
      (267, 120),
      (177, 201),
      (177, 157),
    ]),
    _red,
  );
  _line(
    c,
    Path()
      ..moveTo(98, 94)
      ..lineTo(188, 94)
      ..lineTo(188, 61)
      ..lineTo(227, 96),
    7,
    _paper,
  );
}

void _swoop(Canvas c, int frame) {
  // Keep the start of the arrow fixed as the tip curls up, then taps down.
  const travel = [0, 13, 17, 9, 0, 9, 22, 35, 43, 42, 32, 14];
  final lift = travel[frame].toDouble();
  final curl = Path()
    ..moveTo(17, 186)
    ..cubicTo(4, 11, 220, -35 - lift * .2, 192, 131 - lift * .6)
    ..lineTo(222, 124 - lift * .6)
    ..lineTo(157, 218 - lift)
    ..lineTo(99, 118 - lift * .6)
    ..lineTo(138, 132 - lift * .6)
    ..cubicTo(165, 43 - lift * .4, 57, 76, 17, 186)
    ..close();
  _cut(c, curl, _cyan);
  _line(
    c,
    Path()
      ..moveTo(54, 79)
      ..cubicTo(83, 42, 155, 23 - lift * .35, 173, 77 - lift * .4),
    7,
    _paper,
  );
  _fill(
    c,
    _poly([
      (119, 143 - lift * .6),
      (157, 169 - lift * .7),
      (201, 144 - lift * .6),
      (157, 206 - lift),
    ]),
    _blue,
  );
}

void _bolt(Canvas c, int frame) {
  const jolt = [0, 1, 3, 6, 9, 7, -3, 4, -2, 1, 0, 0];
  final charge = jolt[frame].toDouble();
  c.save();
  c.translate(charge * 1.5, -charge * .13);
  c.scale(1, 1 - .008 * charge);
  final flash = _poly([
    (105, 26),
    (195, 17),
    (141, 91),
    (198, 91),
    (56, 220),
    (94, 132),
    (41, 132),
  ]);
  _cut(c, flash, _gold);
  _fill(
    c,
    _poly([(86, 185), (145, 115), (99, 115), (175, 27), (129, 97), (182, 97)]),
    _orange,
  );
  _line(
    c,
    Path()
      ..moveTo(71, 112)
      ..lineTo(114, 42)
      ..lineTo(145, 39),
    7,
    _paper,
  );
  c.restore();
  final twinkle = 12 * math.sin(_phase(frame));
  for (final (x, y, size) in [
    (47.0, 55.0, twinkle),
    (192.0, 170.0, -twinkle),
  ]) {
    _spark(c, x, y, 27 + size, _paper);
    _spark(c, x, y, 17 + size, _cyan);
  }
}

void _comet(Canvas c, int frame) {
  final angle = _phase(frame);
  final drift = 10 * (1 - math.cos(angle));
  final wave = 14 * math.sin(angle);
  final trail = Path()
    ..moveTo(16, 202 + wave)
    ..quadraticBezierTo(111, 79 - wave, 214 - drift, 77 + drift)
    ..lineTo(239 - drift, 147 + drift)
    ..quadraticBezierTo(113, 135 - wave, 16, 202 + wave)
    ..close();
  _cut(c, trail, _violet);
  _fill(
    c,
    Path()
      ..moveTo(43, 179 + wave * .5)
      ..quadraticBezierTo(135, 95 - wave, 211 - drift, 94 + drift)
      ..lineTo(222 - drift, 138 + drift)
      ..quadraticBezierTo(141, 131 - wave, 43, 179 + wave * .5),
    _cyan,
  );
  _fill(
    c,
    Path()
      ..moveTo(69, 161)
      ..quadraticBezierTo(151, 116 - wave, 212 - drift, 113 + drift)
      ..lineTo(223 - drift, 139 + drift)
      ..quadraticBezierTo(147, 132 - wave, 69, 161),
    _pink,
  );
  c.save();
  c.translate(-drift, drift);
  final star = _poly([
    (231, 23),
    (251, 82),
    (304, 99),
    (250, 136),
    (248, 194),
    (204, 157),
    (145, 173),
    (166, 117),
    (131, 69),
    (196, 71),
  ]);
  _cut(c, star, _gold);
  _line(
    c,
    Path()
      ..moveTo(160, 85)
      ..lineTo(205, 86)
      ..lineTo(223, 59),
    7,
    _paper,
  );
  _fill(c, _oval(204, 104, 6, 11), _ink);
  if (frame == 7 || frame == 8) {
    _line(
      c,
      Path()
        ..moveTo(254, 103)
        ..lineTo(239, 110)
        ..lineTo(253, 117),
      7,
    );
  } else {
    _fill(c, _oval(246, 110, 6, 11), _ink);
  }
  _line(
    c,
    Path()
      ..moveTo(206, 126)
      ..quadraticBezierTo(220, 146, 236, 130),
    7,
  );
  c.restore();
  _spark(c, 77 - drift, 79 - wave, 20 + wave, _paper);
}
