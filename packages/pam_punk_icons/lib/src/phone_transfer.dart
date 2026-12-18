part of '../pam_punk_icons.dart';

void _sparkle(_GlyphCanvas pen, double x, double y, double r) {
  pen.canvas
    ..save()
    ..translate(x, y)
    ..scale(r);
  pen.fill(const [
    (0, -1),
    (.28, -.28),
    (1, 0),
    (.28, .28),
    (0, 1),
    (-.28, .28),
    (-1, 0),
    (-.28, -.28),
  ]);
  pen.canvas.restore();
}

void _drawPhoneScan(_GlyphCanvas draw) {
  final canvas = draw.canvas..scale(24 / 100);
  _sparkle(draw, 9, 40, 7);
  _sparkle(_GlyphCanvas(canvas, const Color(0xFF26CCE8)), 91, 60, 8);

  // Four beveled corners frame Pam in the viewfinder.
  canvas
    ..save()
    ..translate(50, 50);
  draw._stroke.strokeWidth = 4;
  for (var i = 0; i < 4; i++) {
    draw.line(const [(-37, -22), (-37, -30), (-29, -38), (-20, -38)]);
    canvas.rotate(math.pi / 2);
  }
  canvas
    ..restore()
    ..translate(16, 16)
    ..scale(68 / 24);
  _drawPam(draw, 0);
}

