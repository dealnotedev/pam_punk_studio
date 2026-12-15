import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

abstract interface class PcmOutput {
  int get pendingFrames;
  bool pump(bool Function(Int16List) render);
  void reset();
  void close();
}

/// Small queue of native PCM buffers. winmm consumes each one asynchronously.
/// Headers and sample storage stay pinned until WHDR_DONE or waveOutReset.
final class WindowsPcmOutput implements PcmOutput {
  static const frames = 960;
  static const _queueSize = 3;
  static const _done = 1; // WHDR_DONE
  static const _inQueue = 16; // WHDR_INQUEUE
  HWAVEOUT? _device;
  Pointer<MMTIME>? _position;
  int _submitted = 0;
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

  /// Include the partially played header. Some devices report only whole
  /// buffers or return an unsupported time format, so keep the header fallback.
  @override
  int get pendingFrames {
    final device = _device;
    final upper = queued * frames;
    if (device == null || upper == 0) return 0;
    final time = _position ??= calloc<MMTIME>();
    time.ref.wType = TIME_SAMPLES;
    if (waveOutGetPosition(device, time, sizeOf<MMTIME>()) != 0) return upper;
    final played = switch (time.ref.wType) {
      TIME_SAMPLES => time.ref.u.sample,
      TIME_MS => time.ref.u.ms * 48,
      TIME_BYTES => time.ref.u.cb ~/ 4,
      _ => null,
    };
    if (played == null) return upper;
    final pending = _submitted - played;
    return pending < upper - frames || pending > upper ? upper : pending;
  }

  @override
  bool pump(bool Function(Int16List) render) {
    if (_device == null && !_open()) return false;
    for (final b in _buffers) {
      if (_busy(b.header)) continue;
      if (!render(b.pcm.asTypedList(frames * 2))) break;
      if (waveOutWrite(_device!, b.header, sizeOf<WAVEHDR>()) != 0) {
        close();
        return false;
      }
      _submitted += frames;
    }
    return true;
  }

  @override
  void reset() {
    final device = _device;
    if (device != null) waveOutReset(device);
    _submitted = 0;
  }

  @override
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
    if (_position case final time?) calloc.free(time);
    _position = null;
  }
}
