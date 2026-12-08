import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

enum VideoCodec { hevc, avc }

final class VideoInfo {
  const VideoInfo({
    required this.path,
    required this.duration,
    required this.hasAudio,
    this.frameSize,
    this.averageFrameRate,
  });

  final String path;
  final Duration duration;
  final bool hasAudio;
  final ({int width, int height})? frameSize;
  final double? averageFrameRate;
}

final class EncodeProgress {
  const EncodeProgress({
    required this.attempt,
    required this.pass,
    required this.fraction,
    this.speed,
  });

  final int attempt;
  final int pass;
  final double fraction;
  final String? speed;

  /// Reserve part of the bar for retries and leave 100% for a published file.
  double get overallFraction {
    final lowerBound = 1 - math.pow(0.15, attempt - 1);
    final upperBound = 1 - math.pow(0.15, attempt);
    final passWeight = pass == 1 ? 0.45 * fraction : 0.45 + 0.55 * fraction;
    return (lowerBound + (upperBound - lowerBound) * passWeight).clamp(
      0.0,
      0.99,
    );
  }
}

final class EncodeCancelled implements Exception {
  const EncodeCancelled();
}

enum VideoFailure implements Exception {
  toolsMissing,
  videoTrackMissing,
  durationUnknown,
  invalidTrimRange,
  outputAlreadyExists,
  segmentTooLong,
  emptyOutput,
  fileSizeLimit,
}

final class VideoProbeFailure implements Exception {
  const VideoProbeFailure(this.diagnostics);

  final String diagnostics;
}

final class VideoEncodingFailure implements Exception {
  const VideoEncodingFailure(this.exitCode, this.diagnostics);

  final int exitCode;
  final String diagnostics;
}

final class EncodeTask {
  EncodeTask._();

  late final Future<File> result;
  Process? _process;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  void _checkCancelled() {
    if (_cancelled) throw const EncodeCancelled();
  }
}

final class VideoEngine {
  VideoEngine._(this._ffmpeg, this._ffprobe);

  static const maxOutputBytes = 10000000;
  static const outputWidth = 1280;
  static const outputHeight = 720;
  static const maxAttempts = 4;
  static const _initialTargetBytes = 9800000;
  static const _retryTargetBytes = 9700000;
  static const _containerBitRate = 24000;
  static const _minimumVideoBitRate = 16000;
  static const _utf8 = Utf8Codec(allowMalformed: true);
  static const _coverPosition = Duration(seconds: 20);
  static const _shortCoverOffset = Duration(milliseconds: 100);
  // The JPEG uses square pixels. Size it by the displayed aspect ratio
  // even when the source contains non-square pixels.
  static const _coverFilter =
      "scale=w='max(1,round(min(3840,min(ih,480)*dar)))':"
      "h='max(1,round(min(min(ih,480),3840/dar)))':flags=lanczos,setsar=1";

  final String _ffmpeg;
  final String _ffprobe;
  final _pendingCovers = <String, Future<File?>>{};

  static Directory get exportDirectory {
    final home = Platform.environment['USERPROFILE'] ?? Directory.current.path;
    return Directory(
      [home, 'Videos', 'Pam Punk Studio'].join(Platform.pathSeparator),
    );
  }

  static Directory get highlightCacheDirectory => Directory.fromUri(
    File(Platform.resolvedExecutable).parent.uri
        .resolve('highlights-thumbnails/'),
  );

  static Future<VideoEngine> discover() async {
    final extension = Platform.isWindows ? '.exe' : '';
    final distribution = File(Platform.resolvedExecutable).parent.uri
        .resolve('ffmpeg/');

    for (final directory in [distribution.resolve('bin/'), distribution]) {
      final ffmpeg = File.fromUri(directory.resolve('ffmpeg$extension'));
      final ffprobe = File.fromUri(directory.resolve('ffprobe$extension'));
      if (await ffmpeg.exists() && await ffprobe.exists()) {
        return VideoEngine._(ffmpeg.path, ffprobe.path);
      }
    }

    throw VideoFailure.toolsMissing;
  }

