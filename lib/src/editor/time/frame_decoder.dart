import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

import '../../media/video_engine.dart';

/// Fixed preview geometry. The source file is never resized on disk.
final class PreviewFormat {
  PreviewFormat(VideoInfo video) {
    final size = video.frameSize ?? (width: 960, height: 540);
    final scale = math.min(1.0, 960 / math.max(size.width, size.height));
    int edge(int value) => math.max(2, (value * scale / 2).round() * 2);
    width = edge(size.width);
    height = edge(size.height);
    fps = (video.averageFrameRate ?? 30).clamp(1.0, 60.0);
  }

  late final int width, height;
  late final double fps;
  int get bytes => width * height * 4;
  int get capacity => math.min(180, (192 * 1024 * 1024) ~/ bytes);
  int index(Duration t) => (t.inMicroseconds * fps / 1000000).round();
  int micros(int frame) => (frame * 1000000 / fps).round();
}

typedef _Open = Pointer<Void> Function(Pointer<Utf8>, Int32, Int32, Int32);
typedef _Seek = Int32 Function(Pointer<Void>, Int64);
typedef _Next = Int64 Function(Pointer<Void>);
typedef _Pixels = Int32 Function(Pointer<Void>, Pointer<Uint8>);
typedef _Close = Void Function(Pointer<Void>);

/// Installed next to the bundled FFmpeg DLLs. Avoid changing the process-wide
/// DLL search path, including while another player is being opened.
DynamicLibrary _load(String path) => using((arena) {
  final module = win.LoadLibraryEx(
    win.PCWSTR(path.toNativeUtf16(allocator: arena).cast()),
    win.LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | win.LOAD_LIBRARY_SEARCH_SYSTEM32,
  );
  if (module.value.isNull) {
    throw StateError('Cannot load preview decoder (${module.error})');
  }
  try {
    return DynamicLibrary.open(path);
  } finally {
    module.value.close();
  }
});

final class _Decoder {
  _Decoder(String dll, VideoInfo video, PreviewFormat format)
    : _lib = _load(dll) {
    final open = _lib
        .lookupFunction<
          _Open,
          Pointer<Void> Function(Pointer<Utf8>, int, int, int)
        >('pam_open');
    _handle = using(
      (arena) => open(
        video.path.toNativeUtf8(allocator: arena),
        format.width,
        format.height,
        (360 - video.rotation) % 360,
      ),
    );
    if (_handle == nullptr) {
      _lib.close();
      throw StateError('Could not open the recording for timed preview');
    }
  }

  final DynamicLibrary _lib;
  late final Pointer<Void> _handle;
  late final _seek = _lib
      .lookupFunction<_Seek, int Function(Pointer<Void>, int)>('pam_seek');
  late final _next = _lib.lookupFunction<_Next, int Function(Pointer<Void>)>(
    'pam_next',
  );
  late final _pixels = _lib
      .lookupFunction<_Pixels, int Function(Pointer<Void>, Pointer<Uint8>)>(
        'pam_pixels',
      );
  late final _close = _lib.lookupFunction<_Close, void Function(Pointer<Void>)>(
    'pam_close',
  );

  void seek(int us) {
    if (_seek(_handle, us) < 0) throw StateError('Preview seek failed');
  }

  int next() {
    final pts = _next(_handle);
    if (pts < -1) throw StateError('Preview decode failed');
    return pts;
  }

  void copyTo(Pointer<Uint8> out) {
    if (_pixels(_handle, out) != 0) {
      throw StateError('Preview conversion failed');
    }
  }

  void dispose() {
    _close(_handle);
    _lib.close();
  }
}

