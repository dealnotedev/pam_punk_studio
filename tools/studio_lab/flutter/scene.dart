import 'dart:math' as math;
import 'dart:ui';

import 'art.dart';

enum DrawMode { direct, picture, sprite, sprite2x, mixed }

/// All paths reuse shaped text and vector geometry. Only the replay path varies.
class Stamp {
  Stamp(this.art);

  final Art art;
  late final Picture picture;
  late final Image sprite;
  late final Image sprite2x;
  final _filter = Paint()..filterQuality = FilterQuality.low;

  Future<void> prepare() async {
    picture = art.record();
    final w = art.size.width.toInt();
    final h = art.size.height.toInt();
    sprite = await picture.toImage(w, h);
    final recorder = PictureRecorder();
    Canvas(recorder)
      ..scale(2)
      ..drawPicture(picture);
    final large = recorder.endRecording();
    sprite2x = await large.toImage(w * 2, h * 2);
    large.dispose();
  }

  void draw(
    Canvas canvas,
    DrawMode mode,
    Offset center,
    double width,
    double radians,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(radians);
    canvas.scale(width / art.size.width);
    canvas.translate(-art.size.width / 2, -art.size.height / 2);
    if (mode == DrawMode.mixed) {
      mode = art is Caption ? DrawMode.picture : DrawMode.sprite;
    }
    switch (mode) {
      case DrawMode.mixed:
        throw StateError('Unresolved drawing method');
      case DrawMode.direct:
        art.paint(canvas);
      case DrawMode.picture:
        canvas.drawPicture(picture);
      case DrawMode.sprite:
        canvas.drawImage(sprite, Offset.zero, _filter);
      case DrawMode.sprite2x:
        canvas.scale(.5);
        canvas.drawImage(sprite2x, Offset.zero, _filter);
    }
    canvas.restore();
  }

  void dispose() {
    sprite.dispose();
    sprite2x.dispose();
    picture.dispose();
    art.dispose();
  }
}

class Scene {
  final caption = Stamp(Caption());
  final sticker = Stamp(Sticker());

  Future<void> prepare() async {
    await caption.prepare();
    await sticker.prepare();
  }

  /// Every transform depends on the playhead and layer index alone. There is
  /// no animation controller state to reconstruct after a scrub or seek.
  void paint(
    Canvas canvas,
    Size size,
    DrawMode mode,
    double seconds,
    int captions,
    int stickers,
  ) {
    final w = size.width;
    final h = size.height;
    final t = seconds * 2 * math.pi;
    for (var i = 0; i < captions; i++) {
      final p = i + t;
      caption.draw(
        canvas,
        mode,
        Offset(
          w * (.5 + .04 * math.sin(p)),
          h * (.19 + .073 * i + .02 * math.cos(p)),
        ),
        w * (.76 + .05 * math.sin(p)),
        .07 * math.sin(p),
      );
    }
    for (var i = 0; i < stickers; i++) {
      final p = i * 2.7 + t;
      sticker.draw(
        canvas,
        mode,
        Offset(
          w * (.5 + .28 * math.sin(p)),
          h * (.59 + .27 * math.cos(i * 1.5 + .5 * t)),
        ),
        w * (.24 + .035 * math.cos(p)),
        .4 * math.sin(p),
      );
    }
  }

  Picture record(
    Size size,
    DrawMode mode,
    double seconds,
    int captions,
    int stickers,
  ) {
    final recorder = PictureRecorder();
    paint(Canvas(recorder), size, mode, seconds, captions, stickers);
    return recorder.endRecording();
  }

  void dispose() {
    caption.dispose();
    sticker.dispose();
  }
}
