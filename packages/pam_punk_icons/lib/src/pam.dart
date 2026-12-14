part of '../pam_punk_icons.dart';

// Keep the launcher's 256-unit artboard so the facets match app_icon.svg.
void _drawPam(_GlyphCanvas draw, double blink) {
  final canvas = draw.canvas;
  canvas.scale(24 / 256);
  canvas.translate(127, 145);
  canvas.rotate(-8 * math.pi / 180);
  canvas.translate(-128, -140);

  final ink = Paint()..color = const Color(0xFF121027);
  final outline = Paint()
    ..color = ink.color
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = 18;
  final lime = Paint()
    ..shader = ui.Gradient.linear(
      const Offset(88, 72),
      const Offset(144, 230),
      const [Color(0xFFE5FF76), Color(0xFFD6FA58), Color(0xFFB2EE38)],
      const [0, 0.5, 1],
    );
  final violet = Paint()
    ..shader = ui.Gradient.linear(
      const Offset(52, 3),
      const Offset(193, 224),
      const [Color(0xFFB399FF), Color(0xFFA282FF), Color(0xFF6943EE)],
      const [0, 0.55, 1],
    );

  void facet(List<(double, double)> points, Paint paint, {bool edged = false}) {
    final path = draw._path(points)..close();
    if (edged) canvas.drawPath(path, outline);
    canvas.drawPath(path, paint);
  }

  facet(const [(37, 82), (56, 38), (88, 38), (69, 82)], violet, edged: true);
  facet(
    const [(81, 82), (112, 12), (153, 12), (121, 82)],
    Paint()..color = const Color(0xFF56E6FF),
    edged: true,
  );
  facet(
    const [(133, 82), (156, 32), (188, 32), (165, 82)],
    violet,
    edged: true,
  );
  facet(
    const [(24, 74), (188, 74), (234, 120), (234, 228), (72, 228), (24, 180)],
    violet,
    edged: true,
  );
  facet(const [
    (208, 105),
    (234, 120),
    (234, 228),
    (208, 202),
  ], Paint()..color = const Color(0xFF7345EA));
  facet(
    const [(24, 74), (188, 74), (218, 104), (218, 210), (54, 210), (24, 180)],
    lime,
    edged: true,
  );
  facet(const [
    (24, 74),
    (188, 74),
    (211, 97),
    (185, 80),
    (30, 80),
    (24, 150),
  ], Paint()..color = const Color(0xFFF7FFD0));
  facet(const [
    (24, 180),
    (54, 210),
    (218, 210),
    (218, 201),
    (58, 201),
  ], Paint()..color = const Color(0xFFA5DF23));

  final smile = Path()
    ..moveTo(66, 175)
    ..quadraticBezierTo(123, 193, 178, 159)
    ..quadraticBezierTo(141, 223, 66, 175)
    ..close();
  canvas.drawPath(smile, ink);
  facet(const [(125, 171), (152, 166), (147, 188)], lime);

  // Close quickly, hold the two smiling lids, then ease back to X and play.
  const close = Interval(0, 0.30, curve: Curves.easeInOut);
  const open = Interval(0.52, 1, curve: Curves.easeOutCubic);
  final t = close.transform(blink) - open.transform(blink);
  (double, double) lid(double x, double y, double shutX, double shutY) =>
      (x + (shutX - x) * t, y + (shutY - y) * t);
  facet([
    lid(46, 114, 46, 131),
    lid(61, 99, 61, 126),
    lid(79, 117, 79, 120),
    lid(97, 99, 97, 126),
    lid(112, 114, 112, 131),
    lid(94, 132, 112, 139),
    lid(112, 150, 112, 147),
    lid(97, 165, 97, 142),
    lid(79, 147, 79, 136),
    lid(61, 165, 61, 142),
    lid(46, 150, 46, 147),
    lid(64, 132, 46, 139),
  ], ink);
  facet([
    lid(141, 96, 140, 131),
    lid(148, 96, 170, 120),
    lid(199, 126, 200, 131),
    lid(199, 134, 200, 147),
    lid(148, 164, 170, 136),
    lid(141, 164, 140, 147),
  ], ink);
}
