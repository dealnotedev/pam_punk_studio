import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../export/encoding_plan.dart';

final class VideoInfo {
  const VideoInfo({
    required this.path,
    required this.duration,
    required this.hasAudio,
    this.frameSize,
    this.averageFrameRate,
    this.sourceVideoBitRate,
  });

  final String path;
  final Duration duration;
  final bool hasAudio;
  final ({int width, int height})? frameSize;
  final double? averageFrameRate;
  final int? sourceVideoBitRate;
}

final class EncodeProgress {
  const EncodeProgress({
    required this.attempt,
    required this.pass,
    required this.fraction,
    this.passCount = 2,
    this.plan,
    this.speed,
  });

  final int attempt;
  final int pass;
  final double fraction;
  final int passCount;
  final ExportPlan? plan;
  final String? speed;

  /// Reserve part of the bar for retries and leave 100% for a published file.
  double get overallFraction {
    final lowerBound = 1 - math.pow(0.15, attempt - 1);
    final upperBound = 1 - math.pow(0.15, attempt);
    final passWeight = switch ((passCount, pass)) {
      (1, _) => fraction,
      (_, 1) => 0.45 * fraction,
      _ => 0.45 + 0.55 * fraction,
    };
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

abstract interface class EncodeTask {
  /// Completes after process exit and temporary workspace cleanup.
  Future<File> get result;

  void cancel();
}

final class _EncodeTask implements EncodeTask {
  @override
  late final Future<File> result;
  Process? _process;
  bool _cancelled = false;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _process?.kill();
  }

  void _checkCancelled() {
    if (_cancelled) throw const EncodeCancelled();
  }
}

typedef EncodeProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
});

final class VideoEngine {
  VideoEngine.withTools({
    required this._ffmpeg,
    required this._ffprobe,
    this._startEncodeProcess = Process.start,
  });

  static const maxAttempts = 4;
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
  final EncodeProcessStarter _startEncodeProcess;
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

  static ExportPlan? planExport(VideoInfo video, Duration duration) =>
      ExportPlan.forClip(
        duration: duration,
        frameSize: video.frameSize,
        frameRate: video.averageFrameRate,
        sourceBitRate: video.sourceVideoBitRate,
        hasAudio: video.hasAudio,
      );