void _drawTransferPhone(_GlyphCanvas draw, PunkGlyph glyph) {
  final canvas = draw.canvas..scale(24 / 100);
  final ink = _GlyphCanvas(canvas, _PamFace.ink);
  final light = _GlyphCanvas(canvas, const Color(0xFFE1D5FF));
  final violet = _GlyphCanvas(canvas, const Color(0xFF8854F6));
  const cyan = Color(0xFF26CCE8);
  final badge = switch (glyph) {
    PunkGlyph.phoneReceived => const Color(0xFFD6FA58),
    PunkGlyph.phoneFailed => const Color(0xFFFF7889),
    PunkGlyph.phoneExpired ||
    PunkGlyph.phoneUnconfirmed => const Color(0xFFFFCA65),
    PunkGlyph.phoneConnecting || PunkGlyph.phoneSending => cyan,
    _ => const Color(0xFFC4ACFF),
  };
  final attention =
      glyph == PunkGlyph.phoneFailed ||
      glyph == PunkGlyph.phoneUnconfirmed ||
      glyph == PunkGlyph.phoneExpired;

  if (attention) {
    final rays = _GlyphCanvas(canvas, badge);
    rays._stroke.strokeWidth = 4;
    rays.line(const [(9, 21), (16, 27)]);
    rays.line(const [(5, 37), (13, 37)]);
    rays.line(const [(84, 30), (90, 24)]);
    rays.line(const [(83, 41), (93, 41)]);
  } else if (glyph == PunkGlyph.phoneConnecting) {
    final waves = _GlyphCanvas(canvas, cyan);
    waves._stroke.strokeWidth = 3;
    waves.line(const [(15, 27), (10, 33), (10, 44), (15, 50)]);
    waves.line(const [(20, 34), (17, 38), (17, 41), (19, 44)]);
    waves.line(const [(88, 29), (93, 35), (93, 46), (88, 52)]);
    waves.line(const [(83, 36), (86, 40), (86, 43), (83, 46)]);
  } else {
    _sparkle(draw, 13, 31, 7);
    _sparkle(draw, 87, 20, 5);
    _sparkle(_GlyphCanvas(canvas, cyan), 84, 43, 7);
    draw.bar(7, 61, 4, 4);
  }

  canvas
    ..save()
    ..translate(48, 48)
    ..rotate(9 * math.pi / 180);
  // The left and bottom facets give the handset a little depth.
  ink.fill(const [
    (-27, -33),
    (-19, -42),
    (18, -42),
    (26, -34),
    (26, 33),
    (18, 42),
    (-19, 42),
    (-27, 34),
  ]);
  violet.fill(const [
    (-24, -32),
    (-18, -39),
    (17, -39),
    (23, -33),
    (23, 32),
    (17, 39),
    (-18, 39),
    (-24, 33),
  ]);
  light.fill(const [
    (-22, -34),
    (-18, -39),
    (17, -39),
    (23, -33),
    (15, -36),
    (-17, -36),
  ]);
  _GlyphCanvas(canvas, const Color(0xFF522CC6)).fill(const [
    (-24, -32),
    (-21, -33),
    (-21, 30),
    (-16, 35),
    (20, 35),
    (17, 39),
    (-18, 39),
    (-24, 33),
  ]);
  ink.fill(const [
    (-19, -30),
    (-15, -34),
    (15, -34),
    (19, -30),
    (19, 29),
    (15, 33),
    (-15, 33),
    (-19, 29),
  ]);
  _GlyphCanvas(
    canvas,
    const Color(0xFF292453),
  ).fill(const [(-19, -30), (-15, -34), (15, -34), (19, -30), (-19, 15)]);
  light.bar(-5, -30, 10, 2);
  light.bar(-7, 27, 14, 2);
  canvas
    ..translate(-18, -19)
    ..scale(36 / 24);
  if (attention) {
    // Keep the same shell, with two worried eyes and a frown.
    canvas
      ..scale(24 / 256)
      ..drawPicture(_pamShell);
    ink._stroke.strokeWidth = 16;
    ink.line(const [(64, 124), (86, 114)]);
    ink.line(const [(156, 114), (178, 124)]);
    ink.line(const [(99, 172), (109, 161), (133, 161), (143, 172)]);
  } else {
    _drawPam(draw, 0);
  }
  canvas.restore();

  // Keep the badge in place as the transfer moves between stages.
  canvas.translate(68, 74);
  ink.fill(const [
    (-18, -10),
    (-10, -18),
    (10, -18),
    (18, -10),
    (18, 10),
    (10, 18),
    (-10, 18),
    (-18, 10),
  ]);
  _GlyphCanvas(canvas, badge).fill(const [
    (-15, -9),
    (-9, -15),
    (9, -15),
    (15, -9),
    (15, 9),
    (9, 15),
    (-9, 15),
    (-15, 9),
  ]);
  ink._stroke.strokeWidth = 4;
  switch (glyph) {
    case PunkGlyph.phoneReceived:
      ink.line(const [(-7, 0), (-2, 5), (8, -5)]);
    case PunkGlyph.phoneConnecting:
      ink.bar(-8, 1, 4, 6);
      ink.bar(-2, -3, 4, 10);
      ink.bar(4, -7, 4, 14);
    case PunkGlyph.phoneSending:
      ink.line(const [(0, -7), (0, 8)]);
      ink.line(const [(-7, 0), (0, -7), (7, 0)]);
    case PunkGlyph.phoneFailed:
      ink.bar(-2.5, -9, 5, 11);
      ink.bar(-2.5, 5, 5, 5);
    case PunkGlyph.phoneUnconfirmed:
      ink._stroke.strokeWidth = 3.5;
      ink.line(const [
        (-6, -5),
        (-3, -8),
        (3, -8),
        (6, -5),
        (6, -2),
        (0, 1),
        (0, 2),
      ]);
      ink.bar(-2, 6, 4, 4);
    case PunkGlyph.phoneExpired:
      ink.line(const [(0, -7), (0, 0), (5, 4)]);
    case PunkGlyph.phoneCancelled:
      canvas.translate(-12, -12);
      _drawGlyph(ink, PunkGlyph.close, 0);
    case PunkGlyph.phonePreparing:
      canvas.translate(-12, -12);
      _drawGlyph(ink, PunkGlyph.play, 0);
    case PunkGlyph.phoneVerifying:
      canvas.translate(-12, -12);
      ink._stroke.strokeWidth = 3;
      _drawGlyph(ink, PunkGlyph.search, 0);
    default:
      throw ArgumentError.value(glyph);
  }
}
