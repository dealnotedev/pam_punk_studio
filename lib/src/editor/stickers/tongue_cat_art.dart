part of 'sticker_pack.dart';

const _doodleInk = Color(0xff000000);
const _doodleWhite = Color(0xffffffff);

void _tongueCat(Canvas c, int frame) {
  // Work in the drawing's 128-unit coordinates. The chest stays centered
  // at x = 66 while the face turns and the tongue trails behind it.
  c.scale(240 / 128);
  c.translate(.5, .5);
  if (frame >= 4) {
    c.translate(132, 0);
    c.scale(-1, 1);
  }
  const turns = [0, 1, 2, 0, 1, 2, 1];
  final turn = turns[frame];
  final front = turn == 0;
  final far = turn == 2;
  final ear = far ? const Offset(93, 29) : const Offset(99, 35);
  final body = Path()
    ..moveTo(16.5, 126)
    ..quadraticBezierTo(19.5, 107, 27, 89);
  if (front) {
    body
      ..cubicTo(15, 78, 15, 63, 25, 44)
      ..cubicTo(25, 30, 27, 11, 30, 9.5)
      ..quadraticBezierTo(32, 7, 53, 22)
      ..quadraticBezierTo(64, 17, 78, 21.5)
      ..quadraticBezierTo(95, 7, 98, 9.5)
      ..cubicTo(102, 10, 104, 30, 104, 44);
  } else {
    body
      ..cubicTo(17.5, 74, 17, 62, 26.5, 44)
      ..cubicTo(27, 29, 29, 10, 32, 8.5)
      ..quadraticBezierTo(35, 6, 53, 21.5)
      ..quadraticBezierTo(61, 18.5, far ? 69 : 74, 20)
      ..quadraticBezierTo(ear.dx - 9, 6, ear.dx - 5, 8)
      ..quadraticBezierTo(ear.dx - 2, 13, ear.dx, ear.dy);
  }
  body
    ..cubicTo(front ? 110 : 113, far ? 48 : 54, far ? 118 : 116, 72, 104.5, 87)
    ..quadraticBezierTo(113.5, 108, 116, 126);
  // Leave the base open, as in the cropped drawing.
  _fill(c, body, _doodleWhite);
  _line(c, body, 1.5, _doodleInk);
  c.clipPath(body);
  if (!front) {
    _line(
      c,
      Path()
        ..moveTo(68, 19.7)
        ..quadraticBezierTo(73, 20, 79, 22)
        ..moveTo(86.5, 23.5)
        ..quadraticBezierTo(91, 26, ear.dx, ear.dy),
      1.3,
      _doodleInk,
    );
  }

  // The eyes and the corners of the grin move by different amounts.
  const faces = [
    (Offset(43, 49), Offset(85, 49), Offset.zero),
    (Offset(52, 51), Offset(93, 51), Offset(13, 0)),
    (Offset(56, 51), Offset(97, 49), Offset(17, -1)),
  ];
  final (left, right, grin) = faces[turn];
  _doodleEye(c, left, left: true);
  _doodleEye(c, right, left: false);
  c.save();
  c.translate(grin.dx, grin.dy);
  final lip = Path()
    ..moveTo(52, 67)
    ..cubicTo(58, 69, 63, 65, 67, 64.5)
    ..cubicTo(71, 64.5, 73, 68, 79, 67.5);
  final mouth = Path.from(lip)..cubicTo(75, 87, 57, 90, 52, 67);
  _fill(c, mouth, const Color(0xff6a4350));
  _line(c, mouth, 1.4, _doodleInk);
  _line(
    c,
    Path()
      ..moveTo(52, 67)
      ..quadraticBezierTo(46, 66, 48, 60.5)
      ..moveTo(79, 67.5)
      ..cubicTo(85, 68, 85, 61, 81.5, 60.5),
    1.3,
    _doodleInk,
  );
  c.restore();
  _flutteringTongue(c, frame);
}