  Future<VideoInfo> probe(String path) async {
    final input = File(path).absolute;
    final result = await Process.run(
      _ffprobe,
      [
        '-v',
        'error',
        '-show_entries',
        'format=duration:stream=codec_type,duration,width,height,avg_frame_rate:'
            'stream_disposition=attached_pic',
        '-of',
        'json',
        '-i',
        input.path,
      ],
      stdoutEncoding: _utf8,
      stderrEncoding: _utf8,
    );
    if (result.exitCode != 0) {
      throw VideoProbeFailure(result.stderr as String);
    }

    final metadata =
        jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final streams =
        (metadata['streams'] as List?)?.whereType<Map>() ?? const [];
    final videoStreams = streams.where((stream) {
      final disposition = stream['disposition'] as Map?;
      return stream['codec_type'] == 'video' &&
          disposition?['attached_pic'] != 1;
    });
    if (videoStreams.isEmpty) throw VideoFailure.videoTrackMissing;

    final primaryVideo = videoStreams.first;
    final format = metadata['format'] as Map?;
    final duration =
        _parseDuration(primaryVideo['duration']) ??
        _parseDuration(format?['duration']);
    if (duration == null) {
      throw VideoFailure.durationUnknown;
    }
    final width = primaryVideo['width'];
    final height = primaryVideo['height'];
    return VideoInfo(
      path: input.path,
      duration: duration,
      hasAudio: streams.any((stream) => stream['codec_type'] == 'audio'),
      frameSize: width is int && width > 0 && height is int && height > 0
          ? (width: width, height: height)
          : null,
      averageFrameRate: _parseFrameRate(primaryVideo['avg_frame_rate']),
    );
  }

  Future<Uint8List?> thumbnail(
    String path, {
    Duration position = Duration.zero,
  }) => _readJpeg(
    File(path).absolute.path,
    position: position,
    filter: _fitAndPad(160, 90),
  );

