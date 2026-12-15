import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../media/audio_mix.dart';
import '../../media/video_engine.dart';

/// One page of the original recording at 48 kHz, interleaved stereo. Readers
/// can use each complete frame as soon as its bytes arrive from the decoder.
final class _Page {
  _Page(this.index, int frames) : samples = Int16List(frames * 2);
  final int index;
  final Int16List samples;
  int bytes = 0;
  Process? process;
  bool cancelled = false;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    process?.kill();
  }
}

/// Bounded source cache. Pages are indexed by original timestamps so changing
/// a rate, replay count or direction never invalidates decoded samples.
final class LivePcm {
  static const _seconds = 8;
  static const _frames = _seconds * 48000;
  static const _capacity = 6; // 48 s, at most 8.8 MiB of decoded audio.
  final _pages = <int, _Page>{};
  final _wanted = <int>{};
  _Page? _active;
  VideoInfo? _video;
  String _ffmpeg = '';
  int _length = 0;
  bool _failed = false;
  Future<void>? _job;

  bool get failed => _failed;
  bool get hasAudio => _length > 0 && !_failed;

  void prepare({
    required VideoInfo video,
    required String ffmpeg,
    Duration? sourcePosition,
  }) {
    if (_video != video || _ffmpeg != ffmpeg) {
      unawaited(clear());
      _video = video;
      _ffmpeg = ffmpeg;
      _length = video.hasAudio ? audioFrame(video.duration) : 0;
    }
    if (hasAudio && sourcePosition != null) {
      request([audioFrame(sourcePosition).clamp(0, _length - 1)]);
    }
  }

  /// Most urgent position first. Jumping to an uncached distant page
  /// interrupts speculative work. Repeated requests reuse the same stream.
  void request(Iterable<int> positions) {
    if (!hasAudio) return;
    _wanted.clear();
    for (final frame in positions) {
      if (frame < 0 || frame >= _length) continue;
      final index = frame ~/ _frames;
      if (!_wanted.add(index)) continue;
      final page = _pages.remove(index);
      if (page != null) _pages[index] = page;
      if (_wanted.length == _capacity) break;
    }
    if (_wanted.isEmpty) return;
    if (_active case final page?) {
      if (!_wanted.contains(page.index) && !_pages.containsKey(_wanted.first)) {
        _pages.remove(page.index);
        page.cancel();
      }
      return;
    }
    _start();
  }

  void _start() {
    if (_failed) return;
    final index = _wanted.where((i) => !_pages.containsKey(i)).firstOrNull;
    if (index == null) return;
    if (_pages.length >= _capacity) _pages.remove(_pages.keys.first);
    final frames = math.min(_frames, _length - index * _frames);
    final page = _Page(index, frames);
    _active = page;
    _pages[index] = page;
    _job = _read(page, _video!.path, _ffmpeg).whenComplete(() {
      _active = null;
      _job = null;
      _start();
    });
  }

  Future<void> _read(_Page page, String path, String ffmpeg) async {
    try {
      final count = page.samples.length ~/ 2;
      final process = page.process = await Process.start(ffmpeg, [
        '-hide_banner', '-loglevel', 'error', '-nostdin',
        '-noaccurate_seek', '-ss', '${page.index * _seconds}',
        '-i', File(path).absolute.path, '-map', '0:a:0',
        // Match the export clock, including pre-roll and delayed soundtracks.
        '-af',
        'atrim=start=0,aresample=48000:first_pts=0,'
            'apad=whole_len=$count,atrim=end_sample=$count',
        '-ac', '2', '-ar', '48000', '-f', 's16le', 'pipe:1',
      ]);
      if (page.cancelled) process.kill();
      final errorDrain = process.stderr.drain<void>();
      final buffer = Uint8List.view(page.samples.buffer);
      await for (final bytes in process.stdout) {
        if (page.cancelled) continue;
        final n = math.min(bytes.length, buffer.length - page.bytes);
        buffer.setRange(page.bytes, page.bytes + n, bytes);
        page.bytes += n;
      }
      final code = await process.exitCode;
      await errorDrain;
      if (code != 0) {
        throw ProcessException(ffmpeg, [], 'Source audio decode failed', code);
      }
    } catch (error) {
      page.process?.kill();
      if (!page.cancelled) {
        _failed = true;
        debugPrint('Live PCM unavailable: $error');
      }
    }
  }

  /// Returns null only for audio that has not arrived yet. An early end to
  /// the recording is silence, just as it is in the export graph.
  int? read(int frame, int channel) {
    if (_failed || frame < 0 || frame >= _length) return 0;
    final page = _pages[frame ~/ _frames];
    if (page == null) return null;
    final offset = frame % _frames;
    if (offset >= page.bytes ~/ 4) return page == _active ? null : 0;
    return page.samples[2 * offset + channel];
  }

  @visibleForTesting
  Future<void> get settled async {
    while (_job != null) {
      await _job;
    }
  }

  Future<void> clear() async {
    _video = null;
    _failed = false;
    _length = 0;
    _pages.clear();
    _wanted.clear();
    _active?.cancel();
    await _job;
  }
}
