import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/editor/time/preview_texture.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('pam_punk_studio/preview');
  final format = PreviewFormat(
    const VideoInfo(
      path: 'recording.mp4',
      duration: Duration(seconds: 12),
      frameSize: (width: 3840, height: 2160),
      hasAudio: false,
    ),
  );
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a missing renderer allows software playback', () async {
    expect(await PreviewTexture.adapter(), isNull);
    final texture = PreviewTexture();
    expect(await texture.present(123, format), isNull);
    await texture.close();
  });

  test(
    'a single texture is reused across frames and released exactly once',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'register') {
          expect(call.arguments, {'handle': 123, 'width': 960, 'height': 540});
          return 0x123456789;
        }
        expect(call.arguments, 0x123456789);
        if (call.method == 'present') return true;
        return null;
      });
      final texture = PreviewTexture();
      for (var i = 0; i < 3; i++) {
        expect(await texture.present(123, format), 0x123456789);
      }
      await texture.close();
      await texture.close();
      expect(await texture.present(123, format), isNull);
      expect(calls, [
        'register',
        'present',
        'present',
        'present',
        'unregister',
      ]);
    },
  );

  test(
    'closing a clip during registration releases the late texture',
    () async {
      final started = Completer<void>();
      final id = Completer<int>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'register') {
          started.complete();
          return id.future;
        }
        expect(call.arguments, 42);
        return null;
      });
      final texture = PreviewTexture();
      final result = texture.present(123, format);
      await started.future;
      await texture.close();
      id.complete(42);
      expect(await result, isNull);
      expect(calls, ['register', 'unregister']);
    },
  );
}
