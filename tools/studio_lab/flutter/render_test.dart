import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'art.dart';
import 'measure.dart';
import 'scene.dart';

final output = Directory('build/studio_lab/flutter');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font =
        'packages/pam_punk_ui/assets/fonts/chakra_petch/'
        'ChakraPetch-BoldItalic.ttf';
    await (FontLoader(
      Themes.fontFamily,
    )..addFont(rootBundle.load(font))).load();
    await output.create(recursive: true);
  });

  test('Caption and sticker have clean transparent margins', () async {
    for (final art in [Caption(), Sticker()]) {
      final picture = art.record();
      final width = art.size.width.toInt();
      final height = art.size.height.toInt();
      final image = await picture.toImage(width, height);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('${output.path}/${art.name}.png')
          .writeAsBytes(png!.buffer.asUint8List());
      final bytes = (await image.toByteData())!.buffer.asUint8List();
      var opaque = 0;
      var edge = 0;
      for (var i = 0; i < width * height; i++) {
        final alpha = bytes[i * 4 + 3];
        if (alpha == 255) opaque++;
        if (i < width ||
            i >= width * (height - 1) ||
            i % width == 0 ||
            i % width == width - 1) {
          edge += alpha;
        }
      }
      expect(opaque / (width * height), inInclusiveRange(.25, .95));
      expect(edge, 0);
      image.dispose();
      picture.dispose();
      art.dispose();
    }
  });

  test(
    'Animation is seekable and the raster paths preserve the scene',
    () async {
      final scene = Scene();
      await scene.prepare();
      addTearDown(scene.dispose);
      const size = ui.Size(720, 1280);
      Future<Uint8List> draw(DrawMode mode, double t) =>
          pixels(scene.record(size, mode, t, 1, 1), size);
      final reference = await draw(DrawMode.direct, .31);
      final next = await draw(DrawMode.direct, .62);
      expect(difference(reference, next).mae, greaterThan(10));
      final seek = await draw(DrawMode.direct, .31);
      expect(difference(reference, seek).mae, 0);
      for (final mode in DrawMode.values.skip(1)) {
        final actual = await draw(mode, .31);
        expect(
          difference(reference, actual).mae,
          lessThan(8),
          reason: mode.name,
        );
      }
    },
  );

  const samples = int.fromEnvironment('STUDIO_SAMPLES');
  if (samples > 0) {
    test('Compare overlay render paths', () async {
      final scene = Scene();
      await scene.prepare();
      addTearDown(scene.dispose);
      await measure(scene, output, samples);
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
