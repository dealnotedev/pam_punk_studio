part of 'sticker_pack.dart';

const _skin = Color(0xffffb581);
const _shade = Color(0xffeb735d);
const _light = Color(0xffffdb9b);
const _shirt = Color(0xff303053);
const _rim = Color(0xff555486);

void _facepalm(Canvas c, int frame) {
  // Start on the laugh with the hand over the eyes for the still thumbnail.
  // Each pose sets the lean, the hand's distance from the face and the jaw.
  const poses = [
    (1.0, 0.0, 1.0),
    (.98, 0.0, .78),
    (.94, 0.0, .56),
    (.90, 0.0, .85),
    (.84, 0.0, .96),
    (.76, .04, .77),
    (.64, .22, .60),
    (.48, .55, .51),
    (.29, .85, .42),
    (.13, .98, .35),
    (.02, 1.0, .44),
    (0.0, 1.0, .78),
    (.04, 1.0, 1.0),
    (.09, 1.0, .86),
    (.13, 1.0, .62),
    (.14, .96, .45),
    (.12, .77, .49),
    (.08, .34, .74),
    (.18, 0.0, .96),
    (.41, 0.0, .88),
    (.64, 0.0, .57),
    (.79, 0.0, .65),
    (.91, 0.0, .94),
    (.98, 0.0, 1.0),
  ];
  final (lean, lift, laugh) = poses[frame];
  final angle = -.13 + .45 * lean;
  final head = Offset(95 + 33 * lean, 107 - 9 * laugh + 4 * lean);
  final shoulder = 148 - 7 * lean - 12 * laugh;
  final shirt = Path()
    ..moveTo(23 - 5 * lean, 197 - 8 * lean - 3 * laugh)
    ..quadraticBezierTo(25, shoulder - 5, 75, shoulder)
    ..lineTo(133, 147)
    ..quadraticBezierTo(157, 145, 167, 166)
    ..cubicTo(153, 226, 58, 237, 23 - 5 * lean, 197 - 8 * lean - 3 * laugh)
    ..close();
  final neck = Path()
    ..moveTo(72 + lean * 11, 110)
    ..lineTo(66, shoulder + 3)
    ..cubicTo(77, 175, 141, 201, 137, 158)
    ..lineTo(129, 121)
    ..close();

  // The hand follows the cheek on contact, then lifts away in an arc.
  final contact =
      head +
      Offset.fromDirection(angle, 56) +
      Offset.fromDirection(angle + math.pi / 2, 16);
  final swing = 4 * lift * (1 - lift);
  final wrist =
      Offset.lerp(contact, Offset(201, 146 - laugh * 7), lift)! +
      Offset(6 * swing, (frame < 12 ? 7 : -20) * swing);
  final arm = _streamerArm(wrist, angle, lift);
  final hair = Path()
    ..moveTo(-50, 19)
    ..cubicTo(-90, -21, -46, -76, -3, -69)
    ..quadraticBezierTo(18, -66, 35, -72)
    ..lineTo(31, -62)
    ..quadraticBezierTo(45, -64, 58, -56)
    ..lineTo(49, -52)
    ..quadraticBezierTo(61, -49, 61, -36)
    ..lineTo(47, -39)
    ..lineTo(-30, 18)
    ..close();
  final band = Path()
    ..moveTo(-61, -5)
    ..cubicTo(-61, -76, -12, -93, 24, -67);
  final cup = _oval(-49, 4, 28, 34);
  final jaw = 56 + 10 * laugh;
  final face = Path()
    ..moveTo(-43, -17)
    ..lineTo(-11, -46)
    ..quadraticBezierTo(17, -38, 44, -46)
    ..quadraticBezierTo(56, -36, 53, -10)
    ..quadraticBezierTo(55, -5, 62, 1)
    ..quadraticBezierTo(69, 8, 55, 11)
    ..cubicTo(56, 29, 49, jaw, 29, jaw)
    ..cubicTo(-6, jaw + 1, -35, 36, -43, 11)
    ..close();

  void moveToHead() {
    c.save();
    c.translate(head.dx, head.dy);
    c.rotate(angle);
  }

  // Print one continuous white edge behind the overlapping silhouettes.
  for (final path in [shirt, neck, arm.outline]) {
    _line(c, path, 18, _paper);
  }
  moveToHead();
  _line(c, band, 28, _paper);
  for (final path in [hair, face, cup]) {
    _line(c, path, 18, _paper);
  }
  c.restore();

  _piece(c, shirt, _shirt);
  _fill(
    c,
    Path()
      ..moveTo(41, 204)
      ..quadraticBezierTo(102, 220, 131, 188)
      ..lineTo(118, 204)
      ..lineTo(157, 176)
      ..lineTo(147, 199)
      ..quadraticBezierTo(110, 245, 41, 204),
    _ink,
  );
  _line(
    c,
    Path()
      ..moveTo(47, 207)
      ..quadraticBezierTo(52, 185, 44, shoulder + 34),
    6,
  );
  _line(
    c,
    Path()
      ..moveTo(34 - lean * 5, 183 - lean * 9)
      ..quadraticBezierTo(38, shoulder + 14, 54, shoulder + 11),
    6,
    _rim,
  );
  _line(
    c,
    Path()
      ..moveTo(56, shoulder + 1)
      ..cubicTo(75, 186, 145, 210, 144, 164),
    6,
  );
  _piece(c, neck, _shade, border: 6);
  _fill(
    c,
    Path()
      ..moveTo(83, 134)
      ..lineTo(73, shoulder + 3)
      ..quadraticBezierTo(78, 157, 100, 167)
      ..close(),
    _skin,
  );
  moveToHead();
  _streamerFace(c, face, hair, jaw, laugh);
  _streamerHeadphones(c, band, cup);
  if (frame >= 8 && frame <= 16) _laughTear(c, (frame - 8) / 10);
  c.restore();

  _fill(c, arm.outline, _skin);
  c.save();
  c.clipPath(arm.outline);
  _fill(c, arm.shadow, _shade);
  _line(c, arm.creases, 3.7);
  _line(c, arm.highlights, 4, _light);
  c.restore();
  _line(c, arm.outline, 6);
  _laughMarks(c, frame, laugh);
}

