import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

import '../../media/frame_grid.dart';
import '../../media/video_engine.dart';
import '../preview_resolution.dart';

enum PreviewDecodeFailure implements Exception { damaged, input, codec, device }

/// Output dimensions use the display orientation and never upscale the source.
final class PreviewFormat {
  PreviewFormat(
    VideoInfo video, {
    int? longEdge = 960,
    this.cacheBytes = 192 << 20,
  }) {
    final size = video.frameSize ?? (width: 960, height: 540);
    final output = previewSize(size, longEdge);
    width = output.width;
    height = output.height;
    fps = video.samplingFrameRate;
  }

  final int cacheBytes;
  late final int width, height;
  late final double fps;
  int get bytes => width * height * 4;
  int get capacity => (cacheBytes ~/ bytes).clamp(2, 180);
  int get softwareCapacity =>
      math.min(capacity, ((192 << 20) ~/ bytes).clamp(2, 180));
  bool matches(PreviewFormat other) =>
      width == other.width &&
      height == other.height &&
      capacity == other.capacity;
  int index(Duration t) => roundedFrame(t, fps);
  int micros(int frame) => frameTime(frame, fps).inMicroseconds;
}

typedef _Open = Pointer<Void> Function(Pointer<Utf8>, Int32, Int32, Int32);
typedef _OpenGpu = Pointer<Void> Function(
  Pointer<Utf8>,
  Int32,
  Int32,
  Int32,
  Int64,
);
typedef _Resize = Int32 Function(Pointer<Void>, Int32, Int32);
typedef _Handle = UintPtr Function(Pointer<Void>);
typedef _Slot = Int32 Function(Pointer<Void>, Int32);
typedef _Read = Int32 Function(Pointer<Void>, Int32, Pointer<Uint8>);
typedef _Seek = Int32 Function(Pointer<Void>, Int64);
typedef _Next = Int64 Function(Pointer<Void>, Int64);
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
  _Decoder(_Config config, int? adapter, PreviewFormat format)
    : _lib = _load(config.dll),
      _bytes = format.bytes {
    try {
      _handle = using((arena) {
        final path = config.video.path.toNativeUtf8(allocator: arena);
        final w = format.width, h = format.height;
        final rotation = (360 - config.video.rotation) % 360;
        if (adapter != null) {
          final open = _lib
              .lookupFunction<
                _OpenGpu,
                Pointer<Void> Function(Pointer<Utf8>, int, int, int, int)
              >('pam_open_gpu');
          return open(path, w, h, rotation, adapter);
        }
        final open = _lib
            .lookupFunction<
              _Open,
              Pointer<Void> Function(Pointer<Utf8>, int, int, int)
            >('pam_open');
        return open(path, w, h, rotation);
      });
      if (_handle == nullptr) {
        if (adapter != null) throw PreviewDecodeFailure.device;
        throw StateError('Could not open preview decoder');
      }
    } catch (_) {
      _lib.close();
      rethrow;
    }
  }

  final DynamicLibrary _lib;
  int _bytes;
  late final _resize = _lib
      .lookupFunction<_Resize, int Function(Pointer<Void>, int, int)>(
        'pam_resize',
      );
  final _buffers = <Pointer<Uint8>>[];
  int get surface => _shared;
  late int _shared = _getSurface(_handle);
  late final _getSurface = _lib
      .lookupFunction<_Handle, int Function(Pointer<Void>)>('pam_handle');
  late final _store = _lib
      .lookupFunction<_Slot, int Function(Pointer<Void>, int)>('pam_store');
  late final _present = _lib
      .lookupFunction<_Slot, int Function(Pointer<Void>, int)>('pam_present');
  late final _presentStill = _lib
      .lookupFunction<_Slot, int Function(Pointer<Void>, int)>(
        'pam_present_still',
      );
  late final _read = _lib
      .lookupFunction<_Read, int Function(Pointer<Void>, int, Pointer<Uint8>)>(
        'pam_read',
      );
  late final Pointer<Void> _handle;
  late final _seek = _lib
      .lookupFunction<_Seek, int Function(Pointer<Void>, int)>('pam_seek');
  late final _next = _lib
      .lookupFunction<_Next, int Function(Pointer<Void>, int)>('pam_next');
  late final _pixels = _lib
      .lookupFunction<_Pixels, int Function(Pointer<Void>, Pointer<Uint8>)>(
        'pam_pixels',
      );
  late final _close = _lib.lookupFunction<_Close, void Function(Pointer<Void>)>(
    'pam_close',
  );

  void seek(int us) {
    if (_seek(_handle, us) < 0) throw PreviewDecodeFailure.input;
  }

  int next(int firstUs) {
    final pts = _next(_handle, firstUs);
    // pam_next returns -1 only after draining the last buffered picture.
    return switch (pts) {
      >= -1 => pts,
      -3 => throw PreviewDecodeFailure.damaged,
      -4 => throw PreviewDecodeFailure.input,
      -5 => throw PreviewDecodeFailure.device,
      _ => throw PreviewDecodeFailure.codec,
    };
  }

  void store(int slot) {
    if (surface != 0) {
      if (_store(_handle, slot) != 0) throw PreviewDecodeFailure.device;
      return;
    }
    if (slot == _buffers.length) _buffers.add(malloc<Uint8>(_bytes));
    if (_pixels(_handle, _buffers[slot]) != 0) {
      throw StateError('Preview conversion failed');
    }
  }

  DecodedFrame output(int slot, FrameOutput mode) {
    if (surface != 0 && mode != FrameOutput.pixels) {
      final present = mode == FrameOutput.still ? _presentStill : _present;
      if (present(_handle, slot) != 0) {
        throw PreviewDecodeFailure.device;
      }
      return (surface: surface, pixels: null);
    }
    final pixels = using((arena) {
      final buffer = surface == 0 ? _buffers[slot] : arena<Uint8>(_bytes);
      if (surface != 0 && _read(_handle, slot, buffer) != 0) {
        throw PreviewDecodeFailure.device;
      }
      return TransferableTypedData.fromList([buffer.asTypedList(_bytes)]);
    });
    return (surface: surface, pixels: pixels);
  }

  void resize(PreviewFormat format) {
    if (_resize(_handle, format.width, format.height) < 0) {
      if (surface != 0) throw PreviewDecodeFailure.device;
      throw StateError('Cannot resize the preview surface');
    }
    _shared = _getSurface(_handle);
    _bytes = format.bytes;
    _releaseBuffers();
  }

  void _releaseBuffers() {
    for (final buffer in _buffers) {
      malloc.free(buffer);
    }
    _buffers.clear();
  }

  void dispose() {
    _releaseBuffers();
    _close(_handle);
    _lib.close();
  }
}

