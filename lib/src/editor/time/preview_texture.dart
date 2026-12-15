import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'frame_decoder.dart';

/// The Windows runner retains its own reference to the shared image until
/// Flutter's raster thread finishes with it. Each size uses one handle.
final class PreviewTexture {
  static const _channel = MethodChannel('pam_punk_studio/preview');
  int? _id, _handle;
  final _retired = <int>{};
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

  static Future<int?> availableMemory() async {
    final info = await _call<Map<Object?, Object?>>('memory');
    final budget = info?['budget'], used = info?['usage'];
    if (budget is! int || used is! int || budget <= 0) return null;
    return (budget - used).clamp(0, budget);
  }

  Future<int?> present(
    int handle,
    PreviewFormat format, {
    bool Function()? stale,
  }) async {
    if (_closed) return null;
    final old = _id;
    if (old != null && _handle == handle) {
      return await _call<bool>('present', old) == true && !_closed ? old : null;
    }
    final id = await _call<int>('register', {
      'handle': handle,
      'width': format.width,
      'height': format.height,
    });
    if (id == null) return null;
    bool obsolete() => _closed || (stale?.call() ?? false);
    if (obsolete() || await _call<bool>('present', id) != true || obsolete()) {
      await _call<void>('unregister', id);
      return null;
    }
    _id = id;
    _handle = handle;
    if (old != null) {
      // The previous Texture widget is still in Flutter's current frame.
      _retired.add(old);
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (_retired.remove(old)) unawaited(_call<void>('unregister', old));
      });
    }
    return id;
  }

  Future<void> close() async {
    _closed = true;
    final id = _id;
    _id = null;
    final ids = [..._retired, ?id];
    _retired.clear();
    for (final texture in ids) {
      await _call<void>('unregister', texture);
    }
  }
}
