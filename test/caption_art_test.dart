import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_art.dart';
import 'package:pam_punk_studio/src/editor/text/caption_text.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

const _layer = Caption(
  id: 42,
  text: 'I have a plan',
  start: Duration(seconds: 2),
  end: Duration(seconds: 3),
);

void main() {
  test(
    'only emoji clusters use the bitmap font, leaving word spacing intact',
    () {
      const symbol = '\u{1f9d1}\u{1f3fd}\u200d\u{1f4bb}';
      const words = 'One more $symbol try';
      final span = captionText(words, const TextStyle(fontSize: 64));
      expect(span.toPlainText(), words);
      expect(span.children, hasLength(3));
      expect((span.children![1] as TextSpan).text, symbol);
      expect(span.children!.first.style, isNull);
      expect(span.children!.last.style, isNull);
      expect(captionText('One more try', null).children, isNull);
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font =
        'packages/pam_punk_ui/assets/fonts/chakra_petch/'
        'ChakraPetch-BoldItalic.ttf';
    await (FontLoader(
      Themes.fontFamily,
    )..addFont(rootBundle.load(font))).load();
  });

  test(
    'caption styles, position and exact timings survive a JSON round trip',
    () {
      final layer = _layer.copyWith(
        text: 'Day 1\nSecond try',
        x: .2,
        y: .6,
        angle: -.7,
        width: .5,
        fontSize: 90,
        opacity: .7,
        alignment: TextAlign.right,
        entrance: CaptionMotion.slide,
        exit: CaptionMotion.pop,
        motionDuration: const Duration(microseconds: 125012),
      );
      for (final preset in CaptionPreset.values) {
        final styled = layer.applyPreset(preset);
        final restored = Caption.fromJson(jsonDecode(jsonEncode(styled)));
        expect(restored, styled);
        expect(restored.hashCode, styled.hashCode);
        expect(restored.x, layer.x);
        expect(restored.fontSize, layer.fontSize);
        expect(restored.motionDuration, layer.motionDuration);
      }
    },
  );

  test('hidden text and stickers keep their state through a reload', () {
    final visible = _layer.toJson();
    expect(visible.containsKey('bypassed'), isFalse);
    expect(Caption.fromJson(visible).bypassed, isFalse);
    for (final layer in [
      _layer.copyWith(bypassed: true),
      const Caption(
        id: 7,
        text: 'GG',
        stickerId: 'gg',
        start: Duration(seconds: 2),
        end: Duration(seconds: 3),
        bypassed: true,
      ),
    ]) {
      final restored = Caption.fromJson(jsonDecode(jsonEncode(layer)));
      expect(restored, layer);
      expect(restored.bypassed, isTrue);
    }
    expect(
      () => Caption.fromJson(_layer.toJson()..['bypassed'] = 'yes'),
      throwsFormatException,
    );
  });

  test(
    'invalid persisted timing, paint or geometry never reaches a renderer',
    () {
      for (final (key, invalid) in [
        ('width', double.nan),
        ('opacity', 1.1),
        ('x', -.1),
        ('motionUs', -1),
        ('endUs', 1),
        ('font', 'other'),
        ('color', -1),
        ('text', 'x' * 513),
      ]) {
        expect(
          () => Caption.fromJson(_layer.toJson()..[key] = invalid),
          throwsFormatException,
          reason: key,
        );
      }
    },
  );

  test(
    'motion is source-relative, seekable and capped at half the interval',
    () {
      final caption = _layer.copyWith(
        entrance: CaptionMotion.fade,
        exit: CaptionMotion.pop,
        motionDuration: const Duration(seconds: 2),
      );
      expect(caption.visibleAt(caption.start), isTrue);
      expect(caption.visibleAt(caption.end), isFalse);
      expect(caption.visibleAt(Duration.zero), isFalse);
      expect(caption.motionMicroseconds, 500000);
      expect(caption.motionAt(caption.start).opacity, 0);
      expect(caption.motionAt(const Duration(milliseconds: 2250)).opacity, .75);
      expect(
        caption.motionAt(const Duration(milliseconds: 2750)).scale,
        closeTo(.9, .001),
      );
      expect(caption.motionAt(const Duration(milliseconds: 2500)).scale, 1);
      final slide = caption.copyWith(entrance: CaptionMotion.slide);
      expect(
        slide.motionAt(const Duration(milliseconds: 2250)).dy,
        closeTo(.02, .001),
      );
      expect(
        slide.copyWith(motionDuration: Duration.zero).motionAt(slide.start).dy,
        0,
      );
    },
  );

  test('selecting a layer from outside shows it after its entrance motion', () {
    final long = _layer.copyWith(end: const Duration(seconds: 6));
    for (final entrance in CaptionMotion.values) {
      final layer = long.copyWith(
        entrance: entrance,
        motionDuration: const Duration(milliseconds: 500),
      );
      for (final playhead in [Duration.zero, const Duration(seconds: 8)]) {
        final seek = layer.selectionPosition(playhead);
        expect(layer.visibleAt(seek), isTrue);
        expect(layer.motionAt(seek).opacity, 1, reason: '$entrance');
        expect(layer.motionAt(seek).scale, 1, reason: '$entrance');
        expect(layer.motionAt(seek).dy, 0, reason: '$entrance');
        expect(layer.motionAt(seek).dx, 0, reason: '$entrance');
        expect(layer.motionAt(seek).angle, 0, reason: '$entrance');
      }
    }
    final fade = long.copyWith(entrance: CaptionMotion.fade);
    expect(fade.selectionPosition(Duration.zero), fade.restPosition);
    expect(fade.restPosition, const Duration(milliseconds: 2300));
    expect(_layer.restPosition, _layer.start);
    // A playhead inside the layer stays where it is.
    const inside = Duration(milliseconds: 2100);
    expect(fade.selectionPosition(inside), inside);
  });

  test(
    'wrapping is stable across output sizes and all lines fit the canvas',
    () {
      final wide = CaptionArt(_layer, const Size(1080, 1920));
      final narrow = CaptionArt(_layer.copyWith(width: .32), wide.canvasSize);
      final smaller = CaptionArt(
        _layer.copyWith(width: .32),
        const Size(720, 1280),
      );
      final many = CaptionArt(
        _layer.copyWith(text: 'One\n' * 90),
        const Size(720, 405),
      );
      for (final art in [wide, narrow, smaller, many]) {
        addTearDown(art.dispose);
      }
      expect(narrow.size.height, greaterThan(wide.size.height));
      expect(smaller.size.height, closeTo(narrow.size.height * 2 / 3, .01));
      expect(many.size.height, lessThanOrEqualTo(405));
    },
  );

  test(
    'retained and one-off drawing match and stay inside rotated bounds',
    () async {
      const size = Size(640, 480);
      for (final preset in CaptionPreset.values) {
        final layer = _layer
            .applyPreset(preset)
            .copyWith(
              angle: math.pi / 7,
              width: .55,
              opacity: .65,
              text: 'One\nTwo',
            );
        final art = CaptionArt(layer, size);
        addTearDown(art.dispose);
        final rect = art.staticBounds(layer);
        expect(rect, CaptionArt.bounds(layer, size));
        final cached = await _rgba(
          size,
          (canvas) => art.draw(canvas, layer, layer.start),
        );
        final fresh = await _rgba(
          size,
          (canvas) => CaptionArt.paint(canvas, layer, size, layer.start),
        );
        expect(listEquals(cached, fresh), isTrue, reason: preset.name);
        var highest = 0;
        var outside = 0;
        for (var i = 0; i < cached.length; i += 4) {
          final alpha = cached[i + 3];
          if (alpha == 0) continue;
          highest = math.max(highest, alpha);
          final pixel = i ~/ 4;
          if (!rect.contains(Offset(pixel % 640 + .5, pixel ~/ 640 + .5))) {
            outside++;
          }
        }
        expect(highest, inInclusiveRange(100, 167), reason: preset.name);
        expect(outside, 0, reason: preset.name);
      }
    },
  );
}

Future<Uint8List> _rgba(Size size, void Function(Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final bytes = await image.toByteData();
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}
