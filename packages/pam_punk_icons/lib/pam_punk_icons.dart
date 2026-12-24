import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

part 'src/pam.dart';
part 'src/phone_transfer.dart';

enum PunkGlyph {
  add,
  alignCenter,
  alignLeft,
  alignRight,
  arrowBack,
  arrowForward,
  bold,
  bypass,
  centerFrame,
  chat,
  check,
  checkbox,
  checkboxChecked,
  chevronDown,
  chevronRight,
  close,
  comedy,
  copy,
  crosshair,
  curveEaseIn,
  curveEaseInOut,
  curveEaseOut,
  curveLinear,
  curveSlowConstant,
  curveSlowIn,
  curveSlowInOut,
  curveSlowOut,
  delete,
  diamond,
  document,
  download,
  downloading,
  duplicate,
  edit,
  effects,
  emoji,
  error,
  exitFullscreen,
  favorite,
  favoriteFilled,
  fitSelection,
  flipX,
  flipY,
  folderOpen,
  followers,
  frameOriginal,
  frameSquare,
  frameVertical,
  frameWide,
  friends,
  fun,
  glitch,
  globe,
  info,
  italic,
  layerDown,
  layerUp,
  layers,
  lightning,
  lock,
  maximize,
  minimize,
  movie,
  musicNote,
  openVideo,
  outline,
  package,
  pam,
  pamUpdater,
  pause,
  phone,
  phoneCancelled,
  phoneConnecting,
  phoneExpired,
  phoneFailed,
  phoneReceived,
  phoneScan,
  phoneSending,
  phoneUnconfirmed,
  phoneVerifying,
  play,
  preciseTrim,
  recent,
  recycle,
  redo,
  refresh,
  releaseNotes,
  reset,
  restore,
  rotate,
  savedPreset,
  search,
  showAll,
  skipBack,
  skipForward,
  skull,
  soundFx,
  speed,
  speedTime,
  sticker,
  success,
  swap,
  tag,
  text,
  themeDark,
  themeLight,
  themeSystem,
  textBackground,
  trimEnd,
  trimStart,
  undo,
  ungroup,
  untagged,
  update,
  upload,
  videoCamera,
  videoLibrary,
  volumeLow,
  volumeOff,
  volumeOn,
  warning,
  zoomIn,
  zoomOut,
}

class PunkIcon extends StatelessWidget {
  const PunkIcon(
    this.glyph, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
    this.blink,
  }) : assert(
         blink == null ||
             glyph == PunkGlyph.pam ||
             glyph == PunkGlyph.pamUpdater,
       );

  final PunkGlyph glyph;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  /// One complete blink of [PunkGlyph.pam] or [PunkGlyph.pamUpdater] from 0 to 1.
  final Animation<double>? blink;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final iconSize = size ?? theme.size ?? 24;
    final diameter = theme.applyTextScaling ?? false
        ? MediaQuery.textScalerOf(context).scale(iconSize)
        : iconSize;
    final tint = color ?? theme.color!;
    final opacity = theme.opacity ?? 1;
    final mirror = switch (glyph) {
      PunkGlyph.arrowBack ||
      PunkGlyph.arrowForward ||
      PunkGlyph.openVideo => Directionality.of(context) == TextDirection.rtl,
      _ => false,
    };

    return Semantics(
      label: semanticLabel,
      child: CustomPaint(
        size: Size.square(diameter),
        painter: _PunkIconPainter(
          glyph,
          diameter,
          tint.withValues(alpha: tint.a * opacity),
          mirror,
          blink,
        ),
      ),
    );
  }
}

class _PunkIconPainter extends CustomPainter {
  const _PunkIconPainter(
    this.glyph,
    this.diameter,
    this.color,
    this.mirror,
    this.blink,
  ) : super(repaint: blink);

  final PunkGlyph glyph;
  final double diameter;
  final Color color;
  final bool mirror;
  final Animation<double>? blink;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(diameter, size.shortestSide);
    if (side <= 0) return;

    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24);
    if (mirror) {
      canvas.translate(24, 0);
      canvas.scale(-1, 1);
    }
    _drawGlyph(_GlyphCanvas(canvas, color), glyph, blink?.value ?? 0);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PunkIconPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.diameter != diameter ||
      oldDelegate.color != color ||
      oldDelegate.mirror != mirror ||
      oldDelegate.blink != blink;
}

class _GlyphCanvas {
  _GlyphCanvas(this.canvas, Color color)
    : _stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9
        ..strokeJoin = StrokeJoin.bevel
        ..strokeCap = StrokeCap.square,
      _fill = Paint()..color = color;

  final Canvas canvas;
  final Paint _stroke;
  final Paint _fill;

  void line(List<(double, double)> points) =>
      canvas.drawPath(_path(points), _stroke);

