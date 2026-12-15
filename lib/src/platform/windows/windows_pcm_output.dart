import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Small queue of native PCM buffers. winmm consumes each one asynchronously.
/// Headers and sample storage stay pinned until WHDR_DONE or waveOutReset.
final class WindowsPcmOutput {
  static const frames = 960;
  static const _queueSize = 3;
  static const _done = 1; // WHDR_DONE
  static const _inQueue = 16; // WHDR_INQUEUE
  HWAVEOUT? _device;
  final _buffers = <({Pointer<WAVEHDR> header, Pointer<Int16> pcm})>[];

  bool _open() {
    final handle = calloc<Pointer>();
    final format = calloc<WAVEFORMATEX>();
    try {
      format.ref
        ..wFormatTag = WAVE_FORMAT_PCM
        ..nChannels = 2
        ..nSamplesPerSec = 48000
        ..nAvgBytesPerSec = 192000
        ..nBlockAlign = 4
        ..wBitsPerSample = 16;
      if (waveOutOpen(handle, 0xffffffff, format, null, null, CALLBACK_NULL) !=
          0) {
        return false;
      }
      final device = HWAVEOUT(handle.value);
      _device = device;
      for (var n = 0; n < _queueSize; n++) {
        final header = calloc<WAVEHDR>();
        final pcm = calloc<Int16>(frames * 2);
        header.ref
          ..lpData = PSTR(pcm.cast())
          ..dwBufferLength = frames * 4;
        if (waveOutPrepareHeader(device, header, sizeOf<WAVEHDR>()) != 0) {
          calloc.free(header);
          calloc.free(pcm);
          close();
          return false;
        }
        _buffers.add((header: header, pcm: pcm));
      }
      return true;
    } finally {
      calloc.free(format);
      calloc.free(handle);
    }
  }

  bool _busy(Pointer<WAVEHDR> header) =>
      header.ref.dwFlags & (_inQueue | _done) == _inQueue;
  int get queued => _buffers.where((b) => _busy(b.header)).length;

  bool pump(bool Function(Int16List) render) {
    if (_device == null && !_open()) return false;
    for (final b in _buffers) {
      if (_busy(b.header)) continue;
      if (!render(b.pcm.asTypedList(frames * 2))) break;
      if (waveOutWrite(_device!, b.header, sizeOf<WAVEHDR>()) != 0) {
        close();
        return false;
      }
    }
    return true;
  }

  void reset() {
    final device = _device;
    if (device != null) waveOutReset(device);
  }

  void close() {
    final device = _device;
    if (device == null) return;
    reset();
    for (final b in _buffers) {
      if (waveOutUnprepareHeader(device, b.header, sizeOf<WAVEHDR>()) == 0) {
        calloc.free(b.pcm);
        calloc.free(b.header);
      }
    }
    _buffers.clear();
    waveOutClose(device);
    _device = null;
  }
}