void _doodleEye(Canvas c, Offset center, {required bool left}) {
  c.save();
  c.translate(center.dx, center.dy);
  _line(
    c,
    left
        ? (Path()
            ..moveTo(-4.5, -13.5)
            ..quadraticBezierTo(4, -8, 11, -3))
        : (Path()
            ..moveTo(4, -16.5)
            ..quadraticBezierTo(-2, -9, -9.5, -3)),
    1.35,
    _doodleInk,
  );
  c.rotate(left ? -.5 : .48);
  _fill(c, _oval(0, 0, left ? 7.8 : 7.2, 5.65), _doodleInk);
  _fill(c, _oval(left ? 2.8 : 1.2, left ? -.4 : -1.8, 1.6), _doodleWhite);
  c.restore();
}

void _flutteringTongue(Canvas c, int frame) {
  // The two passes through center have opposite bends. The last pose
  // stretches farther than the first before snapping back to center.
  final tongue = Path();
  final creases = Path();
  switch (frame) {
    case 0:
      tongue
        ..moveTo(66, 72)
        ..cubicTo(60, 69, 59.5, 76, 58, 84)
        ..cubicTo(55, 94, 70, 96, 72, 87)
        ..cubicTo(74, 77, 72, 67, 66, 72);
      creases
        ..moveTo(66, 72)
        ..lineTo(66, 74)
        ..moveTo(55, 85)
        ..lineTo(60, 85)
        ..moveTo(51, 87)
        ..lineTo(61, 87);
    case 1 || 4:
      if (frame == 4) c.translate(-1, 1);
      tongue
        ..moveTo(79, 74.5)
        ..cubicTo(74, 72, 75, 80, 69, 84)
        ..lineTo(68, 86)
        ..lineTo(64, 87)
        ..lineTo(64, 89)
        ..lineTo(69, 89)
        ..cubicTo(70, 97, 84, 93, 85, 83)
        ..cubicTo(87, 77, 83, 72, 79, 74.5);
      creases
        ..moveTo(79, 74.5)
        ..lineTo(80, 77)
        ..moveTo(67, 83)
        ..lineTo(73, 83);
    case 2 || 5:
      if (frame == 5) c.translate(0, -1);
      tongue
        ..moveTo(83, 74.5)
        ..cubicTo(79, 70.5, 73.5, 74, 76.5, 80)
        ..lineTo(82.5, 90)
        ..cubicTo(86, 96.5, 96.5, 92, 92.5, 84)
        ..cubicTo(90, 78, 89, 74, 83, 74.5);
      creases
        ..moveTo(83, 74.5)
        ..lineTo(84, 77);
    case 3:
      tongue
        ..moveTo(65, 74.5)
        ..cubicTo(58, 69, 54.5, 78, 58, 86)
        ..cubicTo(61, 95, 80, 97, 74, 87)
        ..cubicTo(66, 81, 77, 69, 65, 74.5);
      creases
        ..moveTo(65, 74.5)
        ..lineTo(65, 76)
        ..moveTo(72, 88)
        ..lineTo(77, 87.5)
        ..moveTo(72, 90)
        ..quadraticBezierTo(78, 91, 85, 88);
    case 6:
      tongue
        ..moveTo(80, 74)
        ..cubicTo(76, 70.5, 72.5, 76, 72.5, 83)
        ..cubicTo(72.5, 97.5, 91, 101.5, 88.5, 88)
        ..cubicTo(85.5, 81, 85, 70, 80, 74);
      creases
        ..moveTo(80, 74)
        ..lineTo(80, 76)
        ..moveTo(85, 85)
        ..lineTo(91, 85)
        ..moveTo(85, 89)
        ..lineTo(94, 89);
  }
  _fill(c, tongue, const Color(0xffe583a3));
  _line(c, tongue, 1.4, _doodleInk);
  _line(c, creases, 1.2, _doodleInk);
}
