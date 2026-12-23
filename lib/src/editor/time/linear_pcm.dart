import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../media/audio_mix.dart';
import '../../media/time_filters.dart';
import '../../media/time_plan.dart';

/// One continuous decoder for a forward run. The FFmpeg pipe applies tempo
/// correction to the recording before the editor mixes sound cues. Retaining
/// one second behind the reader permits small clock corrections without a seek.
final class LinearPcm {
  LinearPcm({
    required String ffmpeg,
    required String path,
    required this.first,
    required this.rate,
    Future<void>? previous,
    int? sourceStart,
    Duration videoDelay = Duration.zero,
    List<String> filters = const [],
  }) {
    _job = _decode(
      ffmpeg,
      path,
      previous,
      sourceStart ?? first,
      videoDelay,
      filters,
    );
  }

  /// Read a speed edit on the output clock. A seek into a long edit
  /// needs some audio history for atempo, but must not decode the whole
  /// recording from the beginning.
  factory LinearPcm.speedEdit({
    required String ffmpeg,
    required String path,
    required TimePass pass,
    required int sourceStart,
    required Duration videoDelay,
    required int position,
    required double rate,
    Future<void>? previous,
  }) {
    final begin = audioFrame(pass.start);
    final length = audioFrame(pass.end) - begin;
    final input = math.max(1, audioFrame(pass.to) - audioFrame(pass.from));
    final offset = (position - begin).clamp(0, length - 1);
    // Keep the same filter origin as export on a normal play-through.
    final skip = math.max(0, offset - 48000);
    final skippedInput = math.min(input - 1, (skip * input / length).round());
    final remaining = input - skippedInput;
    return LinearPcm(
      ffmpeg: ffmpeg,
      path: path,
      first: begin + offset,
      rate: rate,
      previous: previous,
      sourceStart: sourceStart + skippedInput,
      videoDelay: videoDelay,
      filters: [
        'apad=whole_len=$remaining',
        'atrim=end_sample=$remaining',
        'asetpts=PTS-STARTPTS',
        ...TimeFilters.speedFilters(
          inputLength: remaining,
          length: length - skip,
          rate: pass.initial,
          preservePitch: pass.preservePitch,
        ),
        if (offset > skip) ...[
          'atrim=start_sample=${offset - skip}',
          'asetpts=PTS-STARTPTS',
        ],
      ],
    );
  }

  /// First readable frame on the caller's 48 kHz clock.
  final int first;
  final double rate;
  static const _second = 48000 * 4; // 16-bit stereo
  final _buffer = Uint8List(2 * _second);
  int _written = 0, _consumed = 0;
  bool _closed = false, _done = false, _failed = false;
  Process? _process;
  Completer<void>? _room;
  late final Future<void> _job;

  bool get failed => _failed;

  Future<void> _decode(
    String ffmpeg,
    String path,
    Future<void>? previous,
    int sourceStart,
    Duration videoDelay,
    List<String> filters,
  ) async {
    try {
      // A drag can issue new seeks faster than Windows can spawn a process.
      // Only start the most recent one once the old decoder has released its file.
      if (previous != null) await previous;
      if (_closed) return;
      final process = _process = await Process.start(ffmpeg, [
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        if (sourceStart > 0 && sourceStart < audioFrame(videoDelay)) ...[
          '-itsoffset',
          (-sourceStart / 48000).toStringAsFixed(6),
        ] else if (sourceStart > 0) ...[
          '-noaccurate_seek',
          '-ss',
          (sourceStart / 48000).toStringAsFixed(6),
        ],
        '-i',
        File(path).absolute.path,
        '-map',
        '0:a:0',
        '-af',
        [
          // Keep the same origin and delayed-track handling as export.
          'atrim=start=0',
          'aresample=48000:first_pts=0',
          'aformat=sample_fmts=fltp:channel_layouts=stereo',
          ...filters,
          ...TimeFilters.tempoFilters(rate),
        ].join(','),
        '-ac',
        '2',
        '-ar',
        '48000',
        '-f',
        's16le',
        'pipe:1',
      ]);
      if (_closed) process.kill();
      final errors = process.stderr.drain<void>();
      await for (final chunk in process.stdout) {
        var start = 0;
        while (!_closed && start < chunk.length) {
          // Pausing the stdout subscription also bounds the child process.
          final space = _consumed + _second - _written;
          if (space == 0) {
            _room = Completer<void>();
            await _room!.future;
            continue;
          }
          final offset = _written % _buffer.length;
          final count = math.min(
            space,
            math.min(chunk.length - start, _buffer.length - offset),
          );
          _buffer.setRange(offset, offset + count, chunk, start);
          _written += count;
          start += count;
        }
      }
      final code = await process.exitCode;
      await errors;
      if (!_closed && code != 0) {
        throw ProcessException(ffmpeg, [], 'Source audio decode failed', code);
      }
    } catch (error) {
      _process?.kill();
      if (!_closed) {
        _failed = true;
        debugPrint('Linear PCM unavailable: $error');
      }
    } finally {
      _done = true;
      _process = null;
    }
  }

  void _resume() {
    _room?.complete();
    _room = null;
  }

  /// Copy one output block at an absolute clock position. A late decoder
  /// skips stale samples. A short audio track is followed by silence.
  bool read(double frame, Int16List out) {
    final start = ((frame - first) / rate).round() * 4;
    if (start < 0 || start < _written - _buffer.length) return false;
    if (start > _consumed) {
      _consumed = start;
      _resume();
    }
    final bytes = Uint8List.sublistView(out);
    if (!_done && start + bytes.length > _written) return false;
    final count = (_written - start).clamp(0, bytes.length);
    final offset = start % _buffer.length;
    final firstPart = math.min(count, _buffer.length - offset);
    bytes.setRange(0, firstPart, _buffer, offset);
    bytes.setRange(firstPart, count, _buffer);
    if (count < bytes.length) bytes.fillRange(count, bytes.length, 0);
    return true;
  }

  Future<void> close() {
    _closed = true;
    _process?.kill();
    _resume();
    return _job;
  }
}
