part of '../pam_punk_icons.dart';

// Keep the launcher's 256-unit artboard so the facets match app_icon.svg.
void _drawPam(_GlyphCanvas draw, double blink) {
  final eyes = _PamFace.eyes(blink);
  draw.canvas
    ..scale(24 / 256)
    ..translate(127, 145)
    ..rotate(-8 * math.pi / 180)
    ..translate(-128, -140)
    ..drawPicture(_pamShell)
    ..translate(121, 122)
    ..scale(0.83)
    // Light catches the bottom edges of the recessed eyes and smile.
    ..translate(0, 2.5)
    ..drawPath(eyes, _PamFace.eyeLight)
    ..translate(0, -2.5)
    ..drawPath(eyes, _PamFace.eyeStroke)
    ..translate(5, 53)
    ..drawPath(_PamFace.mouthLightPath, _PamFace.mouthLight)
    ..drawPath(_PamFace.mouth, _PamFace.mouthFill)
    ..drawPath(_PamFace.tongue, _PamFace.tongueFill);
}

void _drawPamUpdater(_GlyphCanvas draw, double blink) {
  final canvas = draw.canvas;
  canvas
    ..save()
    ..scale(.88);
  _drawPam(draw, blink);
  canvas
    ..restore()
    ..scale(24 / 256)
    ..translate(148, 146)
    ..drawPicture(_updaterBadge);
}

final _updaterBadge = _recordUpdaterBadge();

ui.Picture _recordUpdaterBadge() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);

  // Match the faceplate bevel, with a full ink border to separate the badge.
  final ink = _GlyphCanvas(canvas, _PamFace.ink);
  ink.fill(const [(0, 0), (83, 0), (106, 23), (106, 108), (23, 108), (0, 85)]);
  _GlyphCanvas(
    canvas,
    const Color(0xFFD6FA58),
  ).fill(const [(9, 9), (79, 9), (97, 27), (97, 99), (27, 99), (9, 81)]);
  _GlyphCanvas(
    canvas,
    const Color(0xFFF9FFD0),
  ).fill(const [(9, 9), (79, 9), (74, 15), (15, 15), (9, 81)]);
  _GlyphCanvas(
    canvas,
    const Color(0xFF90C427),
  ).fill(const [(97, 27), (97, 99), (27, 99), (21, 93), (91, 93)]);
  ink.fill(const [
    (43, 23),
    (63, 23),
    (63, 52),
    (82, 52),
    (53, 83),
    (24, 52),
    (43, 52),
  ]);
  return recorder.endRecording();
}

// Only the eyes move. Keep the beveled shell as a reusable vector picture.
final _pamShell = _recordPamShell();

ui.Picture _recordPamShell() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final draw = _GlyphCanvas(canvas, _PamFace.ink);
  final outline = Paint()
    ..color = _PamFace.ink
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round;

  Paint solid(int color) => Paint()..color = Color(color);
  Paint gradient(Offset from, Offset to, List<Color> colors) =>
      Paint()..shader = ui.Gradient.linear(from, to, colors, const [0, 0.5, 1]);

  void facet(List<(double, double)> points, Paint paint, {double stroke = 0}) {
    final path = draw._path(points)..close();
    if (stroke > 0) canvas.drawPath(path, outline..strokeWidth = stroke);
    canvas.drawPath(path, paint);
  }

  // Mohawk, lit from the upper left.
  final violet = gradient(const Offset(110, 27), const Offset(110, 73), const [
    Color(0xFFC5ABFF),
    Color(0xFFA07AFD),
    Color(0xFF7544E5),
  ]);
  final cyan = gradient(const Offset(112, 12), const Offset(129, 70), const [
    Color(0xFF90FAFF),
    Color(0xFF48E7FF),
    Color(0xFF18B9F3),
  ]);
  facet(
    const [(37, 82), (56, 38), (87, 38), (91, 46), (75, 82)],
    violet,
    stroke: 18,
  );
  facet(
    const [(81, 82), (112, 12), (151, 12), (156, 21), (129, 82)],
    cyan,
    stroke: 18,
  );
  facet(
    const [(133, 82), (156, 32), (187, 32), (192, 40), (173, 82)],
    violet,
    stroke: 18,
  );
  final shadow = solid(0xFF7041CC);
  facet(const [(87, 38), (91, 46), (75, 82), (68, 82)], shadow);
  facet(const [(187, 32), (192, 40), (173, 82), (165, 82)], shadow);
  facet(const [(151, 12), (156, 21), (129, 82), (120, 82)], solid(0xFF218FDC));
  final glint = solid(0xFFE6D7FF);
  facet(const [(56, 38), (87, 38), (79, 43), (59, 43), (42.18, 70)], glint);
  facet(const [
    (156, 32),
    (187, 32),
    (179, 37),
    (159, 37),
    (141.28, 64),
  ], glint);
  facet(const [
    (112, 12),
    (151, 12),
    (142, 18),
    (116, 18),
    (89.86, 62),
  ], solid(0xFFD5FDFF));

  // The bottom and right sides meet at the lower corner of the case.
  final base = gradient(const Offset(62, 218), const Offset(228, 228), const [
    Color(0xFFB48BFF),
    Color(0xFF8656FA),
    Color(0xFF502BCB),
  ]);
  final side = gradient(const Offset(225, 115), const Offset(230, 228), const [
    Color(0xFFAB83FF),
    Color(0xFF7845FB),
    Color(0xFF6237DF),
  ]);
  facet(
    const [(24, 74), (188, 74), (234, 120), (234, 228), (72, 228), (24, 180)],
    base,
    stroke: 18,
  );
  facet(const [(206, 92), (234, 120), (234, 228), (206, 200)], side);
  facet(const [
    (218, 104),
    (234, 120),
    (234, 162),
    (230, 123),
    (218, 116),
  ], solid(0xFFB698FF));
  facet(const [
    (55, 211),
    (221, 211),
    (228, 217),
    (79, 219),
    (72, 228),
  ], solid(0xFFC7ABFF));

  // Lime faceplate with a beveled rim.
  final lime = gradient(const Offset(83, 76), const Offset(136, 216), const [
    Color(0xFFEFFF90),
    Color(0xFFDBFC53),
    Color(0xFFA7E831),
  ]);
  final edge = Paint()
    ..shader = ui.Gradient.linear(
      const Offset(211, 104),
      const Offset(218, 210),
      const [Color(0xFFCBF042), Color(0xFF9ACB23)],
    );
  facet(
    const [(24, 74), (188, 74), (218, 104), (218, 210), (54, 210), (24, 180)],
    lime,
    stroke: 11,
  );
  facet(const [
    (188, 74),
    (218, 104),
    (218, 210),
    (54, 210),
    (24, 180),
    (58, 202),
    (210, 202),
    (210, 107),
  ], edge);
  facet(const [(24, 180), (54, 210), (58, 202), (31, 177)], solid(0xFFB9ED3B));
  facet(const [
    (218, 210),
    (54, 210),
    (58, 202),
    (210, 202),
  ], solid(0xFF90C427));
  facet(const [
    (188, 74),
    (218, 104),
    (210, 107),
    (185, 81),
  ], solid(0xFFD9F85E));
  facet(const [
    (24, 74),
    (188, 74),
    (185, 81),
    (31, 81),
    (24, 180),
  ], solid(0xFFF9FFD0));
  facet(const [(24, 180), (31, 81), (31, 177)], solid(0xFFE6FE76));
  return recorder.endRecording();
}

