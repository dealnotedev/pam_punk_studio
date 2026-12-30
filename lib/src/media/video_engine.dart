import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../export/encoding_plan.dart';
import '../export/frame_interpolation.dart';
import 'export_workspace.dart';
import 'frame_grid.dart';
import 'timeline_thumbnails.dart';
import 'time_filters.dart';
import 'time_plan.dart';
import 'audio_mix.dart';
import 'video_effects.dart';
import 'video_overlay.dart';

typedef HighlightCover = ({File? image, VideoInfo? video});

final class VideoInfo {
  const VideoInfo({
    required this.path,
    required this.duration,
    required this.hasAudio,
    this.videoDelay = Duration.zero,
    this.frameSize,
    this.averageFrameRate,
    this.sourceVideoBitRate,
    this.videoCodec,
    this.pixelFormat,
    this.colorTransfer,
    this.colorPrimaries,
    this.colorSpace,
    this.colorRange,
    this.codedFrameSize,
    this.rotation = 0,
  });

  final String path;
  final Duration duration;
  final bool hasAudio;

  /// Time between the recording start and the first video presentation.
  final Duration videoDelay;

  /// The displayed frame size after rotation and pixel aspect correction.
  final ({int width, int height})? frameSize;
  final double? averageFrameRate;
  final int? sourceVideoBitRate;

  /// Source grid shared by time edits and the live decoder. Keep high-rate
  /// captures addressable even when the output has a lower frame rate.
  double get samplingFrameRate => previewFrameRate(averageFrameRate);

  /// One frame of [samplingFrameRate], rounded up to whole microseconds.
  /// Every time map of this recording steps source frames with it. It never
  /// depends on the export frame rate.
  Duration get sourceFrame => framePeriod(samplingFrameRate);

  /// The FFprobe codec name, such as `av1` or `h264`.
  final String? videoCodec;

  /// Tags of the selected video stream, as reported by FFprobe.
  final String? pixelFormat,
      colorTransfer,
      colorPrimaries,
      colorSpace,
      colorRange;

  /// The compositor draws SDR artwork. PQ and HLG need tone mapping.
  /// Wide-gamut SDR needs a gamut conversion even without an HDR transfer.
  /// Pixel depth alone says nothing about either requirement.
  bool get requiresColorConversion =>
      colorTransfer == 'smpte2084' ||
      colorTransfer == 'arib-std-b67' ||
      colorPrimaries == 'bt2020' ||
      colorPrimaries == 'smpte431' ||
      colorPrimaries == 'smpte432' ||
      colorSpace == 'bt2020nc' ||
      colorSpace == 'bt2020c';

  /// The stored frame size before rotation and pixel aspect correction.
  final ({int width, int height})? codedFrameSize;

  /// The display rotation in whole degrees, as applied by FFmpeg.
  final int rotation;

  /// Whether the GPU can scale frames without rotating or reshaping pixels.
  bool get allowsGpuScaling =>
      rotation == 0 && frameSize != null && codedFrameSize == frameSize;
}

/// Hardware decoders that FFmpeg can use before the CPU filters.
enum HardwareDecoder { cuda, d3d11va }

enum HardwareIssue {
  /// The NVIDIA driver is older than the NVENC API in the bundled FFmpeg.
  nvidiaDriverOutdated,
}

/// The export option set that a hardware encoder accepted in its test encode,
/// from the most to the least demanding.
enum EncoderFeatures {
  /// Every option. NVENC adds the lookahead level and the temporal filter.
  /// Quick Sync uses its low-power encoder, which is several times faster for
  /// slightly less detail.
  full,

  /// NVENC without the lookahead level and the temporal filter, which some
  /// chips lack. Quick Sync on its full-power encoder, for chips without a
  /// low-power HEVC encoder.
  reduced,

  /// NVENC also without B-frames and temporal AQ. Some NVIDIA chips, such as
  /// the GTX 1650 (TU117), lack these features.
  basic,
}

final class HardwareSupport {
  const HardwareSupport({
    this.encoder,
    this.decoder,
    this.issue,
    this.features = EncoderFeatures.full,
  });

  static const none = HardwareSupport();

  /// The first HEVC hardware encoder that completed a test encode.
  final HevcEncoder? encoder;

  /// The decoder that reads sources for every encoder.
  final HardwareDecoder? decoder;

  /// Explains why a hardware encoder that is likely present is unusable.
  final HardwareIssue? issue;

  /// The option set that [encoder] accepted.
  final EncoderFeatures features;
}

enum EncodeStage {
  preparing,
  detectingHardware,
  checkingStorage,
  preparingLayers,
  encoding,
  finalizing,
}

final class EncodeProgress {
  const EncodeProgress({
    required this.attempt,
    required this.pass,
    required this.fraction,
    this.passCount = 2,
    this.reusedFirstPass = false,
    this.plan,
    this.speed,
  });

  /// A fast first pass takes about a quarter of a two-pass attempt.
  static const firstPassShare = 0.25;

  final int attempt;
  final int pass;
  final double fraction;
  final int passCount;
  final bool reusedFirstPass;
  final ExportPlan? plan;
  final String? speed;

  double get _passWeight => switch ((passCount, pass)) {
    (1, _) => fraction,
    (_, 1) => firstPassShare * fraction,
    _ => firstPassShare + (1 - firstPassShare) * fraction,
  };

  /// A retry using saved statistics has only the output pass left to run.
  double get attemptFraction =>
      (reusedFirstPass ? fraction : _passWeight).clamp(0.0, 1.0);

  /// Reserve part of the bar for retries and leave 100% for a published file.
  double get overallFraction {
    final passWeight = _passWeight;
    // Audio has one pass, and each TikTok attempt starts a new progress bar.
    if (plan?.isAudioOnly == true || plan?.isTikTok == true) {
      return passWeight.clamp(0.0, 0.99);
    }
    // Hardware attempts are short and more often need a size correction.
    final retryShare = plan?.encoder.isHardware ?? false ? 0.4 : 0.15;
    final lowerBound = 1 - math.pow(retryShare, attempt - 1);
    final upperBound = 1 - math.pow(retryShare, attempt);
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
  audioTrackMissing,
  durationUnknown,
  invalidTrimRange,
  unsupportedColorComposition,
  outputAlreadyExists,
  segmentTooLong,
  emptyOutput,
  fileSizeLimit,
}

final class VideoProbeFailure implements Exception {
  const VideoProbeFailure(this.diagnostics);

  final String diagnostics;
}

/// Failures shared by every frame path, including the software encoder.
enum ExportIssue {
  diskFull,
  access,
  input,
  rife,
  graph;

