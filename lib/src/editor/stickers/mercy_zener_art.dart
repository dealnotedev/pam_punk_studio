part of 'sticker_pack.dart';

const _mercyId = 'mercyzener';

// The strip holds the forward gaze, both side glances and a blink.
late final Image _mercyAtlas;
final _mercyAtlasReady = _loadMercyAtlas();

Future<void> _loadMercyAtlas() async {
  final buffer = await rootBundle.loadBuffer(
    'assets/stickers/mercy_zener_soft.webp',
  );
  final codec = await instantiateImageCodecFromBuffer(buffer);
  try {
    _mercyAtlas = (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

(double, double) _mercyMovement(int frame) {
  // Frame, roll in radians and vertical offset. Her eyes lead each turn.
  // She holds the final tilt, then settles back to the first pose.
  const keys = [
    (0, 0.0, 0.0),
    (10, .005, 1.0),
    (19, .12, -1.0),
    (24, .11, 0.0),
    (28, .045, 2.0),
    (38, -.115, -1.0),
    (49, -.10, 0.0),
    (59, -.02, 1.0),
    (66, .005, 2.5),
    (76, .14, -2.0),
    (85, .13, -1.0),
    (100, 0.0, 0.0),
  ];
  final next = keys.indexWhere((key) => key.$1 > frame);
  final (start, fromRoll, fromY) = keys[next - 1];
  final (end, toRoll, toY) = keys[next];
  final t = (frame - start) / (end - start);
  final ease = t * t * (3 - 2 * t);
  return (fromRoll + (toRoll - fromRoll) * ease, fromY + (toY - fromY) * ease);
}

void _mercyZener(Canvas c, int frame) {
  final pose = switch (frame) {
    >= 9 && < 25 => 1,
    >= 28 && < 50 => 2,
    25 || 26 || 27 || 65 || 66 => 3,
    _ => 0,
  };
  final (roll, dy) = _mercyMovement(frame);
  final w = _mercyAtlas.width / 4;
  final h = _mercyAtlas.height.toDouble();
  final cell = Rect.fromLTWH(pose * w, 0, w, h);
  const height = 228.0;
  final width = height * w / h;
  c.save();
  c.translate(120 + 38 * roll, 120 + dy);
  c.rotate(roll);
  c.drawImageRect(
    _mercyAtlas,
    cell,
    Rect.fromCenter(center: Offset.zero, width: width, height: height),
    Paint()..filterQuality = FilterQuality.medium,
  );
  c.restore();

  c.save();
  c.translate(208, 39 + 3 * math.cos(frame * math.pi / 25));
  c.scale(.9);
  c.rotate(.2);
  final hook = Path()
    ..moveTo(-13, -9)
    ..cubicTo(-13, -27, 13, -27, 13, -11)
    ..cubicTo(13, 0, 0, -3, 0, 8);
  for (final (stroke, color) in const [
    (25.0, _paper),
    (17.0, _ink),
    (9.0, _gold),
  ]) {
    _line(c, hook, stroke, color);
    _fill(c, _oval(0, 23, stroke / 2 + .8), color);
  }
  c.restore();
}