void _laughTear(Canvas c, double t) {
  c.translate(-8 - 10 * t, -2 + 48 * t * t);
  c.rotate(.7 - .6 * t);
  c.scale(math.sin(.35 + 3 * t));
  final tear = Path()
    ..moveTo(0, -7)
    ..cubicTo(-25, 20, 22, 17, 0, -7)
    ..close();
  _piece(c, tear, _cyan, border: 3.5);
  _fill(c, _oval(-2, 3, 1.7), _paper);
}

({Path outline, Path shadow, Path creases, Path highlights}) _streamerArm(
  Offset wrist,
  double angle,
  double lift,
) {
  // Each joint has two poses relative to the wrist: across the eyes and
  // beside the face. Only the first pose rotates with the head.
  final along = Offset.fromDirection(angle, 1 - lift);
  final across = Offset(-along.dy, along.dx);
  Offset joint(double x, double y, double openX, double openY) =>
      wrist + along * x + across * y + Offset(openX, openY) * lift;

  final elbow = 188 + 11 * lift;
  final bend = elbow - 18;
  final inside = wrist - const Offset(14, 0);
  final outside = wrist + const Offset(14, 0);
  final outline = Path()
    ..moveTo(141, 189)
    ..quadraticBezierTo(157, 178, 165, 165)
    ..lineTo(bend, 182)
    ..cubicTo(
      bend,
      168,
      inside.dx + 6 * (1 - lift),
      inside.dy + 13,
      inside.dx,
      inside.dy,
    );

  void curve(Offset a, Offset b, Offset end) =>
      outline.cubicTo(a.dx, a.dy, b.dx, b.dy, end.dx, end.dy);
  void to(Offset end) => outline.lineTo(end.dx, end.dy);
  final ring = joint(-63, -21, -18, -51);
  final middle = joint(-70, -35, -10, -60);
  final index = joint(-57, -48, 0, -63);
  final thumb = joint(-3, -52, 12, -34);
  curve(
    joint(-17, -6, -14, -10),
    joint(-24, -7, -16, -18),
    joint(-31, -7, -20, -27),
  );
  to(joint(-61, -9, -28, -46));
  curve(joint(-70, -10, -32, -53), joint(-70, -19, -22, -59), ring);
  to(joint(-70, -22, -21, -57));
  curve(joint(-79, -24, -25, -66), joint(-77, -34, -13, -69), middle);
  curve(
    joint(-81, -37, -16, -75),
    joint(-78, -49, -2, -78),
    joint(-68, -49, -1, -68),
  );
  to(index);
  curve(
    joint(-68, -51, -2, -73),
    joint(-65, -63, 10, -74),
    joint(-55, -62, 11, -64),
  );
  to(joint(-20, -58, 14, -44));
  curve(joint(-14, -57, 13, -40), joint(-7, -55, 13, -38), thumb);
  to(joint(-1, -61, 16, -41));
  curve(
    joint(2, -72, 21, -49),
    joint(16, -69, 29, -44),
    joint(14, -55, 24, -33),
  );
  curve(joint(12, -39, 22, -27), outside - const Offset(2, 10), outside);
  outline
    ..cubicTo(
      outside.dx + 3 * (1 - lift),
      outside.dy + 17,
      elbow + 20,
      176,
      elbow + 20,
      194,
    )
    ..cubicTo(elbow + 20, 207, elbow + 11, 215, elbow - 2, 215)
    ..quadraticBezierTo(166, 215, 141, 189)
    ..close();

  final shadow = Path()
    ..moveTo(135, 151)
    ..lineTo(167, 159)
    ..lineTo(bend, 182)
    ..cubicTo(bend, 206, elbow + 12, 212, elbow + 22, 183)
    ..lineTo(224, 223)
    ..lineTo(135, 223)
    ..close();
  final pinky = joint(-32, -17, -10, -30);
  final heel = joint(-9, -5, -6, -7);
  shadow
    ..moveTo(ring.dx, ring.dy)
    ..quadraticBezierTo(pinky.dx, pinky.dy, heel.dx, heel.dy)
    ..quadraticBezierTo(
      inside.dx + 10,
      inside.dy + 6,
      inside.dx - 1,
      inside.dy + 18,
    )
    ..lineTo(inside.dx - 12, inside.dy + 16)
    ..lineTo(ring.dx - 20, ring.dy)
    ..close();

  final creases = Path();
  final highlights = Path();
  void stroke(Path path, Offset a, Offset b) => path
    ..moveTo(a.dx, a.dy)
    ..lineTo(b.dx, b.dy);
  stroke(creases, ring, joint(-27, -18, -10, -30));
  stroke(creases, middle, joint(-25, -31, -2, -34));
  stroke(creases, index, joint(-20, -44, 6, -37));
  stroke(creases, thumb, joint(-5, -42, 10, -26));
  stroke(creases, Offset(bend, 181), Offset(bend + 2, 190));
  stroke(highlights, joint(-54, -55, 6, -61), joint(-34, -53, 8, -50));
  stroke(highlights, joint(-68, -42, -7, -67), joint(-56, -41, -4, -57));
  stroke(highlights, joint(6, -59, 20, -38), joint(5, -54, 18, -33));
  return (
    outline: outline,
    shadow: shadow,
    creases: creases,
    highlights: highlights,
  );
}

