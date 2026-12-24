import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_mix.dart';
import 'video_engine.dart';

/// Peak magnitudes on the recording clock, independent of trims and edits.
final class SourceWaveform {
  factory SourceWaveform({
    required Duration duration,
    required List<double> peaks,
  }) {
    final tree = Uint16List(peaks.length * 2);
    for (var i = 0; i < peaks.length; i++) {
      tree[peaks.length + i] = (peaks[i].clamp(0.0, 1.0) * 32768).round();
    }
    return SourceWaveform._(duration, tree);
  }

  SourceWaveform._(this.duration, this._tree) {
    // The second half holds the peaks. Each parent holds the louder child
    // so drawing a zoomed-out strip never scans the whole soundtrack.
    for (var i = _tree.length ~/ 2 - 1; i > 0; i--) {
      _tree[i] = math.max(_tree[i * 2], _tree[i * 2 + 1]);
    }
  }

  final Duration duration;
  final Uint16List _tree;

  /// The maximum full-scale amplitude from [start] up to, excluding, [end].
  double peakBetween(Duration start, Duration end) {
    final length = duration.inMicroseconds;
    final from = math.max(start.inMicroseconds, 0);
    final to = math.min(end.inMicroseconds, length);
    if (to <= from) return 0;
    final count = _tree.length ~/ 2;
    var left = count + from * count ~/ length;
    var right = count + (to * count + length - 1) ~/ length;
    var peak = 0;
    while (left < right) {
      if (left.isOdd) peak = math.max(peak, _tree[left++]);
      if (right.isOdd) peak = math.max(peak, _tree[--right]);
      left >>= 1;
      right >>= 1;
    }
    return peak / 32768;
  }
}

/// Owns one background scan. Cancellation also waits for FFmpeg to release
/// the input before [result] completes, so the recording can be recycled.
class SourceWaveformTask {
  SourceWaveformTask({required String ffmpegPath, required VideoInfo video}) {
    _result = _start(ffmpegPath, video);
  }

  late final Future<SourceWaveform?> _result;
  Future<SourceWaveform?> get result => _result;
  SendPort? _control;
  bool _cancelled = false;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _control?.send(null);
  }

  Future<SourceWaveform?> _start(String ffmpeg, VideoInfo video) async {
    if (!video.hasAudio || audioFrame(video.duration) <= 0) return null;
    final ready = ReceivePort();
    ready.listen((port) {
      _control = port as SendPort;
      if (_cancelled) _control!.send(null);
    });
    try {
      final waveform = await _scan(ffmpeg, video, ready.sendPort);
      return _cancelled ? null : waveform;
    } on Exception {
      // A failed optional scan must leave playback and trimming available.
      return null;
    } finally {
      _control = null;
      ready.close();
    }
  }
}

Future<SourceWaveform?> _scan(String ffmpeg, VideoInfo video, SendPort ready) =>
    Isolate.run(() async {
      final frames = audioFrame(video.duration);
      final process = await Process.start(ffmpeg, [
        '-nostdin', '-hide_banner', '-loglevel', 'error',
        '-i', File(video.path).absolute.path,
        '-map', '0:a:0',
        // Same time origin as playback and export, including a late track.
        '-af',
        'atrim=start=0,aresample=48000:first_pts=0,atrim=end_sample=$frames',
        '-ac', '2', '-ar', '48000', '-f', 's16le', 'pipe:1',
      ]);
      final control = ReceivePort();
      var cancelled = false;
      control.listen((_) {
        cancelled = true;
        process.kill();
      });
      ready.send(control.sendPort);
      try {
        // 5 ms bins at 48 kHz. Widen them for long recordings to keep the
        // complete peak index at or below 4 MiB.
        final count = math.min((frames + 239) ~/ 240, 1 << 20);
        final tree = Uint16List(count * 2);
        await Future.wait([
          process.stderr.drain<void>(),
          _readPeaks(process.stdout, frames, tree),
        ], eagerError: true);
        final code = await process.exitCode;
        if (cancelled || code != 0) return null;
        return SourceWaveform._(video.duration, tree);
      } catch (_) {
        process.kill();
        await process.exitCode;
        rethrow;
      } finally {
        control.close();
      }
    }, debugName: 'Source waveform');

/// Stream both channels at full rate to keep short transients, including
/// opposite-polarity samples that would cancel in a mono downmix.
Future<void> _readPeaks(
  Stream<List<int>> stream,
  int frames,
  Uint16List tree,
) async {
  final count = tree.length ~/ 2;
  var bin = 0, samples = 0, peak = 0;
  var pending = -1;
  await for (final chunk in stream.timeout(const Duration(seconds: 30))) {
    if (chunk.isEmpty) continue;
    var bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    // The pipe can split even a single 16-bit sample across reads.
    if (pending >= 0) {
      bytes = Uint8List(bytes.length + 1)
        ..[0] = pending
        ..setRange(1, bytes.length + 1, bytes);
    }
    pending = bytes.length.isOdd ? bytes.last : -1;
    final data = ByteData.sublistView(bytes);
    var offset = 0;
    while (offset + 1 < bytes.length) {
      if (bin >= count) throw const FormatException('Excess audio samples');
      final until = ((bin + 1) * frames + count - 1) ~/ count * 2;
      final n = math.min(until - samples, (bytes.length - offset) ~/ 2);
      final stop = offset + n * 2;
      for (; offset < stop; offset += 2) {
        final sample = data.getInt16(offset, Endian.little).abs();
        if (sample > peak) peak = sample;
      }
      samples += n;
      if (samples == until) {
        tree[count + bin++] = peak;
        peak = 0;
      }
    }
  }
  if (pending >= 0 || samples == 0 || samples.isOdd) {
    throw const FormatException('Incomplete stereo audio');
  }
  // Leave any missing tail silent when the audio ends before the picture.
  if (bin < count) tree[count + bin] = peak;
}
