import 'package:flutter/services.dart';

final class WindowsImageClipboard {
  WindowsImageClipboard._();

  static const _channel = MethodChannel('pam_punk_studio/image_clipboard');

  static Future<void> writePng(Uint8List bytes) =>
      _channel.invokeMethod<void>('writePng', bytes);
}