void _streamerHeadphones(Canvas c, Path band, Path cup) {
  _line(c, band, 17);
  _line(c, band, 6, _rim);
  _line(
    c,
    Path()
      ..moveTo(-55, -34)
      ..quadraticBezierTo(-50, -49, -38, -59),
    4,
    _violet,
  );
  _piece(c, cup, _shirt, border: 6);
  _line(
    c,
    Path()
      ..moveTo(-43, -23)
      ..cubicTo(-19, -9, -30, 32, -48, 32),
    5,
  );
  final pad = _oval(-54, 2, 21, 26);
  _piece(c, pad, _rim, border: 5);
  _fill(c, _oval(-55, 5, 17, 20), _shirt);
  _line(
    c,
    Path()
      ..moveTo(-69, 1)
      ..cubicTo(-67, -17, -53, -24, -43, -9),
    4,
    _cyan,
  );
  _fill(
    c,
    _poly([(-51, -8), (-61, 6), (-54, 6), (-57, 17), (-44, 1), (-51, 1)]),
    _cyan,
  );
}

void _streamerFace(Canvas c, Path face, Path hair, double jaw, double laugh) {
  _piece(c, hair, const Color(0xff6a3644), border: 6);
  _fill(
    c,
    Path()
      ..moveTo(-37, -50)
      ..quadraticBezierTo(-14, -67, 14, -60)
      ..lineTo(5, -55)
      ..lineTo(41, -57)
      ..lineTo(28, -47)
      ..lineTo(-19, -36)
      ..close(),
    const Color(0xffbb6546),
  );
  _line(
    c,
    Path()
      ..moveTo(-13, -56)
      ..lineTo(-3, -58),
    4,
    _skin,
  );
  _fill(c, face, _skin);
  c.save();
  c.clipPath(face);
  _fill(
    c,
    Path()
      ..moveTo(-40, -49)
      ..lineTo(55, -53)
      ..lineTo(54, -34)
      ..quadraticBezierTo(12, -28, -8, -36)
      ..lineTo(-10, -19)
      ..lineTo(-22, -11)
      ..quadraticBezierTo(-23, 45, 39, jaw - 5)
      ..lineTo(34, 70)
      ..lineTo(-49, 70)
      ..close(),
    _shade,
  );
  _fill(c, _oval(1, 7, 15, 8), const Color(0xffff7867));
  _fill(c, _oval(53, 10, 6, 5), _shade);
  _fill(
    c,
    Path()
      ..moveTo(34, -4)
      ..lineTo(39, 11)
      ..lineTo(60, 10)
      ..close(),
    _shade,
  );
  c.restore();
  _line(c, face, 6);
  _line(
    c,
    Path()
      ..moveTo(31, -3)
      ..lineTo(40, 7)
      ..lineTo(34, 9),
    4,
  );
  _line(
    c,
    Path()
      ..moveTo(-8, -19 - 6 * laugh)
      ..quadraticBezierTo(4, -31 - 6 * laugh, 16, -24 - 6 * laugh),
    6,
  );
  _line(
    c,
    Path()
      ..moveTo(36, -24 - 6 * laugh)
      ..quadraticBezierTo(45, -30 - 6 * laugh, 51, -25 - 5 * laugh),
    5,
  );
  _line(
    c,
    Path()
      ..moveTo(1, -15)
      ..lineTo(17, -6)
      ..lineTo(-1, -2),
    6,
  );
  _line(
    c,
    Path()
      ..moveTo(48, -15)
      ..lineTo(39, -7)
      ..lineTo(50, -4),
    5,
  );
  _line(
    c,
    Path()
      ..moveTo(-6, 4)
      ..lineTo(-8, 8)
      ..moveTo(1, 5)
      ..lineTo(-1, 9),
    3,
    _red,
  );
  _line(
    c,
    Path()
      ..moveTo(-14, 24)
      ..quadraticBezierTo(-15, 15, -6, 13),
    3.5,
  );
  final mouth = Path()
    ..moveTo(-6, 18)
    ..quadraticBezierTo(18, 24, 46, 14)
    ..cubicTo(47, 25 + laugh * 24, 35, 31 + laugh * 25, 19, 31 + laugh * 19)
    ..quadraticBezierTo(6, 28 + laugh * 14, -6, 18)
    ..close();
  _fill(c, mouth, _ink);
  c.save();
  c.clipPath(mouth);
  _fill(
    c,
    Path()
      ..moveTo(-4, 14)
      ..lineTo(44, 11)
      ..lineTo(41, 23)
      ..quadraticBezierTo(23, 33, 1, 27)
      ..close(),
    _paper,
  );
  _fill(c, _oval(21, 35 + 18 * laugh, 19, 13), _coral);
  c.restore();
  _line(c, mouth, 4.5);
  _line(
    c,
    Path()
      ..moveTo(23, jaw - 8)
      ..lineTo(30, jaw - 8),
    3,
    _shade,
  );
}

void _laughMarks(Canvas c, int frame, double laugh) {
  final length = 7 + 12 * laugh;
  for (final (x, y, direction, color) in [
    (29.0, 47.0, -2.52, _gold),
    (41.0, 34.0, -1.95, _coral),
  ]) {
    final start = Offset(x, y);
    final end = start + Offset.fromDirection(direction, length);
    final path = Path()
      ..moveTo(x, y)
      ..lineTo(end.dx, end.dy);
    _line(c, path, 17, _paper);
    _line(c, path, 12);
    _line(c, path, 6, color);
  }
  if (frame >= 17 || frame < 4) {
    final pulse = 1 - (frame < 4 ? frame + 6 : frame - 18).abs() / 10;
    _spark(c, 206, 39, 12 + 13 * pulse, _paper);
    _spark(c, 206, 39, 7 + 13 * pulse, _gold);
  }
}
