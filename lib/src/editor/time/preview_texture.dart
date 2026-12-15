import 'package:flutter/services.dart';

import 'frame_decoder.dart';

/// The Windows runner retains its own reference to the shared image until
/// Flutter's raster thread finishes with it. A decoder uses one handle.
final class PreviewTexture {
  static const _channel = MethodChannel('pam_punk_studio/preview');
  int? _id;
  bool _closed = false;

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<int?> adapter() => _call<int>('adapter');

  Future<int?> present(int handle, PreviewFormat format) async {
    if (_closed) return null;
    var id = _id;
    if (id == null) {
      id = await _call<int>('register', {
        'handle': handle,
        'width': format.width,
        'height': format.height,
      });
      if (id == null) return null;
      if (_closed) {
        await _call<void>('unregister', id);
        return null;
      }
      _id = id;
    }
    return await _call<bool>('present', id) == true && !_closed ? id : null;
  }

  Future<void> close() async {
    _closed = true;
    final id = _id;
    _id = null;
    if (id != null) await _call<void>('unregister', id);
  }
}