/// Source frames are independent of the edit and of the output clock. Only
/// a surface handle crosses the isolate boundary on GPU. Reverse fills the
/// preceding window in normal decode order while the current one plays.
final class _FrameCache {
  _FrameCache(this._config, this._adapter, this.format)
    : decoder = _Decoder(_config, _adapter, format);
  final _Config _config;
  final int? _adapter;
  _Decoder decoder;
  PreviewFormat format;
  int get capacity =>
      decoder.surface == 0 ? format.softwareCapacity : format.capacity;
  final _cache = SplayTreeMap<int, int>();
  // A cached image covers a missing timestamp only if we decoded its
  // successor in sequence. Nearby cached frames may come from other seeks.
  final _holdUntil = <int, int>{};
  bool _atStart = true;
  int? _firstImage;
  int _cursor = -1;
  bool _eof = false;
  int _focus = 0;
  int _from = 0, _until = 0;
  int _next = 0;
  bool _scheduled = false;
  bool _positioned = false;
  bool _closed = false;
  int get _window =>
      math.min((format.fps * .65).ceil(), math.max(0, capacity ~/ 2 - 1));

  void resize(PreviewFormat next) {
    if (format.matches(next)) return;
    _next = _until;
    _positioned = false;
    decoder.resize(next);
    format = next;
    _cache.clear();
    _holdUntil.clear();
    // Reuse the decoded frame on pause or when changing a freeze.
    if (_cursor >= 0 && !_eof) {
      decoder.store(0);
      _cache[_cursor] = 0;
    }
  }

  void _seek(int first) {
    decoder.seek(format.micros(first));
    _atStart = false;
    _cursor = -1;
    _eof = false;
  }

  int? _cached(int index) {
    if (_cache.containsKey(index)) return index;
    final first = _firstImage;
    if (first != null && index < first && _cache.containsKey(first)) {
      return first;
    }
    if (_holdUntil.isEmpty) return null;
    final before = _cache.lastKeyBefore(index);
    return (_holdUntil[before] ?? 0) > index ? before : null;
  }

