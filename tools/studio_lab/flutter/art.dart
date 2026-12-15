import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

// Two original transparent overlays. These are clip content, outside the editor
// chrome. Each keeps its shaped text and geometry across animation frames.
final _ink = Themes.dark.colorScheme.surface;
final _paper = Themes.dark.textColorPrimary;
final _lime = Themes.dark.positiveColor;
final _cyan = Themes.dark.colorScheme.secondary;
final _purple = Themes.light.accentColor;

Paint _fill(Color color) => Paint()..color = color;

Paint _stroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeJoin = StrokeJoin.round
  ..strokeWidth = width;

TextPainter _title(String text, Paint foreground, {String? highlight}) {
  return TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: Themes.fontFamily,
        fontWeight: FontWeight.w700,
        fontStyle: FontStyle.italic,
        fontSize: 112,
        height: 1,
        letterSpacing: -2,
        foreground: foreground,
      ),
      children: [
        if (highlight != null)
          TextSpan(
            text: highlight,
            style: TextStyle(foreground: _fill(_lime)),
          ),
      ],
    ),
    textDirection: TextDirection.ltr,
  )..layout();
}

abstract class Art {
  String get name;
  Size get size;
  void paint(Canvas canvas);
  void dispose();

  ui.Picture record() {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    return recorder.endRecording();
  }
}

class Caption extends Art {
  Caption({String label = 'I HAVE A PLAN'}) {
    final title = label.trim();
    final split = title.lastIndexOf(' ') + 1;
    _text = _title(
      title.substring(0, split),
      _fill(_paper),
      highlight: title.substring(split),
    );
  }

  @override
  final name = 'caption';
  @override
  final size = const Size(800, 160);

  late final TextPainter _text;
  final _panel = Path()
    ..moveTo(35, 9)
    ..lineTo(760, 9)
    ..lineTo(785, 34)
    ..lineTo(759, 137)
    ..lineTo(32, 137)
    ..lineTo(9, 114)
    ..close();

  @override
  void paint(Canvas canvas) {
    if (_text.width <= 0) return;
    canvas.save();
    canvas.translate(5, 9);
    canvas.drawPath(_panel, _stroke(_ink, 9));
    canvas.drawPath(_panel, _fill(_purple));
    canvas.restore();
    canvas.drawPath(_panel, _stroke(_ink, 10));
    canvas.drawPath(_panel, _stroke(_cyan, 5));
    canvas.drawPath(_panel, _fill(_ink));
    canvas.save();
    canvas.translate(396, 84);
    canvas.scale(math.min(1.2, 687 / _text.width), 1.13);
    _text.paint(canvas, Offset(-_text.width / 2, -_text.height / 2));
    canvas.restore();
  }

  @override
  void dispose() => _text.dispose();
}

class Sticker extends Art {
  @override
  final name = 'sticker';
  @override
  final size = const Size(260, 260);

  final _label = _title('OOF!', _fill(_paper));
  final _border = _title('OOF!', _stroke(_ink, 17));
  final _shadow = _title('OOF!', _fill(_cyan));
  final _burst = Path();
  final _dots = Path();

  Sticker() {
    const spikes = [
      1.0,
      .89,
      .98,
      .85,
      1.02,
      .90,
      1.0,
      .84,
      .98,
      .92,
      1.0,
      .94,
    ];
    for (var i = 0; i < spikes.length * 2; i++) {
      final theta = i * math.pi / spikes.length;
      final r = i.isEven ? 114 * spikes[i ~/ 2] : 71.0;
      final x = r * math.cos(theta);
      final y = r * math.sin(theta);
      if (i == 0) {
        _burst.moveTo(x, y);
      } else {
        _burst.lineTo(x, y);
      }
    }
    _burst.close();
    for (var y = -7; y <= 7; y++) {
      for (var x = -7; x <= 7; x++) {
        final center = Offset(x * 9.0 + (y.isEven ? 0 : 4.5), y * 9.0);
        if (center.distance < 67) {
          _dots.addOval(Rect.fromCircle(center: center, radius: 2.1 + y / 6));
        }
      }
    }
  }

  @override
  void paint(Canvas canvas) {
    canvas.save();
    canvas.translate(130, 132);
    canvas.drawPath(_burst, _stroke(_paper, 20));
    canvas.drawPath(_burst, _stroke(_ink, 11));
    canvas.drawPath(_burst, _fill(_lime));
    canvas.drawPath(_dots, _fill(_ink.withValues(alpha: .22)));
    canvas.rotate(-.22);
    canvas.scale(184 / _label.width, .93);
    final at = Offset(-_label.width / 2, 4 - _label.height / 2);
    _border.paint(canvas, at + const Offset(2, 8));
    _border.paint(canvas, at);
    _shadow.paint(canvas, at + const Offset(2, 6));
    _label.paint(canvas, at);
    canvas.restore();
  }

  @override
  void dispose() {
    _border.dispose();
    _label.dispose();
    _shadow.dispose();
  }
}