  static Future<VideoEngine> discover() async {
    final extension = Platform.isWindows ? '.exe' : '';
    final distribution = File(Platform.resolvedExecutable).parent.uri
        .resolve('ffmpeg/');

    for (final directory in [distribution.resolve('bin/'), distribution]) {
      final ffmpeg = File.fromUri(directory.resolve('ffmpeg$extension'));
      final ffprobe = File.fromUri(directory.resolve('ffprobe$extension'));
      if (await ffmpeg.exists() && await ffprobe.exists()) {
        return VideoEngine.withTools(
          ffmpeg: ffmpeg.path,
          ffprobe: ffprobe.path,
        );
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
        'format=duration:stream=codec_type,duration,width,height,avg_frame_rate,'
            'r_frame_rate,sample_aspect_ratio,bit_rate:stream_side_data=rotation:'
            'stream_disposition=attached_pic,timed_thumbnails',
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
          disposition?['attached_pic'] != 1 &&
          disposition?['timed_thumbnails'] != 1;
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
    return VideoInfo(
      path: input.path,
      duration: duration,
      hasAudio: streams.any((stream) => stream['codec_type'] == 'audio'),
      frameSize: _displayFrameSize(primaryVideo),
      averageFrameRate:
          _parseRatio(primaryVideo['avg_frame_rate'], '/') ??
          _parseRatio(primaryVideo['r_frame_rate'], '/'),
      sourceVideoBitRate: _parseBitRate(primaryVideo['bit_rate']),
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
    required ExportPlan plan,
    void Function(EncodeProgress progress)? onProgress,
  }) {
    final task = _EncodeTask();
    task.result = _encode(
      task: task,
      video: video,
      start: start,
      end: end,
      output: File(outputPath).absolute,
      plan: plan,
      onProgress: onProgress,
    );
    return task;
  }

  Future<File> _encode({
    required _EncodeTask task,
    required VideoInfo video,
    required Duration start,
    required Duration end,
    required File output,
    required ExportPlan plan,
    required void Function(EncodeProgress progress)? onProgress,
  }) async {
    if (start.isNegative || end <= start || end > video.duration) {
      throw VideoFailure.invalidTrimRange;
    }
    final outputType = await FileSystemEntity.type(
      output.path,
      followLinks: false,
    );
    task._checkCancelled();
    if (outputType != FileSystemEntityType.notFound) {
      throw VideoFailure.outputAlreadyExists;
    }

    final interval = end - start;
    await output.parent.create(recursive: true);
    task._checkCancelled();
    final work = await output.parent.createTemp('.pam-punk-studio-encode-');
    final candidate = File.fromUri(work.uri.resolve('candidate.mp4'));

    try {
      var activePlan = plan;
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        final passCount = activePlan.crf == null ? 2 : 1;
        for (var pass = 1; pass <= passCount; pass++) {
          await _encodePass(
            task: task,
            arguments: _encodeArguments(
              video: video,
              start: start,
              interval: interval,
              plan: activePlan,
              attempt: attempt,
              pass: pass,
            ),
            work: work,
            interval: interval,
            attempt: attempt,
            pass: pass,
            passCount: passCount,
            plan: activePlan,
            onProgress: onProgress,
          );
        }

        task._checkCancelled();
        final actualBytes = await candidate.length();
        task._checkCancelled();
        if (actualBytes <= 0) throw VideoFailure.emptyOutput;
        if (actualBytes < ExportPlan.maxOutputBytes) {
          return _publish(candidate, output);
        }
        if (attempt < maxAttempts) {
          activePlan = activePlan.withVideoBitRate(
            activePlan.crf == null
                ? _reducedBitRate(
                    activePlan.videoBitRate,
                    actualBytes,
                    interval,
                    activePlan.audioBitRate,
                  )
                : activePlan.videoBitRate,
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
    required ExportPlan plan,
    required int attempt,
    required int pass,
  }) {
    final stats = 'pass-$attempt';
    final crf = plan.crf;
    final writesOutput = crf != null || pass == 2;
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
      '${_fitAndPad(plan.width, plan.height)},fps=${plan.frameRate}',
      '-c:v',
      'libx265',
      '-preset',
      'slow',
      if (crf != null) ...[
        '-crf',
        '$crf',
      ] else ...[
        '-b:v',
        '${plan.videoBitRate}',
        '-x265-params',
        'pass=$pass:stats=$stats',
      ],
      '-pix_fmt',
      'yuv420p',
      '-fps_mode',
      'cfr',
      if (writesOutput && video.hasAudio && plan.audioBitRate > 0) ...[
        '-map',
        '0:a:0',
        '-c:a',
        'aac',
        '-b:a',
        '${plan.audioBitRate}',
      ] else
        '-an',
      '-sn',
      '-dn',
      '-map_chapters',
      '-1',
      if (!writesOutput) ...[
        '-f',
        'null',
        Platform.isWindows ? 'NUL' : '/dev/null',
      ] else ...[
        '-map_metadata',
        '-1',
        '-tag:v',
        'hvc1',
        '-movflags',
        '+faststart',
        '-f',
        'mp4',
        'candidate.mp4',
      ],
    ];
  }

  Future<void> _encodePass({
    required _EncodeTask task,
    required List<String> arguments,
    required Directory work,
    required Duration interval,
    required int attempt,
    required int pass,
    required int passCount,
    required ExportPlan plan,
    required void Function(EncodeProgress progress)? onProgress,
  }) async {
    task._checkCancelled();
    String? speed;
    void report(double fraction) => onProgress?.call(
      EncodeProgress(
        attempt: attempt,
        pass: pass,
        fraction: fraction,
        passCount: passCount,
        plan: plan,
        speed: speed,
      ),
    );

    report(0);
    task._checkCancelled();
    final Process process;
    try {
      process = await _startEncodeProcess(
        _ffmpeg,
        arguments,
        workingDirectory: work.path,
      );
    } catch (_) {
      task._checkCancelled();
      rethrow;
    }
    task._process = process;
    if (task._cancelled) process.kill();
    final diagnostics = Queue<String>();
    var fraction = 0.0;
    var blockTime = 0;
    final int exitCode;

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
            report(fraction);
          }
        }),
      ], eagerError: true);
      exitCode = await process.exitCode;
    } catch (_) {
      if (!task._cancelled) process.kill();
      await process.exitCode;
      task._checkCancelled();
      rethrow;
    } finally {
      task._process = null;
    }
    task._checkCancelled();
    if (exitCode != 0) {
      throw VideoEncodingFailure(exitCode, diagnostics.join('\n'));
    }
    report(1);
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
        (audioBitRate + ExportPlan.containerBitRate) *
        interval.inMicroseconds ~/
        8000000;
    final targetVideoBytes = ExportPlan.retryTargetBytes - nonVideoBytes;
    final actualVideoBytes = math.max(1, actualBytes - nonVideoBytes);
    final reduced = math.min(
      currentBitRate - 1,
      currentBitRate * targetVideoBytes ~/ actualVideoBytes,
    );
    if (reduced < ExportPlan.minimumVideoBitRate) {
      throw VideoFailure.segmentTooLong;
    }
    return reduced;
  }

  static Duration? _parseDuration(Object? value) {
    final seconds = double.tryParse('$value');
    if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
    final microseconds = (seconds * Duration.microsecondsPerSecond).round();
    return microseconds > 0 ? Duration(microseconds: microseconds) : null;
  }

  static ({int width, int height})? _displayFrameSize(Map stream) {
    final width = stream['width'];
    final height = stream['height'];
    if (width is! int || width <= 0 || height is! int || height <= 0) {
      return null;
    }
    final sampleAspectRatio = _parseRatio(stream['sample_aspect_ratio'], ':');
    final displayWidth = math.max(
      1,
      (width * (sampleAspectRatio ?? 1)).round(),
    );
    final sideData = stream['side_data_list'];
    final quarterTurn =
        sideData is List &&
        sideData.whereType<Map>().any((item) {
          final rotation = item['rotation'];
          return rotation is num &&
              rotation.isFinite &&
              rotation.round().abs() % 180 == 90;
        });
    return quarterTurn
        ? (width: height, height: displayWidth)
        : (width: displayWidth, height: height);
  }

  static int? _parseBitRate(Object? value) {
    final bitRate = int.tryParse('$value');
    return bitRate != null && bitRate > 0 ? bitRate : null;
  }

  static double? _parseRatio(Object? value, String separator) {
    if (value is! String) return null;
    final fraction = value.split(separator);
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