  void _read(int first) {
    final pts = decoder.next(format.micros(first));
    if (pts == -1) {
      _eof = true;
      if (_cache.containsKey(_cursor)) _holdUntil[_cursor] = 0x7fffffffffffffff;
      return;
    }
    final next = format.index(Duration(microseconds: pts));
    // A soundtrack can start before the first picture. Only a fresh read
    // from the beginning proves that the leading interval has no image.
    if (_atStart) {
      _firstImage = next;
      _atStart = false;
    }
    if (_cursor >= first && next > _cursor + 1 && _cache.containsKey(_cursor)) {
      _holdUntil[_cursor] = next;
    }
    _cursor = next;
    if (_cursor < first || _cache.containsKey(_cursor)) return;
    final int slot;
    if (_cache.length >= capacity) {
      final lo = _cache.firstKey()!, hi = _cache.lastKey()!;
      final victim = _focus - lo > hi - _focus ? lo : hi;
      _holdUntil.remove(victim);
      slot = _cache.remove(victim)!;
    } else {
      slot = _cache.length;
    }
    decoder.store(slot);
    _cache[_cursor] = slot;
  }

  int? _recover(int index) {
    // A transport stream seek can land between keyframes, returning a
    // future picture or EOF. Seek farther back independently of cache size.
    // Read consecutive frames here to distinguish a real variable-rate gap.
    for (final seconds in const [1, 4, 16]) {
      final from = index - (format.fps * seconds).ceil();
      if (from > 0) {
        _seek(from);
      } else {
        // Seeking to the first PTS can skip the first keyframe's earlier
        // decode timestamp. Reopen to read the original packets in order.
        final previous = decoder;
        decoder = _Decoder(_config, _adapter, format);
        previous.dispose();
        _cache.clear();
        _holdUntil.clear();
        _atStart = true;
        _cursor = -1;
        _eof = false;
      }
      while (_cursor < index && !_eof) {
        _read(0);
      }
      final key = _cached(index);
      if (key != null || from <= 0) return key;
    }
    return _cache.firstKeyAfter(index);
  }

  DecodedFrame frame(_Request request) {
    final (frame: index, :reverse, :output) = request;
    _focus = reverse ? math.max(0, index - _window) : index;
    if (index < _from || index > _until) _next = _until;
    var key = _cached(index);
    if (key == null) {
      // Large jumps start at a keyframe. Fast playback walks smaller gaps
      // without spending time on scaling frames that will never be shown.
      // A short initial runway lets reverse start at a closer keyframe.
      // Prefetch the rest of the preceding window during playback.
      final lead = decoder.surface == 0
          ? _window
          : math.min(_window, (format.fps * .24).ceil());
      final first = reverse ? math.max(0, index - lead) : index;
      _positioned = false;
      if (_cursor >= index || _eof || index - _cursor > format.fps * 1.5) {
        _seek(first);
      }
      // When stepping forward, include the current frame in the sequential
      // read so its successor can prove a VFR hold. A seek clears the cursor.
      final stepping = !reverse && _cursor >= 0 && index == _cursor + 1;
      final readFrom = stepping ? _cursor : first;
      while (_cursor < index && !_eof) {
        _read(readFrom);
      }
      key = _cached(index) ?? _recover(index);
    }
    if (key == null) throw StateError('Empty video stream');
    final result = decoder.output(_cache[key]!, output);
    if (reverse && _window > 1) {
      final goal = math.max(0, index - _window);
      if (_cached(goal) == null &&
          (_next >= _until || _from > goal || _until < goal)) {
        preload(math.max(0, goal - _window + 2), index);
      }
    }
    return result;
  }

  void warm(int index) {
    final count = math.min(
      (format.fps * 1.4).ceil(),
      math.max(1, capacity - 2),
    );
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
    _cache.clear();
    decoder.dispose();
  }
}

/// A normal accelerated frame carries only the shared handle. Pixel data
/// is transferred for software playback and for explicit copies.
typedef DecodedFrame = ({int surface, TransferableTypedData? pixels});

/// Playback can pipeline GPU copies. A still must be ready for a single paint.
/// Pixels are a one-off readback. Software switches the decoder permanently.
enum FrameOutput { playback, still, pixels, software }

typedef _Config = ({
  SendPort reply,
  String dll,
  VideoInfo video,
  PreviewFormat format,
  int? adapter,
});
typedef _Request = ({int frame, bool reverse, FrameOutput output});