/// Source frames are independent of the edit and of the output clock. Only
/// the requested pixels cross the isolate boundary. A reverse read fills the
/// preceding window in normal decode order while the current one plays.
final class _FrameCache {
  _FrameCache(this.decoder, this.format);
  final _Decoder decoder;
  final PreviewFormat format;
  final _cache = SplayTreeMap<int, Pointer<Uint8>>();
  // A cached image covers a missing timestamp only if we decoded its
  // successor in sequence. Nearby cached frames may come from other seeks.
  final _holdUntil = <int, int>{};
  int _cursor = -1;
  bool _eof = false;
  int _focus = 0;
  int _from = 0, _until = 0;
  int _next = 0;
  bool _scheduled = false;
  bool _positioned = false;
  bool _closed = false;
  int get _window =>
      math.min((format.fps * .65).ceil(), format.capacity ~/ 2 - 1);

  void _seek(int first) {
    decoder.seek(format.micros(first));
    _cursor = -1;
    _eof = false;
  }

  int? _cached(int index) {
    if (_cache.containsKey(index)) return index;
    if (_holdUntil.isEmpty) return null;
    final before = _cache.lastKeyBefore(index);
    return (_holdUntil[before] ?? 0) > index ? before : null;
  }

  void _read(int first) {
    final pts = decoder.next();
    if (pts == -1) {
      _eof = true;
      if (_cache.containsKey(_cursor)) _holdUntil[_cursor] = 0x7fffffffffffffff;
      return;
    }
    final next = (pts * format.fps / 1000000).round();
    if (next > _cursor + 1 && _cache.containsKey(_cursor)) {
      _holdUntil[_cursor] = next;
    }
    _cursor = next;
    if (_cursor < first || _cache.containsKey(_cursor)) return;
    final Pointer<Uint8> pixels;
    if (_cache.length >= format.capacity) {
      final lo = _cache.firstKey()!, hi = _cache.lastKey()!;
      final victim = _focus - lo > hi - _focus ? lo : hi;
      _holdUntil.remove(victim);
      pixels = _cache.remove(victim)!;
    } else {
      pixels = malloc<Uint8>(format.bytes);
    }
    _cache[_cursor] = pixels;
    decoder.copyTo(pixels);
  }

  TransferableTypedData frame(int index, bool reverse) {
    _focus = reverse ? math.max(0, index - _window) : index;
    if (index < _from || index > _until) _next = _until;
    var key = _cached(index);
    if (key == null) {
      // Large jumps start at a keyframe. Fast playback walks smaller gaps
      // without spending time on scaling frames that will never be shown.
      final first = reverse ? math.max(0, index - _window) : index;
      _positioned = false;
      if (_cursor >= index || _eof || index - _cursor > format.fps * 1.5) {
        _seek(first);
      }
      while (_cursor < index && !_eof) {
        _read(first);
      }
      key = _cached(index);
      if (key == null) {
        // A seek or a fast jump skipped the image spanning a variable-rate
        // gap. Decode the preceding keyframe range once to recover it.
        _seek(math.max(0, index - _window));
        while (_cursor < index && !_eof) {
          _read(0);
        }
        key = _cached(index) ?? _cache.firstKeyAfter(index);
      }
    }
    if (key == null) throw StateError('Empty video stream');
    final bytes = TransferableTypedData.fromList([
      _cache[key]!.asTypedList(format.bytes),
    ]);
    if (reverse) {
      final goal = math.max(0, index - _window);
      if (_cached(goal) == null &&
          (_next >= _until || _from > goal || _until < goal)) {
        preload(math.max(0, goal - _window + 2), index);
      }
    }
    return bytes;
  }

  void warm(int index) {
    final count = math.min((format.fps * 1.4).ceil(), format.capacity - 2);
    _focus = index + count ~/ 2;
    preload(index, index + count);
  }

  void preload(int first, int end) {
    _positioned = false;
    _from = _next = first;
    _until = end;
    _schedule();
  }