  void outline(List<(double, double)> points) =>
      canvas.drawPath(_path(points)..close(), _stroke);

  void fill(List<(double, double)> points) =>
      canvas.drawPath(_path(points)..close(), _fill);

  void bar(double left, double top, double width, double height) =>
      canvas.drawRect(Rect.fromLTWH(left, top, width, height), _fill);

  Path _path(List<(double, double)> points) {
    final (firstX, firstY) = points.first;
    final path = Path()..moveTo(firstX, firstY);
    for (final (x, y) in points.skip(1)) {
      path.lineTo(x, y);
    }
    return path;
  }

  void beveledBox(
    double left,
    double top,
    double right,
    double bottom,
    double cut,
  ) {
    outline([
      (left, top),
      (right - cut, top),
      (right, top + cut),
      (right, bottom),
      (left + cut, bottom),
      (left, bottom - cut),
    ]);
  }

  void statusFrame() {
    outline([
      (3, 6),
      (6, 3),
      (18, 3),
      (21, 6),
      (21, 18),
      (18, 21),
      (6, 21),
      (3, 18),
    ]);
  }

  void checkMark() => line([(8, 12.5), (10.7, 15.2), (16, 9.3)]);

  void speedCurve(List<(double, double)> points) {
    line([(3, 20), ...points, (21, 4)]);
    bar(1, 18, 4, 4);
    bar(19, 2, 4, 4);
  }

  void slowCurve({bool enter = false, bool exit = false}) {
    final start = enter ? 5.0 : 17.0;
    final end = exit ? 5.0 : 17.0;
    final path = Path()..moveTo(3, start);
    if (enter) path.cubicTo(6, 5, 6, 17, 9, 17);
    path.lineTo(exit ? 15 : 21, 17);
    if (exit) path.cubicTo(18, 17, 18, 5, 21, 5);
    canvas.drawPath(path, _stroke);
    bar(1, start - 2, 4, 4);
    bar(19, end - 2, 4, 4);
  }

  void exclamation({double offset = 0}) {
    bar(11, 7.5 + offset, 2, 5.5);
    bar(11, 15 + offset, 2, 2);
  }

  void page() {
    outline([(5, 3), (14, 3), (19, 8), (19, 21), (7, 21), (5, 19)]);
    line([(14, 3), (14, 8), (19, 8)]);
  }

  void downArrow(double top, double bottom) {
    line([(12, top), (12, bottom)]);
    line([(8, bottom - 4), (12, bottom), (16, bottom - 4)]);
  }

  void downloadTray() => line([(4, 16), (4, 19), (6, 21), (20, 21), (20, 16)]);

  void person() {
    outline([
      (5, 6),
      (7, 4),
      (10, 4),
      (12, 6),
      (12, 9),
      (10, 11),
      (7, 11),
      (5, 9),
    ]);
    line([(2, 20), (2, 17), (5, 14), (12, 14), (15, 17), (15, 20)]);
  }

  void speaker() =>
      outline([(3, 9), (7, 9), (11, 5), (11, 19), (7, 15), (3, 15)]);

  void volumeWave() => line([(14, 9), (16, 11), (16, 13), (14, 15)]);

  void trimMarker() {
    fill([(11, 3), (19, 3), (19, 21), (11, 21), (14, 17.5), (14, 6.5)]);
    bar(5, 10.5, 3, 3);
  }

  void trimHandle() {
    fill([(2, 6), (8, 6), (5.5, 9), (5.5, 16), (8, 19), (2, 19)]);
  }

  void skipTrack() {
    fill([(5, 5), (6.8, 5), (16, 11.2), (16, 12.8), (6.8, 19), (5, 19)]);
    bar(17.5, 5, 2, 14);
  }

  void textLines(double inset) {
    bar(3, 4, 18, 2.2);
    bar(3 + inset, 8.6, 12, 2.2);
    bar(3, 13.2, 18, 2.2);
    bar(3 + inset, 17.8, 12, 2.2);
  }

  void undo() {
    line([(8, 4), (3, 9), (8, 14)]);
    line([(4, 9), (17, 9), (21, 13), (21, 19), (15, 19)]);
  }

  void layer(double y) {
    fill([(3, y), (12, y - 4.5), (21, y), (12, y + 4.5)]);
  }

  void flip() {
    bar(11.1, 2, 1.8, 20);
    fill([(2, 17.5), (7, 5), (8, 5), (8, 19), (2, 19)]);
    outline([(16.5, 7), (21, 18), (16.5, 18)]);
  }

  void mirrored(void Function() draw) {
    canvas.save();
    canvas.translate(24, 0);
    canvas.scale(-1, 1);
    draw();
    canvas.restore();
  }
}