  static ExportIssue? _classify(String diagnostic) {
    final line = diagnostic.toLowerCase();
    if (line.contains('no space left on device') ||
        line.contains('disk full') ||
        line.contains('disk quota exceeded') ||
        line.contains('not enough space on the disk')) {
      return diskFull;
    }
    // An unavailable model or an older FFmpeg without preset support
    // cannot be fixed by switching HEVC encoders.
    if (line.contains('pam_rife_error') ||
        line.contains('pamrife') &&
            (line.contains('no such filter') ||
                line.contains('error applying option'))) {
      return rife;
    }
    // Missing device filters and driver libraries belong to the hardware
    // path. A missing project filter affects the software graph as well.
    if (line.contains('_cuda') ||
        line.contains('nvcuda.dll') ||
        line.contains('nvencodeapi') ||
        line.contains('d3d11va')) {
      return null;
    }
    if (line.contains('permission denied') ||
        line.contains('access is denied') ||
        line.contains('access denied') ||
        line.contains('read-only file system') ||
        line.contains('input/output error') &&
            (line.contains('writing') ||
                line.contains('muxer') ||
                line.contains('while filtering') ||
                line.contains('pamloop'))) {
      return access;
    }
    if (line.contains('no such filter') ||
        line.contains('error parsing filter') ||
        line.contains('error parsing a filter') ||
        line.contains('matches no streams') ||
        line.contains(
          'cannot find a matching stream for unlabeled input pad',
        ) ||
        line.contains('malformed effects.bin') ||
        line.contains('cannot read effects.bin') ||
        line.contains('pamfx requires frame timestamps')) {
      return graph;
    }
    if (line.contains('no such file or directory') ||
        line.contains('error opening input') &&
            line.contains('invalid data found') ||
        line.contains('moov atom not found')) {
      return input;
    }
    return null;
  }
}

final class VideoEncodingFailure implements Exception {
  const VideoEncodingFailure(this.exitCode, this.diagnostics, {this.issue});

  final int exitCode;
  final String diagnostics;
  final ExportIssue? issue;
}

final class ExportSpaceFailure implements Exception {
  const ExportSpaceFailure(this.requiredBytes, this.availableBytes);

  final int requiredBytes, availableBytes;
}

abstract interface class EncodeTask {
  /// Completes after process exit and temporary workspace cleanup.
  Future<File> get result;

  void cancel();
}

final class _EncodeTask implements EncodeTask {
  @override
  late final Future<File> result;
  final _cancelSignal = Completer<void>();
  Process? _process;
  bool _cancelled = false;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cancelSignal.complete();
    _process?.kill();
  }

  /// Waits for [future] unless the task is cancelled first.
  Future<T> _unlessCancelled<T extends Object>(Future<T> future) async {
    final result = await Future.any<T?>([
      future,
      _cancelSignal.future.then((_) => null),
    ]);
    _checkCancelled();
    return result!;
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

/// How an encode reads and scales source frames.
enum _FramePath {
  /// NVIDIA decoding, scaling, and encoding without copying frames to the CPU.
  gpu,

  /// Hardware decoding followed by the CPU filters.
  hardwareDecode,

  /// CPU decoding and filters.
  software,
}

final class _EncodeJob {
  const _EncodeJob({
    required this.task,
    required this.video,
    required this.start,
    required this.interval,
    required this.work,
    required this.overlayArguments,
    required this.sound,
    required this.hardware,
    required this.onProgress,
  });

  final _EncodeTask task;
  final VideoInfo video;
  final Duration start;
  final Duration interval;
  final Directory work;
  final List<String> overlayArguments;
  final AudioInputs? sound;
  final HardwareSupport hardware;
  final void Function(EncodeProgress progress)? onProgress;

  File get candidate =>
      File.fromUri(work.uri.resolve(VideoEngine._candidateName));
}

final class VideoEngine {
  /// [hardware] replaces detection, for example in tests.
  VideoEngine.withTools({
    required this._ffmpeg,
    required this._ffprobe,
    this._startEncodeProcess = Process.start,
    this._availableBytes = ExportWorkspace.availableBytes,
    this._workspaceRoot,
    HardwareSupport? hardware,
    this._probeTimeout = const Duration(seconds: 10),
  }) : _hardware = hardware == null ? null : Future.value(hardware),
       _decoder = hardware == null ? null : Future.value(hardware.decoder);

  static const maxAttempts = 4;
  static const _utf8 = Utf8Codec(allowMalformed: true);
  static const _coverPosition = Duration(seconds: 20);
  static const _shortCoverOffset = Duration(milliseconds: 100);
  static const _frameTimeout = Duration(seconds: 30);
  static const _probeLevel = (name: '3', idc: 90);
  static const _candidateName = '../${ExportWorkspace.candidateName}';
  static const _statsName = 'x265-pass.log';
  // Only the higher TikTok ceilings need Level 5.1 High tier.
  static const _x265MainTier = 'high-tier=0';
  static const _probeRates = (
    targetBitRate: 2000000,
    maxBitRate: 4000000,
    bufferBits: 4000000,
  );
  // The JPEG uses square pixels. Size it by the displayed aspect ratio
  // even when the source contains non-square pixels.
  static const _coverFilter =
      "scale=w='max(1,round(min(3840,min(ih,480)*dar)))':"
      "h='max(1,round(min(min(ih,480),3840/dar)))':flags=lanczos,setsar=1";
  static final _displayMatrixRow = RegExp(
    r'^[0-9a-fA-F]{8}:[ \t]+(-?\d+)[ \t]+(-?\d+)',
    multiLine: true,
  );

  final String _ffmpeg;
  String get ffmpegPath => _ffmpeg;
  final String _ffprobe;
  final EncodeProcessStarter _startEncodeProcess;
  final int? Function(Directory) _availableBytes;
  final Directory? _workspaceRoot;
  final Duration _probeTimeout;
  Future<HardwareSupport>? _hardware;
  Future<HardwareDecoder?>? _decoder;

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

  static ExportPlan? planExport(
    VideoInfo video,
    Duration duration, {
    DiscordUploadLimit discordUploadLimit = DiscordUploadLimit.defaultLimit,
    HevcEncoder encoder = HevcEncoder.x265,
    VideoCrop? crop,
    bool addedSound = false,
    bool sourceMuted = false,
  }) => ExportPlan.forClip(
    discordUploadLimit: discordUploadLimit,
    crop: crop,
    duration: duration,
    frameSize: video.frameSize,
    frameRate: video.averageFrameRate,
    sourceBitRate: video.sourceVideoBitRate,
    hasAudio: (video.hasAudio && !sourceMuted) || addedSound,
    encoder: encoder,
  );

  static ExportPlan? planPhoneExport(
    VideoInfo video,
    Duration duration, {
    HevcEncoder encoder = HevcEncoder.x265,
    VideoCrop? crop,
    bool addedSound = false,
    bool sourceMuted = false,
  }) => ExportPlan.forPhone(
    crop: crop,
    duration: duration,
    frameSize: video.frameSize,
    frameRate: video.averageFrameRate,
    sourceBitRate: video.sourceVideoBitRate,
    hasAudio: (video.hasAudio && !sourceMuted) || addedSound,
    encoder: encoder,
  );

  static ExportPlan? planTikTokExport({
    required VideoInfo video,
    required Duration duration,
    HevcEncoder encoder = HevcEncoder.x265,
    VideoCrop? crop,
    bool addedSound = false,
    bool sourceMuted = false,
  }) => ExportPlan.forTikTok(
    crop: crop,
    duration: duration,
    frameSize: video.frameSize,
    frameRate: video.averageFrameRate,
    hasAudio: (video.hasAudio && !sourceMuted) || addedSound,
    encoder: encoder,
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
          workspaceRoot: ExportWorkspace.defaultRoot,
        );
      }
    }

