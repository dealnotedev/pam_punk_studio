import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_pack.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepareStickerPack);

  test(
    'every built-in sticker has a unique ID and loops inside its artboard',
    () async {
      final ids = <String>{};
      for (final sticker in stickerPack) {
        expect(sticker.id, matches(RegExp(r'^[a-z]+$')));
        expect(ids.add(sticker.id), isTrue, reason: sticker.id);
        expect(sticker.label, isNotEmpty);
        final (period, frames) = switch (sticker.id) {
          'yescat' || 'nocat' => (const Duration(milliseconds: 160), 2),
          'tonguecat' => (const Duration(milliseconds: 140), 7),
          'facepalm' || 'raincat' => (const Duration(seconds: 2), 24),
          'mercyzener' => (const Duration(seconds: 4), 100),
          _ => (const Duration(seconds: 1), 12),
        };
        expect(sticker.period, period, reason: sticker.id);
        Duration frameStart(int index) => Duration(
          microseconds: (period.inMicroseconds * index / frames).ceil(),
        );
        final first = await _pixels(sticker, Duration.zero);
        final repeated = await _pixels(sticker, sticker.period);
        expect(listEquals(first, repeated), isTrue, reason: sticker.id);
        var moved = false;
        for (var i = 0; i < frames; i++) {
          final t = frameStart(i);
          final last = frameStart(i + 1) - const Duration(microseconds: 1);
          final key = sticker.frameAt(t);
          expect(key, i, reason: sticker.id);
          expect(sticker.frameAt(last), i, reason: sticker.id);
          expect(sticker.frameAt(t + period), key, reason: sticker.id);
          final bytes = i == 0 ? first : await _pixels(sticker, t);
          moved |= !listEquals(bytes, first);
          final w = (sticker.aspectRatio * _height).round() + _pad * 2;
          var solid = 0;
          var clipped = 0;
          for (var p = 0; p < bytes.length ~/ 4; p++) {
            final a = bytes[p * 4 + 3];
            if (a == 0) continue;
            final x = p % w;
            final y = p ~/ w;
            if (x <= _pad ||
                x >= w - _pad - 1 ||
                y <= _pad ||
                y >= _height + _pad - 1) {
              clipped++;
            }
            if (a == 255) solid++;
          }
          final reason = '${sticker.id} at frame $i';
          expect(clipped, 0, reason: reason);
          expect(
            solid,
            greaterThan(.11 * _height * (w - _pad * 2)),
            reason: reason,
          );
        }
        expect(moved, isTrue, reason: sticker.id);
      }
    },
  );

  if (const bool.fromEnvironment('STICKER_SHEET')) {
    test('draw the pack together on a preview sheet', () async {
      final recorder = PictureRecorder();
      final c = Canvas(recorder);
      c.drawColor(const Color(0xff181a35), BlendMode.src);
      for (final (i, sticker) in stickerPack.indexed) {
        c.save();
        final width = 240 * sticker.aspectRatio;
        c.translate((i % 4) * 320 + (320 - width) / 2, (i ~/ 4) * 240.0);
        sticker.paint(c, Size(width, 240), Duration.zero);
        c.restore();
      }
      final pic = recorder.endRecording();
      final image = await pic.toImage(
        1280,
        240 * (stickerPack.length / 4).ceil(),
      );
      final png = await image.toByteData(format: ImageByteFormat.png);
      final directory = await Directory('build/sticker-lab')
          .create(recursive: true);
      await File('${directory.path}/contact-sheet.png')
          .writeAsBytes(png!.buffer.asUint8List());
      image.dispose();
      pic.dispose();
    });
  }
}

const _height = 240;
const _pad = 12;

Future<Uint8List> _pixels(StickerSource sticker, Duration elapsed) async {
  final width = (sticker.aspectRatio * _height).round();
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)..translate(_pad.toDouble(), _pad.toDouble());
  sticker.paint(canvas, Size(width.toDouble(), _height.toDouble()), elapsed);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width + 2 * _pad, _height + 2 * _pad);
  final bytes = await image.toByteData();
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}
