import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;

import 'sticker_source.dart';

part 'comic_art.dart';
part 'character_art.dart';
part 'arcade_art.dart';
part 'reaction_art.dart';
part 'cat_art.dart';
part 'mood_art.dart';
part 'streamer_art.dart';
part 'rain_cat_art.dart';
part 'tongue_cat_art.dart';
part 'mercy_zener_art.dart';

/// Paint is synchronous. The picker needs all artwork, while a project or
/// preset can skip the shared atlas when it only uses vector stickers.
Future<void> prepareStickerPack({Iterable<String>? ids}) async {
  if (ids == null || ids.contains(_mercyId)) await _mercyAtlasReady;
}

/// IDs are stored with the project. All artwork is drawn in local coordinates.
final List<StickerSource> stickerPack = const [
  _Sticker('gg', 'GG!', _gg, width: 320),
  _Sticker('nope', 'Nope', _nope, width: 320),
  _Sticker('bruh', 'Bruh', _bruh, width: 320),
  _Sticker('huh', 'Wait, what?', _huh),
  _Sticker('pointer', 'Look here', _pointer, width: 320),
  _Sticker('swoop', 'This way', _swoop),
  _Sticker('bolt', 'High voltage', _bolt),
  _Sticker('comet', 'Shooting star', _comet, width: 320),
  _Sticker('pam', 'Pam winks', _pam),
  _Sticker('laugh', 'Cracking up', _laugh),
  _Sticker('panic', 'Panic mode', _panic),
  _Sticker('heart', 'Heartbeat', _heart),
  _Sticker('crown', 'Champion', _crown),
  _Sticker('alien', 'Space hopper', _alien),
  _Sticker('ghost', 'Boo!', _ghost),
  _Sticker('gamepad', 'Player one', _gamepad, width: 320),
  _Sticker('critical', '1 HP', _critical),
  _Sticker('lag', 'Lag spike', _lag, width: 320),
  _Sticker('pressf', 'Press F', _pressF),
  _Sticker('rage', 'Rage quit', _rage),
  _Sticker('loot', 'Epic loot', _loot),
  _Sticker('extralife', '1UP', _extraLife),
  _Sticker('clutch', 'Clutch!', _clutch, width: 320),
  _Sticker('buffering', 'Buffering', _buffering),
  _Sticker('keyboardcat', 'Key smash', _keyboardCat),
  _Sticker('popcat', 'Pop cat', _popCat),
  _Sticker('suscat', 'Side eye', _susCat),
  _Sticker('vibecat', 'Vibing', _vibeCat),
  _Sticker('dumpster', 'This is fine', _dumpster),
  _Sticker('tea', 'Spill the tea', _tea),
  _Sticker('popcorn', 'Popcorn', _popcorn),
  _Sticker('meltdown', 'Meltdown', _meltdown),
  _Sticker(
    'facepalm',
    'Facepalm',
    _facepalm,
    collection: StickerCollection.specials,
    frameCount: 24,
    period: Duration(seconds: 2),
  ),
  _Sticker(
    'yescat',
    'Yes Cat',
    _yesCat,
    collection: StickerCollection.specials,
    frameCount: 2,
    period: Duration(milliseconds: 160),
  ),
  _Sticker(
    'nocat',
    'No Cat',
    _noCat,
    collection: StickerCollection.specials,
    frameCount: 2,
    period: Duration(milliseconds: 160),
  ),
  _Sticker(
    'raincat',
    'Rain Cat',
    _rainCat,
    collection: StickerCollection.specials,
    frameCount: 24,
    period: Duration(seconds: 2),
  ),
  _Sticker(
    'tonguecat',
    'Tongue Cat',
    _tongueCat,
    collection: StickerCollection.specials,
    frameCount: 7,
    period: Duration(milliseconds: 140),
  ),
  _Sticker(
    _mercyId,
    'Mercy Zener',
    _mercyZener,
    collection: StickerCollection.specials,
    frameCount: 100,
    period: Duration(seconds: 4),
  ),
];

const _defaultFrameCount = 12;

class _Sticker implements StickerSource {
  const _Sticker(
    this.id,
    this.label,
    this._draw, {
    this.collection = StickerCollection.studio,
    this.width = 240,
    this.frameCount = _defaultFrameCount,
    this.period = const Duration(seconds: 1),
  });

  @override
  final String id;
  @override
  final String label;
  @override
  final StickerCollection collection;
  final void Function(Canvas, int) _draw;
  final double width;
  final int frameCount;

  @override
  double get aspectRatio => width / 240;

  @override
  final Duration period;

  @override
  int frameAt(Duration elapsed) =>
      (elapsed.inMicroseconds % period.inMicroseconds) *
      frameCount ~/
      period.inMicroseconds;

  @override
  void paint(Canvas canvas, Size size, Duration elapsed) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.scale(size.width / width, size.height / 240);
    _draw(canvas, frameAt(elapsed));
    canvas.restore();
  }
}

// Printed vinyl palette stays the same in light and dark editor themes.
const _ink = Color(0xff101126);
const _paper = Color(0xfffcfbff);
const _lime = Color(0xffd6fa58);
const _cyan = Color(0xff56e6ff);
const _blue = Color(0xff258be6);
const _violet = Color(0xffa58aff);
const _grape = Color(0xff693ada);
const _coral = Color(0xffff5776);
const _pink = Color(0xffff77c6);
const _red = Color(0xffcc255a);
const _gold = Color(0xffffd145);
const _orange = Color(0xffff823b);

double _phase(int frame) => frame * 2 * math.pi / _defaultFrameCount;

Path _poly(List<(double, double)> points) =>
    Path()..addPolygon([for (final p in points) Offset(p.$1, p.$2)], true);

Path _round(
  double left,
  double top,
  double width,
  double height,
  double radius,
) => Path()
  ..addRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, width, height),
      Radius.circular(radius),
    ),
  );

Path _oval(double x, double y, double rx, [double? ry]) => Path()
  ..addOval(
    Rect.fromCenter(
      center: Offset(x, y),
      width: rx * 2,
      height: (ry ?? rx) * 2,
    ),
  );

void _fill(Canvas c, Path shape, Color color) =>
    c.drawPath(shape, Paint()..color = color);

void _line(Canvas c, Path shape, double width, [Color color = _ink]) =>
    c.drawPath(
      shape,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

void _piece(Canvas c, Path shape, Color color, {double border = 7}) {
  _fill(c, shape, color);
  _line(c, shape, border);
}

void _cut(Canvas c, Path shape, Color color) {
  _line(c, shape, 22, _paper);
  _piece(c, shape, color, border: 9);
}

void _spark(Canvas c, double x, double y, double radius, Color color) {
  final r = radius;
  _fill(
    c,
    Path()
      ..moveTo(x, y - r)
      ..quadraticBezierTo(x + 1, y - 1, x + r * .8, y)
      ..quadraticBezierTo(x + 1, y + 1, x, y + r)
      ..quadraticBezierTo(x - 1, y + 1, x - r * .8, y)
      ..quadraticBezierTo(x - 1, y - 1, x, y - r),
    color,
  );
}