void _worker(_Config config) {
  final port = ReceivePort();
  _FrameCache? cache;
  var adapter = config.adapter;
  _Request? pending;

  void close() {
    port.close();
    cache?.dispose();
    cache = null;
  }

  var format = config.format;
  void open() {
    cache = _FrameCache(config, adapter, format);
  }

  void software() {
    adapter = null;
    cache?.dispose();
    cache = null;
    open();
  }

  void render(_Request request) {
    if (request.output == FrameOutput.software && adapter != null) software();
    final frame = cache!.frame(request);
    config.reply.send(frame);
    pending = null;
  }

  runZonedGuarded(
    () {
      try {
        open();
      } catch (_) {
        if (adapter == null) rethrow;
        software();
      }
      port.listen((message) {
        switch (message) {
          case PreviewFormat next:
            format = next;
            cache!.resize(next);
          case int first:
            cache!.warm(first);
          case _Request request:
            pending = request;
            render(request);
          case null:
            close();
        }
      });
      config.reply.send(port.sendPort);
    },
    (error, stack) {
      // Driver failures can occur during background reads as well as on
      // demand. Discard every device slot and retry the pending request once.
      if (adapter != null && error == PreviewDecodeFailure.device) {
        try {
          software();
          if (pending != null) render(pending!);
          return;
        } catch (retry, trace) {
          error = retry;
          stack = trace;
        }
      }
      close();
      config.reply.send(
        error is PreviewDecodeFailure ? error : '$error\n$stack',
      );
    },
  );
}

/// One worker owns the native decoder and its memory for a single recording.
/// The caller waits for a reply before requesting another displayed frame.
final class FrameDecoder {
  FrameDecoder({
    required VideoInfo video,
    required String ffmpeg,
    Future<int?>? adapter,
    PreviewFormat? initialFormat,
  }) : _format = initialFormat ?? PreviewFormat(video) {
    final library = File(ffmpeg).absolute.parent.uri
        .resolve('pam_preview.dll')
        .toFilePath();
    _port.listen(_receive);
    _start(library, video, adapter).onError((Object error, StackTrace _) {
      _receive(error.toString());
      _receive(null);
    });
  }

  Future<void> _start(
    String library,
    VideoInfo video,
    Future<int?>? adapter,
  ) async {
    // A lost platform-channel reply must not hold a file open or prevent
    // startup. Missing adapter information selects software decoding.
    final probe = _adapter;
    void complete(int? id) {
      if (!probe.isCompleted) probe.complete(id);
    }

    if (adapter == null) {
      complete(null);
    } else {
      adapter.then<void>(complete, onError: (Object _) => complete(null));
    }
    final luid = await probe.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => null,
    );
    if (_closing) {
      _receive(null);
      return;
    }
    await Isolate.spawn(
      _worker,
      (
        reply: _port.sendPort,
        dll: library,
        video: video,
        format: format,
        adapter: luid,
      ),
      onExit: _port.sendPort,
      onError: _port.sendPort,
      debugName: 'Video preview decoder',
    );
  }

  PreviewFormat _format;
  PreviewFormat get format => _format;

  bool resize(PreviewFormat next) {
    if (_closing || format.matches(next)) return false;
    _format = next;
    _send?.send(next);
    return true;
  }

  final _port = ReceivePort();
  final _adapter = Completer<int?>();
  final _closed = Completer<void>();
  SendPort? _send;
  int? _warm;
  _Request? _request;
  Completer<DecodedFrame>? _result;
  Object? _error;
  bool _closing = false;

  void _receive(dynamic message) {
    if (message is SendPort) {
      _send = message;
      if (_closing) {
        message.send(null);
        return;
      }
      message.send(format);
      if (_warm != null) message.send(_warm);
      if (_request != null) message.send(_request);
    } else if (message is DecodedFrame) {
      _request = null;
      _result?.complete(message);
      _result = null;
    } else {
      _error ??= message is PreviewDecodeFailure
          ? message
          : StateError(message?.toString() ?? 'Decoder closed');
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

  Future<TransferableTypedData> frame(
    int frame, {
    required bool reverse,
  }) async => (await render(
    frame,
    reverse: reverse,
    output: FrameOutput.pixels,
  )).pixels!;

  Future<DecodedFrame> render(
    int frame, {
    required bool reverse,
    FrameOutput output = FrameOutput.playback,
  }) {
    if (_closing || _error != null) {
      return Future.error(_error ?? StateError('Decoder closing'));
    }
    if (_result != null) throw StateError('Concurrent frame request');
    final result = _result = Completer<DecodedFrame>();
    _request = (frame: frame, reverse: reverse, output: output);
    _send?.send(_request);
    return result.future;
  }

  Future<void> close() {
    if (!_closing) {
      _closing = true;
      if (!_adapter.isCompleted) _adapter.complete(null);
      _send?.send(null);
    }
    return _closed.future;
  }
}