abstract final class _PamFace {
  static const ink = Color(0xFF121027);
  static final mouthFill = Paint()..color = ink;
  static final mouthLight = Paint()..color = const Color(0xFFE8FF7F);
  static final mouthLightPath = mouth.shift(const Offset(0, 2.5));
  static final tongueFill = Paint()
    ..shader = ui.Gradient.linear(
      const Offset(0, 4),
      const Offset(1, 22),
      const [Color(0xFF7841EA), Color(0xFFBC8DFF)],
    );
  static final eyeStroke = _stroke(ink);
  static final eyeLight = _stroke(const Color(0xFFF1FF9D));

  static Paint _stroke(Color color) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 22;

  static final mouth = Path()
    ..moveTo(-36, -6)
    ..quadraticBezierTo(-38, -10, -32, -9)
    ..quadraticBezierTo(0, -3, 34, -15)
    ..quadraticBezierTo(39, -17, 37, -10)
    ..quadraticBezierTo(33, 6, 18, 13)
    ..cubicTo(14, 39, -23, 38, -21, 10)
    ..quadraticBezierTo(-32, 6, -36, -6)
    ..close();

  static final tongue = Path()
    ..moveTo(-13, 11)
    ..quadraticBezierTo(-6, 2, 10, 3)
    ..cubicTo(11, 26, -16, 31, -13, 11)
    ..close();

  // Close smoothly, hold the smiling lids, then ease back to the wink.
  static double _closure(double progress) {
    if (progress < 0.30) return (1 - math.cos(math.pi * progress / 0.30)) / 2;
    if (progress <= 0.52) return 1;
    final remaining = (1 - progress) / 0.48;
    return remaining * remaining * remaining;
  }

  static Path eyes(double blink) {
    final t = _closure(blink);
    double mix(double open, double shut) => ui.lerpDouble(open, shut, t)!;

    // Both strokes of each eye converge on the same three points.
    final outer = mix(-85, -92);
    final inner = mix(-40, -34);
    final crossX = mix(-62.5, -63);
    final crossY = mix(-0.5, -8);
    final top = mix(-23, 8);
    final bottom = mix(22, 8);
    final winkX = mix(40, 34);
    final winkY = mix(0, 8);
    final tip = mix(86, 92);
    return Path()
      ..moveTo(outer, top)
      ..lineTo(crossX, crossY)
      ..lineTo(inner, bottom)
      ..moveTo(outer, bottom)
      ..lineTo(crossX, crossY)
      ..lineTo(inner, top)
      ..moveTo(winkX, winkY)
      ..lineTo(63, mix(-11, -8))
      ..lineTo(tip, mix(-22, 8))
      ..moveTo(winkX, winkY)
      ..lineTo(63, mix(11, -8))
      ..lineTo(tip, bottom);
  }
}
