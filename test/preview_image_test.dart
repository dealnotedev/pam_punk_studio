import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/editor/time/preview_image.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final format = PreviewFormat(
    const VideoInfo(
      path: 'preview.mp4',
      frameSize: (width: 4, height: 2),
      duration: Duration(seconds: 1),
      hasAudio: false,
    ),
  );
  TransferableTypedData pixels() =>
      TransferableTypedData.fromList([Uint8List(format.bytes)]);

  test(
    'codec errors reach the caller and incomplete frames cannot be uploaded',
    () async {
      final error = StateError('Codec failed');
      await expectLater(
        previewImage(format, pixels(), decode: (_, _) => Future.error(error)),
        throwsA(same(error)),
      );
      await expectLater(
        previewImage(format, TransferableTypedData.fromList([Uint8List(1)])),
        throwsFormatException,
      );
      final next = await previewImage(format, pixels());
      expect(next.width, format.width);
      next.dispose();
    },
  );

  test(
    'a timed out decode rejects the frame and releases any late image',
    () async {
      final lateImage = await previewImage(format, pixels());
      final delayed = Completer<ui.Image>();
      final result = previewImage(
        format,
        pixels(),
        decode: (_, _) => delayed.future,
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(result, throwsA(isA<TimeoutException>()));
      delayed.complete(lateImage);
      await Future<void>.delayed(Duration.zero);
      expect(lateImage.debugDisposed, isTrue);
    },
  );
}