  // Yield frequently to interactive seeks. A warm-up request never ties up
  // the decoder for a whole GOP if the user changes the selection.
  void _schedule() {
    if (_closed || _scheduled || _next >= _until) return;
    _scheduled = true;
    Timer.run(() {
      _scheduled = false;
      if (_closed) return;
      while (_next < _until) {
        final key = _cached(_next);
        if (key == null) break;
        _next = _holdUntil[key] ?? _next + 1;
      }
      if (_next >= _until) return;
      if (!_positioned &&
          (_cursor >= _next || _eof || _next - _cursor > format.fps * 1.5)) {
        _seek(_next);
      }
      _positioned = true;
      for (var i = 0; i < 3 && _next < _until; i++) {
        _read(_from);
        if (_eof) {
          _next = _until;
          return;
        }
        _next = math.max(_next, _cursor + 1);
      }
      _schedule();
    });
  }

  void dispose() {
    _closed = true;
    for (final buffer in _cache.values) {
      malloc.free(buffer);
    }
    _cache.clear();
    decoder.dispose();
  }
}

typedef _Config = ({
  SendPort reply,
  String dll,
  VideoInfo video,
  PreviewFormat format,
});
typedef _Request = ({int frame, bool reverse});

void _worker(_Config config) {
  final port = ReceivePort();
  _FrameCache? cache;
  void close() {
    port.close();
    cache?.dispose();
    cache = null;
  }

  runZonedGuarded(
    () {
      cache = _FrameCache(
        _Decoder(config.dll, config.video, config.format),
        config.format,
      );
      port.listen((message) {
        switch (message) {
          case int first:
            cache!.warm(first);
          case _Request request:
            config.reply.send(cache!.frame(request.frame, request.reverse));
          case null:
            close();
        }
      });
      config.reply.send(port.sendPort);
    },
    (error, stack) {
      close();
      config.reply.send('$error\n$stack');
    },
  );
}

/// One worker owns the native decoder and its memory for a single recording.
/// The caller waits for a reply before requesting another displayed frame.
final class FrameDecoder {
  FrameDecoder({required VideoInfo video, required String ffmpeg})
    : format = PreviewFormat(video) {
    final library = File(ffmpeg).absolute.parent.uri
        .resolve('pam_preview.dll')
        .toFilePath();
    _port.listen(_receive);
    Isolate.spawn(
      _worker,
      (reply: _port.sendPort, dll: library, video: video, format: format),
      onExit: _port.sendPort,
      onError: _port.sendPort,
      debugName: 'Speed & Time decoder',
    ).then<void>(
      (_) {},
      onError: (Object error) {
        _receive(error.toString());
        _receive(null);
      },
    );
  }
  final PreviewFormat format;
  final _port = ReceivePort();
  final _closed = Completer<void>();
  SendPort? _send;
  int? _warm;
  _Request? _request;
  Completer<TransferableTypedData>? _result;
  Object? _error;
  bool _closing = false;

  void _receive(dynamic message) {
    if (message is SendPort) {
      _send = message;
      if (_closing) {
        message.send(null);
        return;
      }
      if (_warm != null) message.send(_warm);
      if (_request != null) message.send(_request);
    } else if (message is TransferableTypedData) {
      _request = null;
      _result?.complete(message);
      _result = null;
    } else {
      _error ??= StateError(message?.toString() ?? 'Decoder closed');
      _result?.completeError(_error!);
      _result = null;
      if (message == null) {
        _port.close();
        _closed.complete();
      }
    }
  }

  void warm(Duration position) {
    if (_closing) return;
    _warm = format.index(position);
    _send?.send(_warm);
  }

  Future<TransferableTypedData> frame(int frame, {required bool reverse}) {
    if (_closing || _error != null) {
      return Future.error(_error ?? StateError('Decoder closing'));
    }
    if (_result != null) throw StateError('Concurrent frame request');
    final result = _result = Completer<TransferableTypedData>();
    _request = (frame: frame, reverse: reverse);
    _send?.send(_request);
    return result.future;
  }

  Future<void> close() {
    if (!_closing) {
      _closing = true;
      _send?.send(null);
    }
    return _closed.future;
  }
}