    throw VideoFailure.toolsMissing;
  }

  /// Detects hardware decoding and HEVC encoding once per engine. Each
  /// encoder must complete a short test encode with the export options.
  Future<HardwareSupport> get hardware => _hardware ??= _detectHardware()
      .catchError((Object _) => HardwareSupport.none);

  /// Detects only the hardware decoder, which x265 exports also use.
  Future<HardwareDecoder?> get _hardwareDecoder =>
      _decoder ??= _detectDecoder().catchError((Object _) => null);

  Future<HardwareSupport> _detectHardware() async {
    final decoder = await _hardwareDecoder;
    HardwareIssue? issue;
    for (final encoder in const [
      HevcEncoder.nvenc,
      HevcEncoder.qsv,
      HevcEncoder.amf,
    ]) {
      for (final features in _featureLevels(encoder)) {
        final result = await _probeEncoder(encoder, features);
        if (result.exitCode == 0) {
          return HardwareSupport(
            encoder: encoder,
            decoder: decoder,
            features: features,
          );
        }
        if (encoder == HevcEncoder.nvenc &&
            (result.stderr.contains('minimum required Nvidia driver') ||
                result.stderr.contains('required nvenc API version'))) {
          // Fewer options cannot help with an outdated driver.
          issue = HardwareIssue.nvidiaDriverOutdated;
          break;
        }
      }
    }
    return HardwareSupport(decoder: decoder, issue: issue);
  }

  /// The option sets to test for [encoder], in order of preference.
  static List<EncoderFeatures> _featureLevels(HevcEncoder encoder) =>
      switch (encoder) {
        HevcEncoder.nvenc => EncoderFeatures.values,
        HevcEncoder.qsv => const [
          EncoderFeatures.full,
          EncoderFeatures.reduced,
        ],
        HevcEncoder.amf || HevcEncoder.x265 => const [EncoderFeatures.full],
      };

  /// Encodes a few test frames with the export options of [encoder].
  Future<({int exitCode, Uint8List stdout, String stderr})> _probeEncoder(
    HevcEncoder encoder,
    EncoderFeatures features,
  ) => _runTool([
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=size=640x360:rate=30',
    '-frames:v',
    '15',
    ..._hardwareVideoArguments(
      encoder,
      _probeRates,
      level: _probeLevel,
      features: features,
    ),
    '-pix_fmt',
    'nv12',
    '-f',
    'null',
    '-',
  ]);

  Future<HardwareDecoder?> _detectDecoder() async {
    for (final decoder in HardwareDecoder.values) {
      final result = await _runTool([
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-init_hw_device',
        '${decoder.name}=probe',
        '-f',
        'lavfi',
        '-i',
        'nullsrc=size=64x64:duration=0.1',
        '-frames:v',
        '1',
        '-f',
        'null',
        '-',
      ]);
      if (result.exitCode == 0) return decoder;
    }
    return null;
  }

  /// Runs FFmpeg and kills it if a driver stops responding. The default
  /// timeout suits probes.
  Future<({int exitCode, Uint8List stdout, String stderr})> _runTool(
    List<String> arguments, {
    Duration? timeout,
    ThumbnailCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) {
      return (exitCode: -1, stdout: Uint8List(0), stderr: '');
    }

    final Process process;
    try {
      process = await _startEncodeProcess(_ffmpeg, arguments);
    } on ProcessException catch (error) {
      return (exitCode: -1, stdout: Uint8List(0), stderr: error.message);
    }
    final stdout = BytesBuilder(copy: false);
    final stderr = StringBuffer();
    final output = process.stdout.listen(stdout.add);
    final errors = process.stderr.transform(_utf8.decoder).listen(stderr.write);
    final exit = process.exitCode;
    var finished = false;
    try {
      final completed = (
        exit,
        output.asFuture<void>(),
        errors.asFuture<void>(),
      ).wait;
      final result =
          await (cancellation == null
                  ? completed
                  : Future.any([
                      completed,
                      cancellation.whenCancelled.then((_) => null),
                    ]))
              .timeout(timeout ?? _probeTimeout);
      if (result != null && cancellation?.isCancelled != true) {
        final (exitCode, _, _) = result;
        finished = true;
        return (
          exitCode: exitCode,
          stdout: stdout.takeBytes(),
          stderr: stderr.toString(),
        );
      }
    } on TimeoutException {
      // Fall through to process cleanup.
    } finally {
      if (!finished) {
        final killed = process.kill(ProcessSignal.sigkill);
        output.cancel().ignore();
        errors.cancel().ignore();
        // A cancelled thumbnail must release the source before it is recycled.
        if (cancellation != null && (cancellation.isCancelled || killed)) {
          await exit;
        }
      }
    }
    return (exitCode: -1, stdout: Uint8List(0), stderr: stderr.toString());
  }

  Future<VideoInfo> probe(String path) async {
    final input = File(path).absolute;
    final result = await Process.run(
      _ffprobe,
      [
        '-v',
        'error',
        '-show_entries',
        'format=duration,start_time:stream=codec_type,codec_name,duration,start_time,width,height,'
            'avg_frame_rate,r_frame_rate,sample_aspect_ratio,bit_rate,'
            'pix_fmt,color_transfer,color_primaries,color_space,color_range:'
            'stream_side_data=displaymatrix,rotation:'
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
    final delay = _videoDelay(
      primaryVideo['start_time'],
      format?['start_time'],
    );
    // A stream duration excludes its leading gap. The container duration
    // already measures from the recording origin.
    final videoLength = _parseDuration(primaryVideo['duration']);
    final duration = videoLength == null
        ? _parseDuration(format?['duration'])
        : delay + videoLength;
    if (duration == null) {
      throw VideoFailure.durationUnknown;
    }
    final codec = primaryVideo['codec_name'];
    final width = primaryVideo['width'];
    final height = primaryVideo['height'];
    final rotation = _rotation(primaryVideo);
    return VideoInfo(
      path: input.path,
      duration: duration,
      hasAudio: streams.any((stream) => stream['codec_type'] == 'audio'),
      videoDelay: delay,
      frameSize: _displayFrameSize(primaryVideo, rotation),
      averageFrameRate:
          _parseRatio(primaryVideo['avg_frame_rate'], '/') ??
          _parseRatio(primaryVideo['r_frame_rate'], '/'),
      sourceVideoBitRate: _parseBitRate(primaryVideo['bit_rate']),
      videoCodec: codec is String && codec.isNotEmpty ? codec : null,
      pixelFormat: primaryVideo['pix_fmt'] as String?,
      colorTransfer: primaryVideo['color_transfer'] as String?,
      colorPrimaries: primaryVideo['color_primaries'] as String?,
      colorSpace: primaryVideo['color_space'] as String?,
      colorRange: primaryVideo['color_range'] as String?,
      codedFrameSize: width is int && width > 0 && height is int && height > 0
          ? (width: width, height: height)
          : null,
      rotation: rotation,
    );
  }

  Future<Uint8List?> thumbnail(
    String path, {
    Duration position = Duration.zero,
    String? codec,
    ThumbnailCancellation? cancellation,
  }) => _readJpeg(
    File(path).absolute.path,
    position: position,
    // Keep the displayed aspect ratio without baking bars into narrow tiles.
    filter:
        'scale=160:160:force_original_aspect_ratio=decrease:'
        'reset_sar=1:flags=lanczos',
    codec: codec,
    cancellation: cancellation,
  );

  /// Reads one source still for the entire encoding attempt, including both
  /// passes. [frameOffset] is a random fraction chosen once per export.
  /// [attempt] counts from one across hardware and software retries.
  Future<Uint8List?> encodingFrame({
    required VideoInfo video,
    required Duration start,
    required Duration end,
    required ExportPlan plan,
    required double frameOffset,
    required int attempt,
    required ThumbnailCancellation cancellation,
  }) async {
    final first = start < video.videoDelay ? video.videoDelay : start;
    if (first >= end || end > video.duration || cancellation.isCancelled) {
      return null;
    }

    final frameUs = Duration.microsecondsPerSecond / video.samplingFrameRate;
    final frames = math.max(
      1,
      ((end - first).inMicroseconds / frameUs).round(),
    );
    // Space retries apart. A stride coprime to the frame count visits all
    // available frames before reusing one, even in a very short trim.
    var stride = math.max(1, (frames * .4).round());
    while (stride.gcd(frames) != 1) {
      stride--;
    }
    final initial = (frames * frameOffset).floor();
    final frame = (initial + (attempt - 1) * stride) % frames;
    final position = first + Duration(microseconds: (frame * frameUs).floor());

    final portrait = plan.height > plan.width;
    final width = math.min(plan.width, portrait ? 540 : 960);
    final height = math.min(plan.height, portrait ? 960 : 540);
    return _readJpeg(
      File(video.path).absolute.path,
      position: position,
      filter: [
        if (plan.crop case final crop?) _cropFilter(crop, video),
        'scale=$width:$height:force_original_aspect_ratio=decrease:'
            'reset_sar=1:flags=bilinear',
      ].join(','),
      codec: video.videoCodec,
      cancellation: cancellation,
    );
  }

  /// Ordinary recordings need no probe on a cache hit. Export rows also show
  /// metadata, so reuse the same probe when generating their thumbnail.
  Future<HighlightCover?> highlightCover(
    String path, {
    required bool includeMetadata,
    Directory? cacheDirectory,
  }) async {
    File? image;
    VideoInfo? video;
    try {
      final source = File(path).absolute;
      final stat = await source.stat();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) return null;

      final cached = _highlightCoverFile(
        source,
        sizeBytes: stat.size,
        modifiedAtUs: stat.modified.microsecondsSinceEpoch,
        createdAtUs: stat.changed.microsecondsSinceEpoch,
        cacheDirectory: cacheDirectory,
      );
      if (await _hasCover(cached)) image = cached;
      if (image == null || includeMetadata) {
        video = await probe(source.path);
        image ??= await _createCover(source, cached, video);
      }
    } catch (error) {
      if (error is FileSystemException ||
          error is ProcessException ||
          error is VideoFailure ||
          error is VideoProbeFailure ||
          error is StateError ||
          error is FormatException) {
        // A cached image and metadata can each be useful on their own.
        return (image: image, video: video);
      }
      rethrow;
    }
    return (image: image, video: video);
  }

  /// Looks up an existing cover using saved metadata from the source file.
  static Future<File?> cachedHighlightCover(
    String path, {
    required int sizeBytes,
    required int modifiedAtUs,
    required int createdAtUs,
    Directory? cacheDirectory,
  }) async {
    try {
      final cached = _highlightCoverFile(
        File(path).absolute,
        sizeBytes: sizeBytes,
        modifiedAtUs: modifiedAtUs,
        createdAtUs: createdAtUs,
        cacheDirectory: cacheDirectory,
      );
      return await _hasCover(cached) ? cached : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static File _highlightCoverFile(
    File source, {
    required int sizeBytes,
    required int modifiedAtUs,
    required int createdAtUs,
    required Directory? cacheDirectory,
  }) {
    final id = sha256.convert(
      utf8.encode(
        jsonEncode([
          'cover-v1',
          source.uri.normalizePath().toString(),
          sizeBytes,
          modifiedAtUs,
          createdAtUs,
        ]),
      ),
    );
    final directory = (cacheDirectory ?? highlightCacheDirectory).absolute;
    return File.fromUri(directory.uri.resolve('$id.jpg'));
  }

  Future<File?> _createCover(File source, File cached, VideoInfo video) async {
    final directory = cached.parent;
    await directory.create(recursive: true);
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
        codec: video.videoCodec,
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
    String? codec,
    ThumbnailCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) return null;

    // The software AV1 decoder in the bundled FFmpeg is slow at 4K and
    // rejects some NVIDIA recordings, so read AV1 on the GPU when possible.
    final preferHardware = codec == 'av1';
    if (!preferHardware) {
      final frame = await _extractJpeg(
        path,
        position,
        filter,
        cancellation: cancellation,
      );
      if (frame != null) return frame;
    }
    if (cancellation?.isCancelled == true) return null;

    final decoder = cancellation == null
        ? await _hardwareDecoder
        : await Future.any([
            _hardwareDecoder,
            cancellation.whenCancelled.then((_) => null),
          ]);
    if (cancellation?.isCancelled == true) return null;

    if (decoder != null) {
      final frame = await _extractJpeg(
        path,
        position,
        filter,
        decoder: decoder,
        cancellation: cancellation,
      );
      if (frame != null) return frame;
    }
    return preferHardware
        ? _extractJpeg(path, position, filter, cancellation: cancellation)
        : null;
  }

  Future<Uint8List?> _extractJpeg(
    String path,
    Duration position,
    String filter, {
    HardwareDecoder? decoder,
    ThumbnailCancellation? cancellation,
  }) async {
    final result = await _runTool(
      [
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        if (decoder != null) ...['-hwaccel', decoder.name],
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
      timeout: _frameTimeout,
      cancellation: cancellation,
    );
    if (result.exitCode != 0 ||
        result.stdout.isEmpty ||
        cancellation?.isCancelled == true) {
      return null;
    }
    return result.stdout;
  }

  EncodeTask encode({
    required VideoInfo video,
    required Duration start,
    required Duration end,
    required String outputPath,
    required ExportPlan plan,
    List<VideoOverlay> overlays = const [],
    TimePlan? timing,
    FrameInterpolation interpolation = FrameInterpolation.repeat,
    VideoEffects? effects,
    AudioMix? audio,
    void Function(EncodeStage stage)? onStage,
    void Function(EncodeProgress progress)? onProgress,
  }) {
    final task = _EncodeTask();
    task.result = _encode(
      task: task,
      video: video,
      start: start,
      end: end,
      output: File(outputPath).absolute,
      overlays: plan.isAudioOnly ? const [] : List.unmodifiable(overlays),
      timing: timing,
      interpolation: interpolation,
      effects: plan.isAudioOnly ? null : effects,
      audio: audio,
      plan: plan,
      onStage: onStage,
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
    required List<VideoOverlay> overlays,
    required TimePlan? timing,
    required FrameInterpolation interpolation,
    required VideoEffects? effects,
    required AudioMix? audio,
    required ExportPlan plan,
    required void Function(EncodeStage stage)? onStage,
    required void Function(EncodeProgress progress)? onProgress,
  }) async {
    if (start.isNegative || end <= start || end > video.duration) {
      throw VideoFailure.invalidTrimRange;
    }
    final first = timing == null ? start : Duration.zero;
    final last = timing?.duration ?? end;
    if (!plan.isAudioOnly && video.requiresColorConversion) {
      final interpolate =
          interpolation != FrameInterpolation.repeat &&
          timing != null &&
          timing.canInterpolate(
            sourceFps: video.samplingFrameRate,
            outputFps: plan.frameRate,
          );
      if (interpolate ||
          overlays.isNotEmpty ||
          effects?.overlaps(first, last) == true) {
        throw VideoFailure.unsupportedColorComposition;
      }
    }
    final outputType = await FileSystemEntity.type(
      output.path,
      followLinks: false,
    );
    task._checkCancelled();
    if (outputType != FileSystemEntityType.notFound) {
      throw VideoFailure.outputAlreadyExists;
    }

    void stage(EncodeStage stage) {
      task._checkCancelled();
      onStage?.call(stage);
      task._checkCancelled();
    }

    var hardware = HardwareSupport.none;
    if (!plan.isAudioOnly) {
      // Software encoding only needs the decoder.
      stage(EncodeStage.detectingHardware);
      hardware = await task._unlessCancelled(
        plan.encoder.isHardware
            ? this.hardware
            : _hardwareDecoder.then(
                (decoder) => HardwareSupport(decoder: decoder),
              ),
      );
    }
    stage(EncodeStage.checkingStorage);
    await output.parent.create(recursive: true);
    task._checkCancelled();
    final workspace = await ExportWorkspace.open(
      output.parent,
      preferred: _workspaceRoot,
    );
    final work = workspace.work;
    try {
      task._checkCancelled();
      final clock = timing == null
          ? null
          : TimeFilters(timing, interpolation: interpolation);
      final videoClock = plan.isAudioOnly ? null : clock;
      final sourceFps = videoClock == null ? null : video.samplingFrameRate;
      final timedVideo = videoClock?.prepareVideo(
        plan.frameRateArgument,
        plan.frameRate,
        sourceFps: sourceFps,
        pixels: plan.width * plan.height,
      );
      // A short clip can use only a fraction of a large upload allowance.
      // Allow a second of buffering at the Main tier peak on local exports.
      int bytesAt(int rate) =>
          (rate * (last - first).inMicroseconds / 8000000).ceil();
      final videoBytes = plan.isTikTok
          ? bytesAt(plan.videoBitRate)
          : math.min(
              bytesAt(plan.videoBitRate),
              bytesAt(ExportPlan.maximumVideoBitRate) +
                  ExportPlan.maximumVideoBitRate ~/ 8,
            );
      final candidateBytes = plan.isAudioOnly
          // Allow for the header and final MP3 frame, with no upload limit.
          ? bytesAt(plan.audioBitRate) + 4096
          : math.min(
              plan.sizeLimitBytes,
              videoBytes +
                  bytesAt(plan.audioBitRate + ExportPlan.containerBitRate),
            );
      void checkSpace() {
        final available = _availableBytes(work);
        final required = candidateBytes + (timedVideo?.scratchBytes ?? 0);
        if (available != null && available < required) {
          throw ExportSpaceFailure(required, available);
        }
      }

      checkSpace();
      if (overlays.isNotEmpty ||
          effects != null ||
          timing != null ||
          audio != null) {
        stage(EncodeStage.preparingLayers);
      }
      final filtered =
          await effects?.prepare(
            work: work,
            start: first,
            end: last,
            frameRate: plan.frameRate,
            checkCancelled: task._checkCancelled,
          ) ??
          false;
      final mix = audio ?? AudioMix(const []);
      final original =
          video.hasAudio &&
          !mix.sourceMuted &&
          (!plan.isAudioOnly || timing?.hasOriginalAudio != false);
      // With only sound layers, the mixed PCM is the first and only input.
      final readSource = !plan.isAudioOnly || original;
      final sound = await mix.prepare(
        timedSource: original ? clock?.audio : null,
        padOriginal: plan.isAudioOnly,
        work: work,
        start: first,
        end: last,
        original: original,
        input: readSource ? 1 + overlays.length : 0,
        checkCancelled: task._checkCancelled,
      );
      final job = _EncodeJob(
        sound: sound,
        task: task,
        video: video,
        start: start,
        interval: last - first,
        work: work,
        hardware: hardware,
        onProgress: onProgress,
        overlayArguments: overlays.isEmpty && !filtered && timedVideo == null
            ? const []
            : await VideoOverlay.prepare(
                layers: overlays,
                additionalInputs: sound?.inputs ?? const [],
                work: work,
                baseFilter:
                    _videoFilter(
                      plan,
                      video,
                      gpu: false,
                      compositionFps: sourceFps ?? plan.frameRate,
                    ) +
                    (timedVideo == null ? '' : ',${timedVideo.graph}') +
                    (filtered ? ',format=rgb0,pamfx' : ''),
                rate: plan.frameRateArgument,
                frameRate: plan.frameRate,
                checkCancelled: task._checkCancelled,
              ),
      );
      task._checkCancelled();
      // Prepared PNGs, effect data and PCM streams are now on this volume.
      if (job.overlayArguments.isNotEmpty || sound?.inputs.isNotEmpty == true) {
        checkSpace();
      }
      final candidate = plan.isAudioOnly
          ? await _encodeAudio(job, plan, readSource: readSource)
          : await _encodeVideo(job, plan);
      stage(EncodeStage.finalizing);
      // Cleanup can take time for animated stickers. Keep cancellation
      // available until the final rename, then finish synchronously.
      await workspace.clearScratch();
      task._checkCancelled();
      try {
        return ExportWorkspace.publish(candidate, output);
      } on PathExistsException {
        throw VideoFailure.outputAlreadyExists;
      }
    } finally {
      if (!workspace.cleanupAttempted) await workspace.clearScratch();
      workspace.close();
    }
  }

  Future<File> _encodeAudio(
    _EncodeJob job,
    ExportPlan plan, {
    required bool readSource,
  }) async {
    final sound = job.sound;
    if (sound == null) throw VideoFailure.audioTrackMissing;
    final format = plan.audioFormat!;
    await _encodePass(
      task: job.task,
      arguments: [
        ..._encodeOptions,
        if (readSource) ..._sourceInput(job.video, job.start),
        ...sound.inputs,
        '-t',
        _timestamp(job.interval),
        ...sound.mapping,
        '-vn',
        '-sn',
        '-dn',
        '-map_metadata',
        '-1',
        '-map_chapters',
        '-1',
        '-ar',
        '48000',
        '-ac',
        '2',
        '-c:a',
        ...switch (format) {
          AudioFormat.mp3 => ['libmp3lame', '-b:a', '${plan.audioBitRate}'],
          AudioFormat.wav => const ['pcm_s16le', '-rf64', 'auto'],
        },
        '-f',
        format.name,
        _candidateName,
      ],
      work: job.work,
      interval: job.interval,
      attempt: 1,
      pass: 1,
      passCount: 1,
      reusedFirstPass: false,
      plan: plan,
      onProgress: job.onProgress,
    );
    job.task._checkCancelled();
    if (await job.candidate.length() <= 0) throw VideoFailure.emptyOutput;
    return job.candidate;
  }

  Future<File> _encodeVideo(_EncodeJob job, ExportPlan plan) async {
    final detected = job.hardware.encoder;
    if (plan.encoder.isHardware && plan.encoder != detected) {
      // The plan can predate detection. Use the detected encoder or CPU.
      plan = plan.withEncoder(detected ?? HevcEncoder.x265);
    }
    if (plan.encoder.isHardware) {
      // A driver, memory, or session failure must not block the export.
      // Software encoding is slower but needs no hardware.
      try {
        return await _encodeWithRetries(job, plan);
      } on VideoEncodingFailure catch (failure) {
        job.task._checkCancelled();
        if (failure.issue != null) rethrow;
      } on VideoFailure catch (failure) {
        // Size failures mean the GPU rate control missed the budget.
        // Try the profile's software rate control instead.
        if (failure != VideoFailure.fileSizeLimit &&
            failure != VideoFailure.segmentTooLong &&
            failure != VideoFailure.emptyOutput) {
          rethrow;
        }
        job.task._checkCancelled();
      }
      plan = plan.withEncoder(HevcEncoder.x265);
    }
    return _encodeWithRetries(job, plan);
  }

  Future<File> _encodeWithRetries(_EncodeJob job, ExportPlan plan) async {
    final task = job.task;
    final paths = _framePaths(plan, job.video, job.hardware);
    if (job.overlayArguments.isNotEmpty) paths.remove(_FramePath.gpu);
    var pathIndex = 0;
    var activePlan = plan;
    var firstPassReady = false;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      while (true) {
        try {
          await _runAttempt(
            job,
            activePlan,
            attempt: attempt,
            path: paths[pathIndex],
            reuseFirstPass: firstPassReady,
          );
          break;
        } on VideoEncodingFailure catch (failure) {
          // Try a frame path with fewer hardware dependencies.
          task._checkCancelled();
          if (failure.issue != null || pathIndex == paths.length - 1) rethrow;
          pathIndex++;
          firstPassReady = false;
        }
      }
      task._checkCancelled();
      final actualBytes = await job.candidate.length();
      task._checkCancelled();
      if (actualBytes <= 0) throw VideoFailure.emptyOutput;
      if (activePlan.fitsSize(actualBytes)) {
        return job.candidate;
      }
      if (attempt < maxAttempts) {
        // Reuse statistics when retrying a two-pass encode at a lower rate.
        firstPassReady =
            !activePlan.encoder.isHardware && activePlan.crf == null;
        activePlan =
            activePlan.retryForSize(actualBytes, job.interval) ??
            (throw VideoFailure.segmentTooLong);
      }
    }
    throw VideoFailure.fileSizeLimit;
  }

  Future<void> _runAttempt(
    _EncodeJob job,
    ExportPlan plan, {
    required int attempt,
    required _FramePath path,
    required bool reuseFirstPass,
  }) async {
    final singlePass = plan.encoder.isHardware || plan.crf != null;
    final passes = singlePass
        ? const [0]
        : reuseFirstPass
        ? const [2]
        : const [1, 2];
    for (final pass in passes) {
      await _encodePass(
        task: job.task,
        arguments: _encodeArguments(
          video: job.video,
          start: job.start,
          interval: job.interval,
          plan: plan,
          path: path,
          hardware: job.hardware,
          overlayArguments: job.overlayArguments,
          sound: job.sound,
          pass: pass,
        ),
        work: job.work,
        interval: job.interval,
        attempt: attempt,
        pass: singlePass ? 1 : pass,
        passCount: singlePass ? 1 : 2,
        reusedFirstPass: reuseFirstPass,
        plan: plan,
        onProgress: job.onProgress,
      );
    }
  }

  static List<_FramePath> _framePaths(
    ExportPlan plan,
    VideoInfo video,
    HardwareSupport hardware,
  ) => [
    // Exact crops use a planar CPU filter, even with GPU encoding.
    if (plan.crop == null &&
        plan.encoder == HevcEncoder.nvenc &&
        hardware.decoder == HardwareDecoder.cuda &&
        video.allowsGpuScaling)
      _FramePath.gpu,
    if (hardware.decoder != null) _FramePath.hardwareDecode,
    _FramePath.software,
  ];

  static const _encodeOptions = [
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
  ];

  static List<String> _sourceInput(VideoInfo video, Duration start) => [
    // Seeking before the first picture, even to zero, can discard the
    // leading audio packets. Shift both streams and trim from the start.
    if (start > Duration.zero && start < video.videoDelay) ...[
      '-itsoffset',
      '-${_timestamp(start)}',
    ] else if (start > Duration.zero) ...[
      // Keep keyframe pre-roll and let the filters trim both streams.
      '-noaccurate_seek',
      '-ss',
      _timestamp(start),
    ],
    '-i',
    File(video.path).absolute.path,
  ];

  /// [pass] is 0 for a single-pass encode, or 1 or 2 for two-pass encoding.
  static List<String> _encodeArguments({
    required VideoInfo video,
    required Duration start,
    required Duration interval,
    required ExportPlan plan,
    required _FramePath path,
    required HardwareSupport hardware,
    required List<String> overlayArguments,
    required AudioInputs? sound,
    required int pass,
  }) {
    final writesOutput = pass != 1;
    final hardwareEncoder = plan.encoder.isHardware;
    final rates = plan.hardwareRateControl;
    return [
      ..._encodeOptions,
      ...switch (path) {
        _FramePath.gpu => const [
          '-hwaccel',
          'cuda',
          '-hwaccel_output_format',
          'cuda',
        ],
        _FramePath.hardwareDecode => ['-hwaccel', hardware.decoder!.name],
        _FramePath.software => const <String>[],
      },
      ..._sourceInput(video, start),
      if (overlayArguments.isEmpty && sound != null && writesOutput)
        ...sound.inputs,
      ...overlayArguments,
      '-t',
      _timestamp(interval),
      if (overlayArguments.isEmpty) ...[
        '-map',
        '0:V:0',
        '-vf',
        _videoFilter(plan, video, gpu: path == _FramePath.gpu),
      ],
      if (hardwareEncoder)
        ..._hardwareVideoArguments(
          plan.encoder,
          rates,
          level: rates.maxBitRate > ExportPlan.maximumVideoBitRate
              ? (name: '5.1', idc: 153)
              : plan.mainTierLevel(rates.maxBitRate),
          features: hardware.features,
        )
      else
        ..._x265Arguments(plan, interval, pass),
      if (path != _FramePath.gpu) ...[
        '-pix_fmt',
        hardwareEncoder ? 'nv12' : 'yuv420p',
      ],
      '-fps_mode',
      'cfr',
      if (writesOutput && sound != null && plan.audioBitRate > 0) ...[
        ...sound.mapping,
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
        _candidateName,
      ],
    ];
  }

  static List<String> _x265Arguments(
    ExportPlan plan,
    Duration interval,
    int pass,
  ) {
    final quality = plan.qualityRateControl(interval);
    return [
      '-c:v',
      HevcEncoder.x265.codec,
      '-preset',
      'slow',
      // x265 4.4 can reorder three frames without the initial DTS offset.
      // MP4 then shortens the video track by one frame.
      if (interval.inMicroseconds * plan.frameRate <
          4 * Duration.microsecondsPerSecond) ...[
        '-bf',
        '0',
      ],
      if (quality != null) ...[
        '-crf',
        '${quality.crf}',
        '-maxrate',
        '${quality.maxBitRate}',
        '-bufsize',
        '${quality.bufferBits}',
        '-x265-params',
        quality.maxBitRate > ExportPlan.maximumVideoBitRate
            ? 'level-idc=5.1:high-tier=1'
            : _x265MainTier,
      ] else ...[
        '-b:v',
        '${plan.videoBitRate}',
        '-x265-params',
        // The first pass only collects statistics, so it can use x265's fast
        // analysis. The second pass keeps the full slow preset.
        pass == 1
            ? 'pass=1:stats=$_statsName:slow-firstpass=0:$_x265MainTier'
            : 'pass=2:stats=$_statsName:$_x265MainTier',
      ],
    ];
  }

  /// Hardware encoders choose the High tier of a lower level for short,
  /// high-bitrate exports unless both the tier and the level are explicit.
  /// Each encoder spells the level differently. The `:v` specifier keeps the
  /// generic level option away from the audio encoder.
  static List<String> _hardwareVideoArguments(
    HevcEncoder encoder,
    ({int targetBitRate, int maxBitRate, int bufferBits}) rates, {
    required ({String name, int idc}) level,
    required EncoderFeatures features,
  }) {
    final tier = rates.maxBitRate > ExportPlan.maximumVideoBitRate
        ? 'high'
        : 'main';
    final rateControl = [
      '-b:v',
      '${rates.targetBitRate}',
      '-maxrate',
      '${rates.maxBitRate}',
      '-bufsize',
      '${rates.bufferBits}',
    ];
    return switch (encoder) {
      HevcEncoder.nvenc => [
        '-c:v',
        encoder.codec,
        '-preset',
        'p7',
        '-tune',
        'hq',
        '-multipass',
        'fullres',
        '-rc',
        'vbr',
        ...rateControl,
        '-rc-lookahead',
        '32',
        '-spatial-aq',
        '1',
        if (features == EncoderFeatures.basic) ...[
          '-temporal-aq',
          '0',
          '-b_ref_mode',
          'disabled',
          '-bf',
          '0',
        ] else ...[
          '-temporal-aq',
          '1',
          '-b_ref_mode',
          'middle',
          '-bf',
          '4',
        ],
        // About one VMAF point for a quarter more encoding time. The
        // temporal filter needs the four B-frames above.
        if (features == EncoderFeatures.full) ...[
          '-lookahead_level',
          'auto',
          '-tf_level',
          '4',
        ],
        '-g',
        '250',
        '-profile:v',
        'main',
        '-tier:v',
        tier,
        '-level:v',
        level.name,
      ],
      HevcEncoder.qsv => [
        '-c:v',
        encoder.codec,
        '-preset',
        'veryslow',
        ...rateControl,
        '-extbrc',
        '1',
        '-bf',
        '4',
        '-g',
        '250',
        if (features == EncoderFeatures.full) ...['-low_power', '1'],
        '-profile:v',
        'main',
        '-tier:v',
        tier,
        // Quick Sync numbers levels as ten times the level, such as 41.
        '-level:v',
        '${level.idc ~/ 3}',
      ],
      HevcEncoder.amf => [
        '-c:v',
        encoder.codec,
        '-usage',
        'transcoding',
        '-quality',
        'quality',
        '-rc',
        'vbr_peak',
        ...rateControl,
        '-preanalysis',
        'true',
        '-pa_lookahead_buffer_depth',
        '40',
        '-g',
        '250',
        '-profile:v',
        'main',
        '-profile_tier:v',
        tier,
        '-level:v',
        '${level.idc}',
      ],
      HevcEncoder.x265 => throw ArgumentError.value(
        encoder,
        'encoder',
        'Not a hardware encoder',
      ),
    };
  }

  static String _videoFilter(
    ExportPlan plan,
    VideoInfo video, {
    required bool gpu,
    double? compositionFps,
  }) {
    // Recorder timestamps jitter around the frame grid. Shift the keyframe
    // pre-roll so that the keyframe sits exactly on a grid point, so the
    // frame rate filter keeps every source frame in its own slot. Without
    // this, the first frame repeats, and trims that start near half a frame
    // drop and repeat frames throughout. Then remove the pre-roll before
    // scaling.
    final rate = compositionFps == null || compositionFps == plan.frameRate
        ? plan.frameRateArgument
        : '$compositionFps';
    // Overlays, effects and time passes count from the trim, even when
    // audio starts earlier. Hold the first picture across that gap.
    final origin = compositionFps == null ? '' : ':start_time=0';
    final timing =
        'setpts=PTS-STARTPTS+round(STARTPTS*TB*($rate))/(($rate)*TB),'
        'fps=$rate$origin,trim=start=0';
    if (plan.crop case final framing?) {
      return '$timing,${_cropFilter(framing, video)},'
          'scale=${plan.width}:${plan.height}:flags=lanczos,setsar=1';
    }
    if (!gpu) return '$timing,${_fitAndPad(plan.width, plan.height)}';

    final fitted = _fittedSize(video, plan);
    // Like setsar=1 in the CPU chain, reset_sar keeps square pixels.
    final scale =
        'scale_cuda=w=${fitted.width}:h=${fitted.height}:'
        'interp_algo=lanczos:format=nv12:reset_sar=1';
    if (fitted.width == plan.width && fitted.height == plan.height) {
      return '$timing,$scale';
    }
    // pad_cuda keeps the input's display aspect ratio by changing the pixel
    // aspect ratio. Restore square pixels, as the CPU chain does.
    return '$timing,$scale,${_pad(plan.width, plan.height, gpu: true)},'
        'setsar=1';
  }

  static String _cropFilter(VideoCrop framing, VideoInfo video) {
    // FFmpeg autorotates before the filter chain. Map both the rectangle
    // and its origin from display pixels to samples for anamorphic sources.
    // exact=1 keeps odd offsets, such as x=1317 on UHD input.
    final source = video.frameSize!;
    final crop = framing.sourceSize(source);
    final origin = framing.origin(source);
    // Hardware decoders can return NV12 with interleaved U and V. Split
    // the planes before an odd horizontal offset can swap the channels.
    return 'format=yuv420p,'
        'crop=w=round(iw*${crop.width}/${source.width}):'
        'h=round(ih*${crop.height}/${source.height}):'
        'x=round(iw*${origin.x}/${source.width}):'
        'y=round(ih*${origin.y}/${source.height}):exact=1';
  }

  /// Matches the size that [_fitAndPad] scales to before padding.
  static ({int width, int height}) _fittedSize(
    VideoInfo video,
    ExportPlan plan,
  ) {
    final source = video.frameSize;
    if (source == null) return (width: plan.width, height: plan.height);
    final aspect = source.width / source.height;
    int even(double value) => math.max(2, (value / 2).truncate() * 2);
    return (
      width: even(math.min(plan.width.toDouble(), plan.height * aspect)),
      height: even(math.min(plan.height.toDouble(), plan.width / aspect)),
    );
  }

  Future<void> _encodePass({
    required _EncodeTask task,
    required List<String> arguments,
    required Directory work,
    required Duration interval,
    required int attempt,
    required int pass,
    required int passCount,
    required bool reusedFirstPass,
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
        reusedFirstPass: reusedFirstPass,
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
    ExportIssue? issue;
    String? cause;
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
          // The first error can scroll out of FFmpeg's diagnostic tail.
          if (issue == null) {
            issue = ExportIssue._classify(line);
            if (issue != null) cause = line;
          }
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
      if (cause != null && !diagnostics.contains(cause)) {
        diagnostics.removeFirst();
        diagnostics.addFirst(cause!);
      }
      throw VideoEncodingFailure(
        exitCode,
        diagnostics.join('\n'),
        issue: issue,
      );
    }
    report(1);
  }

  static Duration _videoDelay(Object? firstVideo, Object? firstStream) {
    final video = double.tryParse('$firstVideo');
    final start = double.tryParse('$firstStream');
    if (video == null || start == null) return Duration.zero;
    return _parseDuration(video - start) ?? Duration.zero;
  }

  static Duration? _parseDuration(Object? value) {
    final seconds = double.tryParse('$value');
    if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
    final microseconds = (seconds * Duration.microsecondsPerSecond).round();
    return microseconds > 0 ? Duration(microseconds: microseconds) : null;
  }

  static int _rotation(Map stream) {
    final sideData = stream['side_data_list'];
    if (sideData is! List) return 0;
    for (final item in sideData.whereType<Map>()) {
      final rotation =
          _displayMatrixRotation(item['displaymatrix']) ?? item['rotation'];
      if (rotation is num && rotation.isFinite) {
        return rotation.round() % 360;
      }
    }
    return 0;
  }

  /// FFprobe truncates its rotation field. Use the matrix so we can apply
  /// FFmpeg's rounding before deciding whether it transposes the frame.
  static double? _displayMatrixRotation(Object? matrix) {
    if (matrix is! String) return null;
    final rows = _displayMatrixRow.allMatches(matrix).take(2).toList();
    if (rows.length != 2) return null;

    final a = double.parse(rows[0][1]!);
    final b = double.parse(rows[0][2]!);
    final c = double.parse(rows[1][1]!);
    final d = double.parse(rows[1][2]!);
    final scaleX = math.sqrt(a * a + c * c);
    final scaleY = math.sqrt(b * b + d * d);
    if (scaleX == 0 || scaleY == 0) return null;
    return -math.atan2(b / scaleY, a / scaleX) * 180 / math.pi;
  }

  static ({int width, int height})? _displayFrameSize(
    Map stream,
    int rotation,
  ) {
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
    return rotation % 180 == 90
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
      'setsar=1,${_pad(width, height)}';

  static String _pad(int width, int height, {bool gpu = false}) =>
      '${gpu ? 'pad_cuda' : 'pad'}=$width:$height:(ow-iw)/2:(oh-ih)/2:black';
}