  /// Reuses a cached cover until the source file changes.
  Future<File?> highlightCover(String path, {Directory? cacheDirectory}) async {
    try {
      final source = File(path).absolute;
      final stat = await source.stat();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) return null;

      final id = sha256.convert(
        utf8.encode(
          jsonEncode([
            'cover-v1',
            source.uri.normalizePath().toString(),
            stat.size,
            stat.modified.microsecondsSinceEpoch,
            stat.changed.microsecondsSinceEpoch,
          ]),
        ),
      );
      final directory = (cacheDirectory ?? highlightCacheDirectory).absolute;
      final cached = File.fromUri(directory.uri.resolve('$id.jpg'));
      if (await _hasCover(cached)) return cached;

      return await _pendingCovers.putIfAbsent(cached.path, () async {
        try {
          return await _createCover(source, cached);
        } finally {
          _pendingCovers.remove(cached.path);
        }
      });
    } catch (error) {
      if (error is FileSystemException ||
          error is ProcessException ||
          error is VideoFailure ||
          error is VideoProbeFailure ||
          error is StateError ||
          error is FormatException) {
        return null;
      }
      rethrow;
    }
  }

  Future<File?> _createCover(File source, File cached) async {
    final directory = cached.parent;
    await directory.create(recursive: true);
    final video = await probe(source.path);
    final nearEnd = video.duration > _shortCoverOffset
        ? video.duration - _shortCoverOffset
        : Duration.zero;
    final position = video.duration > _coverPosition ? _coverPosition : nearEnd;
    // A sparse or variable-frame-rate clip may have no frame that late.
    final earlier = position > _shortCoverOffset
        ? position - _shortCoverOffset
        : Duration.zero;
    final positions = {position, earlier, video.duration ~/ 2, Duration.zero};
    Uint8List? bytes;
    for (final timestamp in positions) {
      bytes = await _readJpeg(
        source.path,
        position: timestamp,
        filter: _coverFilter,
      );
      if (bytes != null) break;
    }
    if (bytes == null) return null;

    final work = await directory.createTemp('.cover-');
    final candidate = File.fromUri(work.uri.resolve('frame.jpg'));
    try {
      await candidate.writeAsBytes(bytes, flush: true);
      if (await _hasCover(cached)) return cached;
      return await candidate.rename(cached.path);
    } on FileSystemException {
      return await _hasCover(cached) ? cached : null;
    } finally {
      try {
        if (await candidate.exists()) await candidate.delete();
        await work.delete();
      } on FileSystemException {
        // Keep a successfully published cover if only cleanup failed.
      }
    }
  }

  static Future<bool> _hasCover(File file) async {
    final stat = await file.stat();
    return stat.type == FileSystemEntityType.file && stat.size > 4;
  }

  Future<Uint8List?> _readJpeg(
    String path, {
    required Duration position,
    required String filter,
  }) async {
    final result = await Process.run(
      _ffmpeg,
      [
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-ss',
        _timestamp(position),
        '-i',
        path,
        '-map',
        '0:V:0',
        '-vf',
        filter,
        '-frames:v',
        '1',
        '-an',
        '-sn',
        '-dn',
        '-c:v',
        'mjpeg',
        '-q:v',
        '5',
        '-f',
        'image2pipe',
        'pipe:1',
      ],
      stdoutEncoding: null,
      stderrEncoding: _utf8,
    );
    final bytes = result.stdout as List<int>;
    if (result.exitCode != 0 || bytes.isEmpty) return null;
    return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }

  Future<List<Uint8List?>> thumbnails(
    VideoInfo video, {
    int count = 8,
    bool Function()? isCancelled,
  }) async {
    RangeError.checkValueInInterval(count, 1, 60, 'count');
    final frames = <Uint8List?>[];
    for (var index = 0; index < count; index++) {
      if (isCancelled?.call() ?? false) break;
      final center =
          video.duration.inMicroseconds * (2 * index + 1) ~/ (2 * count);
      frames.add(
        await thumbnail(video.path, position: Duration(microseconds: center)),
      );
    }
    return frames;
  }

  EncodeTask encode({
    required VideoInfo video,
    required Duration start,
    required Duration end,
    required String outputPath,
    VideoCodec codec = VideoCodec.hevc,
    void Function(EncodeProgress progress)? onProgress,
  }) {
    final task = EncodeTask._();
    task.result = _encode(
      task: task,
      video: video,
      start: start,
      end: end,
      output: File(outputPath).absolute,
      codec: codec,
      onProgress: onProgress,
    );
    return task;
  }

  Future<File> _encode({
    required EncodeTask task,
    required VideoInfo video,
    required Duration start,
    required Duration end,
    required File output,
    required VideoCodec codec,
    required void Function(EncodeProgress progress)? onProgress,
  }) async {
    if (start.isNegative || end <= start || end > video.duration) {
      throw VideoFailure.invalidTrimRange;
    }
    if (await FileSystemEntity.type(output.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw VideoFailure.outputAlreadyExists;
    }

    final interval = end - start;
    final availableBitRate =
        _initialTargetBytes * 8000000 ~/ interval.inMicroseconds -
        _containerBitRate;
    final audioBitRate = video.hasAudio
        ? (availableBitRate ~/ 8).clamp(24000, 128000)
        : 0;
    var videoBitRate = availableBitRate - audioBitRate;
    if (videoBitRate < _minimumVideoBitRate) {
      throw VideoFailure.segmentTooLong;
    }

    task._checkCancelled();
    await output.parent.create(recursive: true);
    final work = await output.parent.createTemp('.pam-punk-studio-encode-');
    final candidate = File.fromUri(work.uri.resolve('candidate.mp4'));

    try {
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        for (var pass = 1; pass <= 2; pass++) {
          await _encodePass(
            task: task,
            arguments: _encodeArguments(
              video: video,
              start: start,
              interval: interval,
              codec: codec,
              videoBitRate: videoBitRate,
              audioBitRate: audioBitRate,
              attempt: attempt,
              pass: pass,
            ),
            work: work,
            interval: interval,
            attempt: attempt,
            pass: pass,
            onProgress: onProgress,
          );
        }

        final actualBytes = await candidate.length();
        task._checkCancelled();
        if (actualBytes <= 0) throw VideoFailure.emptyOutput;
        if (actualBytes < maxOutputBytes) {
          return _publish(candidate, output);
        }
        if (attempt < maxAttempts) {
          videoBitRate = _reducedBitRate(
            videoBitRate,
            actualBytes,
            interval,
            audioBitRate,
          );
        }
      }
      throw VideoFailure.fileSizeLimit;
    } finally {
      try {
        await work.delete(recursive: true);
      } on FileSystemException {
        // A cleanup failure should not hide the encoding result.
      }
    }
  }

  static List<String> _encodeArguments({
    required VideoInfo video,
    required Duration start,
    required Duration interval,
    required VideoCodec codec,
    required int videoBitRate,
    required int audioBitRate,
    required int attempt,
    required int pass,
  }) {
    final stats = 'pass-$attempt';
    return [
      '-y',
      '-hide_banner',
      '-nostdin',
      '-loglevel',
      'warning',
      '-nostats',
      '-stats_period',
      '0.25',
      '-progress',
      'pipe:1',
      '-abort_on',
      'empty_output',
      '-ss',
      _timestamp(start),
      '-i',
      File(video.path).absolute.path,
      '-t',
      _timestamp(interval),
      '-map',
      '0:V:0',
      '-vf',
      '${_fitAndPad(outputWidth, outputHeight)},fps=60',
      '-c:v',
      codec == VideoCodec.hevc ? 'libx265' : 'libx264',
      '-preset',
      'slow',
      '-b:v',
      '$videoBitRate',
      '-pix_fmt',
      'yuv420p',
      '-fps_mode',
      'cfr',
      if (codec == VideoCodec.hevc) ...[
        '-x265-params',
        'pass=$pass:stats=$stats',
      ] else ...[
        '-pass',
        '$pass',
        '-passlogfile',
        stats,
      ],
      if (pass == 2 && video.hasAudio) ...[
        '-map',
        '0:a:0',
        '-c:a',
        'aac',
        '-b:a',
        '$audioBitRate',
      ] else
        '-an',
      '-sn',
      '-dn',
      '-map_chapters',
      '-1',
      if (pass == 1) ...[
        '-f',
        'null',
        Platform.isWindows ? 'NUL' : '/dev/null',
      ] else ...[
        '-map_metadata',
        '-1',
        if (codec == VideoCodec.hevc) ...['-tag:v', 'hvc1'],
        '-movflags',
        '+faststart',
        '-f',
        'mp4',
        'candidate.mp4',
      ],
    ];
  }

  Future<void> _encodePass({
    required EncodeTask task,
    required List<String> arguments,
    required Directory work,
    required Duration interval,
    required int attempt,
    required int pass,
    required void Function(EncodeProgress progress)? onProgress,
  }) async {
    task._checkCancelled();
    onProgress?.call(EncodeProgress(attempt: attempt, pass: pass, fraction: 0));
    final process = await Process.start(
      _ffmpeg,
      arguments,
      workingDirectory: work.path,
    );
    task._process = process;
    if (task._cancelled) process.kill();
    final diagnostics = Queue<String>();
    var fraction = 0.0;
    var blockTime = 0;
    String? speed;

    try {
      final stderr = process.stderr
          .transform(_utf8.decoder)
          .transform(const LineSplitter());
      final stdout = process.stdout
          .transform(_utf8.decoder)
          .transform(const LineSplitter());
      await Future.wait([
        stderr.forEach((line) {
          if (diagnostics.length == 40) diagnostics.removeFirst();
          diagnostics.addLast(line);
        }),
        stdout.forEach((line) {
          if (line.startsWith('out_time_us=')) {
            blockTime =
                int.tryParse(line.substring('out_time_us='.length)) ?? 0;
          } else if (line.startsWith('speed=')) {
            final value = line.substring('speed='.length).trim();
            speed = value.isEmpty || value == 'N/A' ? null : value;
          } else if (line.startsWith('progress=') && !task._cancelled) {
            final processed = (blockTime / interval.inMicroseconds).clamp(
              0.0,
              1.0,
            );
            fraction = math.max(fraction, processed);
            onProgress?.call(
              EncodeProgress(
                attempt: attempt,
                pass: pass,
                fraction: fraction,
                speed: speed,
              ),
            );
          }
        }),
      ], eagerError: true);
      final exitCode = await process.exitCode;
      task._checkCancelled();
      if (exitCode != 0) {
        throw VideoEncodingFailure(exitCode, diagnostics.join('\n'));
      }
      onProgress?.call(
        EncodeProgress(attempt: attempt, pass: pass, fraction: 1, speed: speed),
      );
    } catch (_) {
      process.kill();
      await process.exitCode;
      rethrow;
    } finally {
      task._process = null;
    }
  }

  static File _publish(File candidate, File output) {
    // Reserve the destination exclusively so another export cannot replace it.
    output.createSync(exclusive: true);
    try {
      return candidate.renameSync(output.path);
    } on FileSystemException {
      try {
        output.deleteSync();
      } on FileSystemException {
        // Keep the original publish error.
      }
      rethrow;
    }
  }

  static int _reducedBitRate(
    int currentBitRate,
    int actualBytes,
    Duration interval,
    int audioBitRate,
  ) {
    final nonVideoBytes =
        (audioBitRate + _containerBitRate) * interval.inMicroseconds ~/ 8000000;
    final targetVideoBytes = _retryTargetBytes - nonVideoBytes;
    final actualVideoBytes = math.max(1, actualBytes - nonVideoBytes);
    final reduced = currentBitRate * targetVideoBytes ~/ actualVideoBytes;
    if (reduced < _minimumVideoBitRate) {
      throw VideoFailure.segmentTooLong;
    }
    return math.min(currentBitRate - 1, reduced);
  }

  static Duration? _parseDuration(Object? value) {
    final seconds = double.tryParse('$value');
    if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
    final microseconds = (seconds * Duration.microsecondsPerSecond).round();
    return microseconds > 0 ? Duration(microseconds: microseconds) : null;
  }

  static double? _parseFrameRate(Object? value) {
    if (value is! String) return null;
    final fraction = value.split('/');
    if (fraction.length != 2) return null;
    final numerator = int.tryParse(fraction.first);
    final denominator = int.tryParse(fraction.last);
    if (numerator == null ||
        numerator <= 0 ||
        denominator == null ||
        denominator <= 0) {
      return null;
    }
    return numerator / denominator;
  }

  static String _timestamp(Duration duration) {
    final seconds = duration.inSeconds;
    final remainder = duration.inMicroseconds % Duration.microsecondsPerSecond;
    return '$seconds.${remainder.toString().padLeft(6, '0')}';
  }

  static String _fitAndPad(int width, int height) =>
      "scale=w='max(2,trunc(min($width,$height*dar)/2)*2)':"
      "h='max(2,trunc(min($height,$width/dar)/2)*2)':flags=lanczos,"
      'setsar=1,pad=$width:$height:(ow-iw)/2:(oh-ih)/2:black';
}