// The 24-unit grid uses square terminals and the diagonal cuts of Chakra Petch.
void _drawGlyph(_GlyphCanvas draw, PunkGlyph glyph, double blink) {
  switch (glyph) {
    case PunkGlyph.add:
      draw.line([(5, 12), (19, 12)]);
      draw.line([(12, 5), (12, 19)]);
    case PunkGlyph.alignCenter:
      draw.textLines(3);
    case PunkGlyph.alignLeft:
      draw.textLines(0);
    case PunkGlyph.alignRight:
      draw.textLines(6);
    case PunkGlyph.arrowBack:
      draw.line([(5, 12), (19.5, 12)]);
      draw.line([(11, 6), (5, 12), (11, 18)]);
    case PunkGlyph.arrowForward:
      draw.line([(4.5, 12), (19, 12)]);
      draw.line([(13, 6), (19, 12), (13, 18)]);
    case PunkGlyph.bold:
      draw.bar(5, 3, 3.5, 18);
      draw.fill([
        (8, 3),
        (15, 3),
        (18.5, 6.5),
        (18.5, 10),
        (16.8, 11.7),
        (19.5, 14.4),
        (19.5, 17.5),
        (16, 21),
        (8, 21),
        (8, 18),
        (14.4, 18),
        (16, 16.4),
        (16, 15),
        (14.3, 13.3),
        (8, 13.3),
        (8, 10.3),
        (13.5, 10.3),
        (15, 8.8),
        (15, 7.5),
        (13.5, 6),
        (8, 6),
      ]);
    // A layer that is switched off: hidden or bypassed.
    case PunkGlyph.bypass:
      draw.statusFrame();
      draw.line([(7.5, 16.5), (16.5, 7.5)]);
    case PunkGlyph.chat:
      draw.outline([
        (3, 4),
        (18, 4),
        (21, 7),
        (21, 17),
        (11, 17),
        (6, 21),
        (6, 17),
        (3, 17),
      ]);
      draw.bar(8, 9.5, 2, 2);
      draw.bar(14, 9.5, 2, 2);
    case PunkGlyph.check:
      draw.line([(4.5, 12.5), (9.5, 17.5), (19.5, 7)]);
    case PunkGlyph.checkbox:
      draw.beveledBox(3.5, 3.5, 20.5, 20.5, 2.5);
    case PunkGlyph.checkboxChecked:
      draw.beveledBox(3.5, 3.5, 20.5, 20.5, 2.5);
      draw.checkMark();
    case PunkGlyph.chevronDown:
      draw.line([(5.5, 9.5), (11, 15), (13, 15), (18.5, 9.5)]);
    case PunkGlyph.chevronRight:
      draw.line([(9.5, 5.5), (15, 11), (15, 13), (9.5, 18.5)]);
    case PunkGlyph.close:
      draw.line([(6, 6), (18, 18)]);
      draw.line([(6, 18), (18, 6)]);
    case PunkGlyph.centerFrame:
      draw.line([(8, 4), (3, 4), (3, 9)]);
      draw.line([(16, 20), (21, 20), (21, 15)]);
      draw.line([(3, 15), (3, 20), (8, 20)]);
      draw.line([(21, 9), (21, 4), (16, 4)]);
      draw.fill([(12, 7.5), (16.5, 12), (12, 16.5), (7.5, 12)]);
    case PunkGlyph.comedy:
      draw.statusFrame();
      draw.line([(6, 10), (8, 8), (10, 10)]);
      draw.line([(14, 10), (16, 8), (18, 10)]);
      draw.fill([(7, 13), (17, 13), (14, 17), (10, 17)]);
    case PunkGlyph.duplicate:
      draw.line([(3, 15), (3, 5), (5, 3), (15, 3)]);
      draw.beveledBox(7, 7, 21, 21, 2);
      draw.line([(11, 14), (17, 14)]);
      draw.line([(14, 11), (14, 17)]);
    case PunkGlyph.fitSelection:
      draw.line([(6, 4), (3, 4), (3, 20), (6, 20)]);
      draw.line([(18, 4), (21, 4), (21, 20), (18, 20)]);
      draw.fill([(7, 9), (9, 7), (17, 7), (17, 15), (15, 17), (7, 17)]);
    case PunkGlyph.showAll:
      draw.beveledBox(2, 5, 22, 19, 2);
      draw.line([(8, 9), (5, 12), (8, 15)]);
      draw.line([(16, 9), (19, 12), (16, 15)]);
      draw.bar(11, 9, 2, 6);
    case PunkGlyph.zoomIn:
    case PunkGlyph.zoomOut:
      draw.outline([
        (3, 7),
        (7, 3),
        (14, 3),
        (18, 7),
        (18, 14),
        (14, 18),
        (7, 18),
        (3, 14),
      ]);
      draw.line([(16, 16), (21, 21)]);
      draw.line([(7, 10.5), (14, 10.5)]);
      if (glyph == PunkGlyph.zoomIn) draw.line([(10.5, 7), (10.5, 14)]);
    case PunkGlyph.savedPreset:
      draw.outline([(5, 3), (16, 3), (19, 6), (19, 21), (12, 17), (5, 21)]);
      draw.fill([(11, 6), (16, 10), (11, 14)]);
    case PunkGlyph.ungroup:
      draw.beveledBox(3, 3, 11, 11, 2);
      draw.beveledBox(13, 13, 21, 21, 2);
      draw.line([(16, 3), (21, 3), (21, 8)]);
      draw.line([(8, 21), (3, 21), (3, 16)]);
    case PunkGlyph.outline:
      draw.outline([
        (3, 20),
        (9, 4),
        (15, 4),
        (21, 20),
        (16, 20),
        (15, 17),
        (9, 17),
        (8, 20),
      ]);
      draw.fill([(10, 13), (12, 7.5), (14, 13)]);
    case PunkGlyph.textBackground:
      draw.beveledBox(3, 3, 21, 21, 3);
      draw.bar(7, 7, 10, 2.5);
      draw.bar(10.75, 9, 2.5, 8);
    case PunkGlyph.copy:
      draw.line([(4, 16), (4, 5), (6, 3), (15, 3)]);
      draw.beveledBox(8, 7, 20, 21, 2);
    case PunkGlyph.crosshair:
      draw.outline([
        (4.5, 8),
        (8, 4.5),
        (16, 4.5),
        (19.5, 8),
        (19.5, 16),
        (16, 19.5),
        (8, 19.5),
        (4.5, 16),
      ]);
      draw.line([(12, 2), (12, 7)]);
      draw.line([(12, 17), (12, 22)]);
      draw.line([(2, 12), (7, 12)]);
      draw.line([(17, 12), (22, 12)]);
      draw.bar(11, 11, 2, 2);
    case PunkGlyph.curveEaseIn:
      draw.speedCurve([(8, 19), (12, 16), (17, 10)]);
    case PunkGlyph.curveEaseInOut:
      draw.speedCurve([(7, 19), (10, 15), (14, 9), (17, 5)]);
    case PunkGlyph.curveEaseOut:
      draw.speedCurve([(7, 14), (12, 8), (16, 5)]);
    case PunkGlyph.curveLinear:
      draw.speedCurve([]);
    case PunkGlyph.curveSlowConstant:
      draw.slowCurve();
    case PunkGlyph.curveSlowIn:
      draw.slowCurve(enter: true);
    case PunkGlyph.curveSlowInOut:
      draw.slowCurve(enter: true, exit: true);
    case PunkGlyph.curveSlowOut:
      draw.slowCurve(exit: true);
    case PunkGlyph.delete:
      draw.line([(3, 6.5), (21, 6.5)]);
      draw.line([(9, 6), (9, 3), (15, 3), (15, 6)]);
      draw.line([(5, 7), (6, 19), (8, 21), (18, 21), (19, 7)]);
      draw.bar(9, 10, 1.8, 7.5);
      draw.bar(13.2, 10, 1.8, 7.5);
    case PunkGlyph.diamond:
      draw.outline([(3, 9), (6.5, 4), (17.5, 4), (21, 9), (12, 21)]);
      draw.line([(3, 9), (21, 9)]);
      draw.line([(9.5, 4), (8, 9), (12, 21), (16, 9), (14.5, 4)]);
    case PunkGlyph.document:
      draw.page();
      draw.bar(8, 11, 5, 1.8);
      draw.bar(8, 15, 8, 1.8);
    case PunkGlyph.download:
      draw.downArrow(3, 15);
      draw.downloadTray();
    case PunkGlyph.downloading:
      draw.downArrow(5, 15);
      draw.line([(5, 9), (5, 6), (8, 3), (16, 3), (19, 6), (19, 9)]);
      draw.line([(5, 15), (5, 18), (8, 21), (16, 21), (19, 18), (19, 15)]);
    case PunkGlyph.edit:
      draw.outline([(3, 21), (4, 15), (16, 3), (21, 8), (9, 20)]);
      draw.line([(13, 6), (18, 11)]);
      draw.fill([(3, 21), (4, 15), (9, 20)]);
      draw.bar(13, 19, 8, 2);
    case PunkGlyph.effects:
      draw.outline([
        (9, 5),
        (11.3, 10.7),
        (17, 13),
        (11.3, 15.3),
        (9, 21),
        (6.7, 15.3),
        (1.9, 13),
        (6.7, 10.7),
      ]);
      draw.fill([
        (17.5, 1),
        (19, 4.5),
        (22.5, 6),
        (19, 7.5),
        (17.5, 11),
        (16, 7.5),
        (12.5, 6),
        (16, 4.5),
      ]);
      draw.bar(18, 16, 2, 6);
      draw.bar(16, 18, 6, 2);
    case PunkGlyph.emoji:
      draw.beveledBox(3, 3, 21, 21, 4);
      draw.bar(7, 8, 2, 2);
      draw.bar(15, 8, 2, 2);
      draw.line([(7.5, 13), (10, 15.5), (14, 15.5), (16.5, 13)]);
    case PunkGlyph.error:
      draw.statusFrame();
      draw.exclamation();
    case PunkGlyph.exitFullscreen:
      draw.line([(4, 9), (9, 9), (9, 4)]);
      draw.line([(15, 4), (15, 9), (20, 9)]);
      draw.line([(4, 15), (9, 15), (9, 20)]);
      draw.line([(15, 20), (15, 15), (20, 15)]);
    case PunkGlyph.favorite:
    case PunkGlyph.favoriteFilled:
      const points = <(double, double)>[
        (12, 2.5),
        (15, 8.5),
        (21.5, 9.5),
        (16.8, 14.2),
        (18, 21),
        (12, 17.8),
        (6, 21),
        (7.2, 14.2),
        (2.5, 9.5),
        (9, 8.5),
      ];
      draw.outline(points);
      if (glyph == PunkGlyph.favoriteFilled) draw.fill(points);
    case PunkGlyph.flipX:
      draw.flip();
    case PunkGlyph.flipY:
      draw.canvas.save();
      draw.canvas.translate(24, 0);
      draw.canvas.rotate(math.pi / 2);
      draw.flip();
      draw.canvas.restore();
    case PunkGlyph.folderOpen:
      draw.line([(3, 19.5), (3, 5), (9, 5), (11, 7), (19, 7), (19, 10.5)]);
      draw.outline([(3, 19.5), (6.5, 10.5), (22, 10.5), (19, 19.5)]);
    case PunkGlyph.followers:
      draw.person();
      draw.line([(15, 10), (22, 10)]);
      draw.line([(18.5, 6.5), (18.5, 13.5)]);
    case PunkGlyph.frameOriginal:
      draw.line([(3, 10), (3, 5), (8, 5)]);
      draw.line([(16, 5), (19, 5), (21, 7), (21, 10)]);
      draw.line([(3, 14), (3, 17), (5, 19), (8, 19)]);
      draw.line([(16, 19), (21, 19), (21, 14)]);
    case PunkGlyph.frameSquare:
      draw.beveledBox(4, 4, 20, 20, 2.5);
    case PunkGlyph.frameVertical:
      draw.beveledBox(6.5, 2.5, 17.5, 21.5, 2.5);
    case PunkGlyph.frameWide:
      draw.beveledBox(2.5, 6.5, 21.5, 17.5, 2.5);
    case PunkGlyph.friends:
      draw.person();
      draw.line([(15.5, 4), (17, 4), (19, 6), (19, 9), (17, 11), (15.5, 11)]);
      draw.line([(16.5, 14), (19, 14), (22, 17), (22, 20)]);
    case PunkGlyph.fun:
      draw.outline([
        (2, 5),
        (8, 6),
        (12, 2),
        (16, 6),
        (22, 5),
        (20, 13),
        (22, 17),
        (15, 18),
        (12, 22),
        (9, 18),
        (2, 17),
        (4, 13),
      ]);
      draw.line([(7, 9), (9, 10), (7, 11)]);
      draw.bar(14.5, 8.5, 2.5, 3);
      draw.fill([(8, 13), (16, 13), (14, 16), (11, 16)]);
    case PunkGlyph.glitch:
      draw.line([(4, 8), (4, 4), (17, 4), (20, 7), (20, 9)]);
      draw.line([(20, 16), (20, 20), (7, 20), (4, 17), (4, 15)]);
      draw.bar(2, 10, 6, 2);
      draw.bar(11, 10, 7, 2);
      draw.bar(6, 13, 7, 2);
      draw.bar(16, 13, 6, 2);
    case PunkGlyph.globe:
      draw.outline([
        (3, 8),
        (8, 3),
        (16, 3),
        (21, 8),
        (21, 16),
        (16, 21),
        (8, 21),
        (3, 16),
      ]);
      draw.outline([
        (12, 3),
        (8.5, 8),
        (8.5, 16),
        (12, 21),
        (15.5, 16),
        (15.5, 8),
      ]);
      draw.line([(3, 12), (21, 12)]);
    case PunkGlyph.info:
      draw.statusFrame();
      draw.bar(11, 7, 2, 2);
      draw.bar(11, 11, 2, 6);
    case PunkGlyph.italic:
      draw.bar(10, 3, 11, 2.5);
      draw.fill([(14, 5), (17.2, 5), (10, 19), (6.8, 19)]);
      draw.bar(3, 18.5, 11, 2.5);
    case PunkGlyph.layerDown:
      draw.layer(7);
      draw.downArrow(13, 21);
    case PunkGlyph.layerUp:
      draw.layer(17);
      draw.line([(12, 3), (12, 11)]);
      draw.line([(8, 7), (12, 3), (16, 7)]);
    case PunkGlyph.layers:
      draw.layer(7);
      draw.line([(3.5, 12), (12, 16.2), (20.5, 12)]);
      draw.line([(3.5, 17), (12, 21.2), (20.5, 17)]);
    case PunkGlyph.lightning:
      draw.outline([
        (12, 3),
        (18, 3),
        (13.5, 9.5),
        (20, 9.5),
        (20, 11),
        (10, 21),
        (8.5, 21),
        (10.5, 14.5),
        (4, 14.5),
        (4, 11),
      ]);
    case PunkGlyph.lock:
      draw.line([
        (7.5, 10),
        (7.5, 6),
        (10.5, 3),
        (13.5, 3),
        (16.5, 6),
        (16.5, 10),
      ]);
      draw.beveledBox(4.5, 10, 19.5, 21, 2.5);
      draw.bar(11, 13.5, 2, 4);
    case PunkGlyph.maximize:
      draw.beveledBox(5, 5, 19, 19, 2.5);
    case PunkGlyph.minimize:
      draw.line([(5.5, 16), (18.5, 16)]);
    case PunkGlyph.movie:
      draw.outline([(3, 10), (19, 10), (21, 12), (21, 20), (5, 20), (3, 18)]);
      draw.outline([(3, 10), (3, 6.5), (19, 3), (20, 7), (6, 10)]);
      draw.line([(7, 5.7), (9.5, 9.3)]);
      draw.line([(13, 4.3), (15.5, 7.9)]);
    case PunkGlyph.musicNote:
      draw.line([(13, 17), (13, 3), (16, 7), (20, 8)]);
      draw.fill([
        (5, 16),
        (8, 13),
        (14, 13),
        (14, 18),
        (11, 21),
        (7, 21),
        (5, 19),
      ]);
    case PunkGlyph.openVideo:
      draw.line([(11, 5), (18, 5), (21, 8), (21, 19), (11, 19)]);
      draw.line([(3, 12), (15, 12)]);
      draw.line([(11, 8), (15, 12), (11, 16)]);
    case PunkGlyph.package:
      draw.outline([(3, 7), (12, 2.5), (21, 7), (21, 17), (12, 21.5), (3, 17)]);
      draw.line([(3, 7), (12, 11.5), (21, 7)]);
      draw.line([(12, 11.5), (12, 21)]);
      draw.line([(7.5, 5), (16.5, 9.25), (16.5, 12.5)]);
    case PunkGlyph.pam:
      _drawPam(draw, blink);
    case PunkGlyph.pamUpdater:
      _drawPamUpdater(draw, blink);
    case PunkGlyph.pause:
      draw.fill([(6, 4), (10.5, 4), (10.5, 18.5), (9, 20), (6, 20)]);
      draw.fill([(14, 4), (18.5, 4), (18.5, 18.5), (17, 20), (14, 20)]);
    case PunkGlyph.phone:
      draw.beveledBox(5.5, 2, 18.5, 22, 2.5);
      draw.bar(9, 2, 6, 2.5);
      draw.bar(9, 17.5, 6, 1.8);
    case PunkGlyph.phoneCancelled ||
        PunkGlyph.phoneConnecting ||
        PunkGlyph.phoneExpired ||
        PunkGlyph.phoneFailed ||
        PunkGlyph.phoneReceived ||
        PunkGlyph.phoneSending ||
        PunkGlyph.phoneUnconfirmed ||
        PunkGlyph.phoneVerifying:
      _drawTransferPhone(draw, glyph);
    case PunkGlyph.phoneScan:
      _drawPhoneScan(draw);
    case PunkGlyph.play:
      draw.fill([
        (6.5, 3.5),
        (8.2, 3.5),
        (20, 11.2),
        (20, 12.8),
        (8.2, 20.5),
        (6.5, 20.5),
      ]);
    case PunkGlyph.preciseTrim:
      draw.trimHandle();
      draw.mirrored(draw.trimHandle);
      draw.fill([
        (9, 2),
        (15, 2),
        (15, 5),
        (13, 7),
        (13, 22),
        (11, 22),
        (11, 7),
        (9, 5),
      ]);
    case PunkGlyph.recent:
      draw.statusFrame();
      draw.line([(12, 7), (12, 12), (16, 14)]);
    case PunkGlyph.recycle:
      draw.line([(7, 8), (10, 3.5), (13.5, 3.5), (17.5, 9.5)]);
      draw.line([(13.5, 8.5), (17.5, 9.5), (18.5, 5.5)]);
      draw.line([(18.5, 12.5), (21, 16.5), (19.5, 19.5), (12, 19.5)]);
      draw.line([(14.5, 16.5), (12, 19.5), (14.5, 22)]);
      draw.line([(8, 19.5), (4.5, 19.5), (3, 16.5), (6.5, 10.5)]);
      draw.line([(7.5, 14.5), (6.5, 10.5), (2.5, 11.5)]);
    case PunkGlyph.redo:
      draw.mirrored(draw.undo);
    case PunkGlyph.refresh:
      draw.line([(4, 9), (4, 7), (8, 3.5), (16, 3.5), (20, 7.5), (20, 9)]);
      draw.line([(16, 7), (20, 10.5), (22, 6.5)]);
      draw.line([
        (20, 15),
        (20, 17),
        (16, 20.5),
        (8, 20.5),
        (4, 16.5),
        (4, 15),
      ]);
      draw.line([(8, 17), (4, 13.5), (2, 17.5)]);
    case PunkGlyph.releaseNotes:
      draw.line([(19, 12), (19, 21), (6, 21), (3, 18), (3, 4), (11, 4)]);
      draw.bar(7, 9, 5, 2);
      draw.bar(7, 14, 8, 2);
      draw.fill([
        (18, 1),
        (19.6, 4.4),
        (23, 6),
        (19.6, 7.6),
        (18, 11),
        (16.4, 7.6),
        (13, 6),
        (16.4, 4.4),
      ]);
    case PunkGlyph.reset:
      draw.line([(4, 5), (4, 10), (9, 10)]);
      draw.line([
        (4, 10),
        (10, 4),
        (16, 4),
        (20, 8),
        (20, 16),
        (16, 20),
        (9, 20),
        (5, 16),
      ]);
    case PunkGlyph.restore:
      draw.beveledBox(4, 8, 16, 20, 2);
      draw.line([(8, 4), (18, 4), (20, 6), (20, 16)]);
    case PunkGlyph.rotate:
      draw.line([(4, 13), (4, 9), (9, 4), (15, 4), (20, 9), (20, 10)]);
      draw.line([(15, 10), (20, 10), (20, 5)]);
      draw.line([(20, 15), (15, 20), (9, 20), (5, 16)]);
      draw.bar(10.5, 10.5, 3, 3);
    case PunkGlyph.search:
      draw.outline([
        (4, 8),
        (8, 4),
        (13, 4),
        (17, 8),
        (17, 13),
        (13, 17),
        (8, 17),
        (4, 13),
      ]);
      draw.line([(15, 15), (20, 20)]);
    case PunkGlyph.skipBack:
      draw.mirrored(draw.skipTrack);
    case PunkGlyph.skipForward:
      draw.skipTrack();
    case PunkGlyph.skull:
      draw.outline([
        (3.5, 7),
        (7, 3.5),
        (17, 3.5),
        (20.5, 7),
        (20.5, 14),
        (17, 16.5),
        (17, 21),
        (7, 21),
        (7, 16.5),
        (3.5, 14),
      ]);
      draw.fill([(6.5, 9), (10, 9), (10, 12.5), (8, 12.5), (6.5, 11)]);
      draw.fill([(14, 9), (17.5, 9), (17.5, 11), (16, 12.5), (14, 12.5)]);
      draw.bar(11, 16.5, 2, 4.5);
    case PunkGlyph.soundFx:
      draw.bar(1, 10, 2, 4);
      draw.bar(5, 6, 2.2, 12);
      draw.bar(9, 2, 2.2, 20);
      draw.bar(13, 8, 2.2, 8);
      draw.bar(17, 5, 2.2, 14);
      draw.bar(21, 10, 2, 4);
    case PunkGlyph.speed:
      draw.outline([
        (3, 18.5),
        (3, 12),
        (8, 6.5),
        (16, 6.5),
        (21, 12),
        (21, 18.5),
      ]);
      draw.line([(12, 15.5), (16.5, 11)]);
      draw.bar(11, 14.5, 2, 2);
    case PunkGlyph.speedTime:
      draw.line([
        (6, 7),
        (10, 3),
        (17, 3),
        (22, 8),
        (22, 16),
        (17, 21),
        (10, 21),
        (6, 17),
      ]);
      draw.line([(14, 7), (14, 12), (17, 14)]);
      draw.bar(3, 9, 6, 2);
      draw.bar(1, 13, 7, 2);
    case PunkGlyph.sticker:
      draw.outline([
        (3, 3),
        (18, 3),
        (21, 6),
        (21, 14),
        (14, 21),
        (6, 21),
        (3, 18),
      ]);
      draw.line([(14, 20), (14, 15.5), (15.5, 14), (20, 14)]);
      draw.bar(7, 7.5, 2, 2.5);
      draw.bar(14, 7.5, 2, 2.5);
      draw.line([(7.5, 13), (9.5, 15), (11, 15)]);
    case PunkGlyph.success:
      draw.statusFrame();
      draw.checkMark();
    case PunkGlyph.swap:
      draw.line([(4, 7.5), (20, 7.5)]);
      draw.line([(16.5, 4), (20, 7.5), (16.5, 11)]);
      draw.line([(4, 16.5), (20, 16.5)]);
      draw.line([(7.5, 13), (4, 16.5), (7.5, 20)]);
    case PunkGlyph.tag:
      draw.outline([(3, 3), (11, 3), (21, 13), (13, 21), (3, 11)]);
      draw.bar(6, 6, 2.8, 2.8);
    case PunkGlyph.text:
      draw.fill([
        (3, 3),
        (18, 3),
        (21, 6),
        (21, 9),
        (18.5, 9),
        (18.5, 6),
        (13.7, 6),
        (13.7, 18.5),
        (17, 18.5),
        (17, 21),
        (7, 21),
        (7, 18.5),
        (10.3, 18.5),
        (10.3, 6),
        (5.5, 6),
        (5.5, 9),
        (3, 9),
      ]);
    case PunkGlyph.themeDark:
      draw.outline([
        (11, 3),
        (9, 7),
        (9, 10),
        (14, 15),
        (17, 15),
        (21, 13),
        (20, 17),
        (16, 21),
        (9, 21),
        (3, 15),
        (3, 8),
        (7, 4),
      ]);
      draw.fill([(17, 3), (19.5, 6), (17, 9), (14.5, 6)]);
    case PunkGlyph.themeLight:
      draw.outline([
        (7.5, 10),
        (10, 7.5),
        (14, 7.5),
        (16.5, 10),
        (16.5, 14),
        (14, 16.5),
        (10, 16.5),
        (7.5, 14),
      ]);
      draw.bar(11, 1.5, 2, 3);
      draw.bar(11, 19.5, 2, 3);
      draw.bar(1.5, 11, 3, 2);
      draw.bar(19.5, 11, 3, 2);
      draw.line([(5, 5), (6, 6)]);
      draw.line([(18, 6), (19, 5)]);
      draw.line([(5, 19), (6, 18)]);
      draw.line([(18, 18), (19, 19)]);
    case PunkGlyph.themeSystem:
      draw.beveledBox(2, 4, 22, 17, 2.5);
      draw.line([(12, 17), (12, 21)]);
      draw.line([(8, 21), (16, 21)]);
    case PunkGlyph.trimEnd:
      draw.trimMarker();
    case PunkGlyph.trimStart:
      draw.mirrored(draw.trimMarker);
    case PunkGlyph.undo:
      draw.undo();
    case PunkGlyph.untagged:
      draw.line([(13.5, 5.5), (11, 3), (3, 3), (3, 11), (5.5, 13.5)]);
      draw.bar(6, 6, 2.8, 2.8);
      draw.line([(10.5, 18.5), (13, 21), (21, 13), (18.5, 10.5)]);
      draw.line([(3, 21), (21, 3)]);
    case PunkGlyph.update:
      draw.line([(3, 5), (7, 5)]);
      draw.line([(17, 5), (19, 5), (21, 7), (21, 18), (3, 18), (3, 5)]);
      draw.downArrow(3, 13);
      draw.bar(8, 20, 8, 1.8);
    case PunkGlyph.upload:
      draw.line([(12, 3), (12, 15)]);
      draw.line([(7, 8), (12, 3), (17, 8)]);
      draw.downloadTray();
    case PunkGlyph.videoCamera:
      draw.beveledBox(3, 6, 15, 18, 2);
      draw.line([(15, 10), (21, 7), (21, 17), (15, 14)]);
    case PunkGlyph.videoLibrary:
      draw.line([(3, 8), (3, 18), (5, 20), (18, 20)]);
      draw.beveledBox(7, 4, 21, 16, 2);
      draw.fill([(12, 6.5), (16.7, 9.5), (16.7, 10.5), (12, 13.5)]);
    case PunkGlyph.volumeLow:
      draw.speaker();
      draw.volumeWave();
    case PunkGlyph.volumeOff:
      draw.speaker();
      draw.line([(15, 9.5), (20, 14.5)]);
      draw.line([(15, 14.5), (20, 9.5)]);
    case PunkGlyph.volumeOn:
      draw.speaker();
      draw.volumeWave();
      draw.line([(17.5, 6), (20.5, 9.5), (20.5, 14.5), (17.5, 18)]);
    case PunkGlyph.warning:
      draw.outline([
        (10.5, 4),
        (13.5, 4),
        (21.5, 18),
        (20.5, 20),
        (3.5, 20),
        (2.5, 18),
      ]);
      draw.exclamation(offset: 1.5);
  }
}
