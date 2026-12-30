import 'dart:math' as math;

import 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart'
    show phoneMaxBytes;

import '../media/frame_grid.dart';
import '../tiktok/video_limits.dart';
import 'discord_upload_limit.dart';

export 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart'
    show phoneMaxBytes;

export 'discord_upload_limit.dart';

const _fullHd = (shortEdge: 1080, longEdge: 1920);

/// HEVC encoders that exports can use.
enum HevcEncoder {
  x265('libx265'),
  nvenc('hevc_nvenc'),
  qsv('hevc_qsv'),
  amf('hevc_amf');

  const HevcEncoder(this.codec);

  /// The FFmpeg encoder name.
  final String codec;

  bool get isHardware => this != x265;
}

enum CropPanAxis { horizontal, vertical, none }

/// The crop pans on the axis where the original frame exceeds the chosen ratio.
/// A null crop keeps the original framing.
final class VideoCrop {
  static const vertical = VideoCrop._(9, 16);
  static const square = VideoCrop._(1, 1);
  static const wide = VideoCrop._(16, 9);

  const VideoCrop._(this._width, this._height, [this.x = .5, this.y = .5]);

  final int _width;
  final int _height;
  final double x, y;

  VideoCrop positioned(double x, double y) =>
      VideoCrop._(_width, _height, x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));

  @override
  bool operator ==(Object other) =>
      other is VideoCrop &&
      other._width == _width &&
      other._height == _height &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash(_width, _height, x, y);

  String get aspectRatioLabel => '$_width:$_height';

  /// Compare ratios before even-size rounding can leave margins on both axes.
  CropPanAxis panAxis(({int width, int height}) source) {
    final difference = source.width * _height - source.height * _width;
    if (difference > 0) return CropPanAxis.horizontal;
    if (difference < 0) return CropPanAxis.vertical;
    return CropPanAxis.none;
  }

  /// Keep the largest exact rectangle with even edges for 4:2:0 video.
  ({int width, int height}) sourceSize(({int width, int height}) source) {
    final units =
        math.min(source.width ~/ _width, source.height ~/ _height) & ~1;
    return (width: units * _width, height: units * _height);
  }

  /// Round only once, before scaling to the preview or output resolution.
  ({int x, int y}) origin(({int width, int height}) source) {
    final size = sourceSize(source);
    final axis = panAxis(source);
    return (
      x:
          ((source.width - size.width) *
                  (axis == CropPanAxis.horizontal ? x : .5))
              .round(),
      y:
          ((source.height - size.height) *
                  (axis == CropPanAxis.vertical ? y : .5))
              .round(),
    );
  }

  /// At 1080 pixels on the short edge, 9:16 and 16:9 both reach 1920
  /// on the long edge. Only small crops need scaling up for TikTok.
  ({int width, int height}) outputSize(({int width, int height}) source) {
    final size = sourceSize(source);
    final edge = math
        .min(size.width, size.height)
        .clamp(TikTokVideoLimits.minEdge, _fullHd.shortEdge);
    final units = edge ~/ math.min(_width, _height);
    return (width: units * _width, height: units * _height);
  }
}

/// Local audio exports use the same 48 kHz stereo mix as the editor.
enum AudioFormat {
  mp3(320000),
  wav(48000 * 2 * 16);

  const AudioFormat(this.bitRate);

  final int bitRate;

  static AudioFormat? fromPath(String path) {
    final lower = path.toLowerCase();
    for (final format in values) {
      if (lower.endsWith('.${format.name}')) return format;
    }
    return null;
  }
}

enum ExportProfile { discord, tiktok, phone, audio }

final class ExportPlan {
  const ExportPlan({
    required this.width,
    required this.height,
    required this.frameRate,
    required this.videoBitRate,
    required this.audioBitRate,
    this.crf,
    this.encoder = HevcEncoder.x265,
    this.crop,
    this.destination = ExportProfile.discord,
    DiscordUploadLimit? discordUploadLimit,
  }) : assert(destination != ExportProfile.audio),
       discordUploadLimit = destination == ExportProfile.discord
           ? discordUploadLimit ?? DiscordUploadLimit.defaultLimit
           : null,
       audioFormat = null;

  ExportPlan._audio(AudioFormat format)
    : destination = ExportProfile.audio,
      discordUploadLimit = null,
      audioFormat = format,
      audioBitRate = format.bitRate,
      width = 0,
      height = 0,
      frameRate = 0,
      videoBitRate = 0,
      crop = null,
      crf = null,
      encoder = HevcEncoder.x265;

  const ExportPlan._tikTok({
    required this.width,
    required this.height,
    required this.frameRate,
    required this.audioBitRate,
    required this.videoBitRate,
    required this.encoder,
    required this.crop,
  }) : destination = ExportProfile.tiktok,
       discordUploadLimit = null,
       audioFormat = null,
       crf = encoder == HevcEncoder.x265 ? 14 : null;

  static const containerBitRate = 24000;
  static const minimumVideoBitRate = 16000;
  static int _targetBytes(int limitBytes) => limitBytes * 95 ~/ 100;

  /// HEVC Level 5.1 Main tier ceiling. Only higher-rate TikTok plans use
  /// High tier. Discord and phone exports stay within Main tier.
  static const maximumVideoBitRate = 40000000;
  static const _maximumHardwareTargetBitRate = 30000000;

  /// At the density gate below, CRF 18 filled about half of the size limit on
  /// a fast 8-second 1080p60 game clip, so the budget pays for the extra
  /// detail over CRF 20.
  static const _qualityCrf = 18;

  /// Budgets at or above this density rarely reach the CRF bitrate ceiling.
  /// Below it, two-pass encoding spends the budget where the clip needs it.
  static const _qualityBitsPerPixel = 0.15;
  static const _minimumEncoderEdge = 16;

  final int width;
  final int height;
  final double frameRate;
  final ExportProfile destination;
  final DiscordUploadLimit? discordUploadLimit;
  final VideoCrop? crop;
  final AudioFormat? audioFormat;

  bool get isTikTok => destination == ExportProfile.tiktok;
  bool get isPhone => destination == ExportProfile.phone;
  bool get isAudioOnly => audioFormat != null;
  bool get canSendToPhone => destination == ExportProfile.discord || isPhone;
  String get extension => audioFormat?.name ?? 'mp4';

  int get sizeLimitBytes => switch (destination) {
    ExportProfile.discord => discordUploadLimit!.bytes,
    ExportProfile.phone => phoneMaxBytes,
    ExportProfile.tiktok => TikTokVideoLimits.maxBytes,
    ExportProfile.audio => 0,
  };

  bool fitsSize(int bytes) =>
      bytes > 0 &&
      switch (destination) {
        ExportProfile.discord => bytes < sizeLimitBytes,
        ExportProfile.phone || ExportProfile.tiktok => bytes <= sizeLimitBytes,
        ExportProfile.audio => true,
      };

  /// The local file's bitrate budget or TikTok's HEVC ceiling.
  final int videoBitRate;
  final int audioBitRate;

  /// The x265 constant rate factor. Null selects two passes on the CPU.
  /// Hardware encoders use single-pass VBR with [hardwareRateControl].
  final int? crf;
  final HevcEncoder encoder;

  double get bitsPerPixel =>
      isAudioOnly ? 0 : videoBitRate / (width * height * frameRate);

  static ExportPlan? forAudio({
    required AudioFormat format,
    required Duration duration,
    required bool hasAudio,
  }) => hasAudio && duration > Duration.zero ? ExportPlan._audio(format) : null;

  /// The output frame rate as an exact FFmpeg rational where possible.
  String get frameRateArgument {
    final integer = frameRate.round();
    if ((frameRate - integer).abs() < 1e-6) return '$integer';
    final ntsc = (frameRate * 1.001).round();
    if ((frameRate - ntsc * 1000 / 1001).abs() < 1e-6) {
      return '${ntsc * 1000}/1001';
    }
    return '$frameRate';
  }

  /// Keep the original or selected crop within Full HD. The posting flow
  /// checks the creator's duration limit independently of the encoder.
  static ExportPlan? forTikTok({
    required Duration duration,
    required ({int width, int height})? frameSize,
    required double? frameRate,
    required bool hasAudio,
    HevcEncoder encoder = HevcEncoder.x265,
    VideoCrop? crop,
  }) {
    if (duration <= Duration.zero ||
        frameSize == null ||
        frameSize.width < TikTokVideoLimits.minEdge ||
        frameSize.height < TikTokVideoLimits.minEdge) {
      return null;
    }
    final frame = crop?.outputSize(frameSize) ?? _fit(frameSize, _fullHd);
    // Do not crop or stretch very wide sources to meet the upload minimum.
    if (frame.width < TikTokVideoLimits.minEdge ||
        frame.height < TikTokVideoLimits.minEdge) {
      return null;
    }
    final sourceFps = _outputFrameRate(_sourceFrameRate(frameRate));
    final fps = sourceFps < TikTokVideoLimits.minFps ? 24.0 : sourceFps;
    final audio = hasAudio ? 256000 : 0;
    // Leave 5% for rate-control variation and reserve a full second of
    // video for the hardware encoder's VBV buffer.
    final bufferedUs = duration.inMicroseconds + Duration.microsecondsPerSecond;
    final budget =
        _targetBytes(TikTokVideoLimits.maxBytes) * 8000000 ~/ bufferedUs -
        audio -
        containerBitRate;
    // Keep the same peak budget when switching between Quality and Fast.
    // The GPU's VBR target scales with the output size and frame rate.
    final rate = math.min(100_000_000, budget);
    if (rate < minimumVideoBitRate) return null;
    return ExportPlan._tikTok(
      width: frame.width,
      height: frame.height,
      frameRate: fps,
      audioBitRate: audio,
      videoBitRate: rate,
      encoder: encoder,
      crop: crop,
    );
  }

  static ExportPlan? forClip({
    required Duration duration,
    DiscordUploadLimit discordUploadLimit = DiscordUploadLimit.defaultLimit,
    ({int width, int height})? frameSize,
    double? frameRate,
    int? sourceBitRate,
    required bool hasAudio,
    HevcEncoder encoder = HevcEncoder.x265,
    VideoCrop? crop,
  }) => _local(
    discordUploadLimit: discordUploadLimit,
    duration: duration,
    frameSize: frameSize,
    frameRate: frameRate,
    sourceBitRate: sourceBitRate,
    hasAudio: hasAudio,
    encoder: encoder,
    crop: crop,
  );

  /// Fit the edited clip to the mobile receiver's limit. The local file
  /// remains available for preview and another transfer.
  static ExportPlan? forPhone({
    required Duration duration,
    ({int width, int height})? frameSize,
    double? frameRate,
    int? sourceBitRate,
    required bool hasAudio,
    HevcEncoder encoder = HevcEncoder.x265,
    VideoCrop? crop,
  }) => _local(
    discordUploadLimit: null,
    duration: duration,
    frameSize: frameSize,
    frameRate: frameRate,
    sourceBitRate: sourceBitRate,
    hasAudio: hasAudio,
    encoder: encoder,
    crop: crop,
  );

  static ExportPlan? _local({
    required DiscordUploadLimit? discordUploadLimit,
    required Duration duration,
    required ({int width, int height})? frameSize,
    required double? frameRate,
    required int? sourceBitRate,
    required bool hasAudio,
    required HevcEncoder encoder,
    required VideoCrop? crop,
  }) {
    final microseconds = duration.inMicroseconds;
    if (microseconds <= 0) return null;

    if (frameSize == null && crop != null) return null;
    final source = frameSize ?? (width: 1280, height: 720);
    final region = crop?.sourceSize(source) ?? source;
    if (region.width < 2 || region.height < 2) return null;
    final sourceFps = _sourceFrameRate(frameRate);
    final fps = _outputFrameRate(sourceFps);
    // Discord allows a little less headroom near its duration limit. Phone
    // exports always reserve 5% for rate control and container variance.
    final targetBytes = _targetBytes(
      discordUploadLimit?.bytes ?? phoneMaxBytes,
    );
    final planningBytes = discordUploadLimit == null
        ? targetBytes
        : discordUploadLimit.bytes * 98 ~/ 100;
    final maximumBitRate =
        planningBytes * 8000000 ~/ microseconds - containerBitRate;
    final audioBitRate = hasAudio
        ? (maximumBitRate ~/ 8).clamp(24000, 128000)
        : 0;
    if (maximumBitRate - audioBitRate < minimumVideoBitRate) return null;

    // Keep more headroom for encoder and muxer variance. Trims near the
    // duration limit can use the minimum supported video bitrate.
    final videoBudget = math.max(
      minimumVideoBitRate,
      targetBytes * 8000000 ~/ microseconds - containerBitRate - audioBitRate,
    );

    final high = _fit(region, _fullHd);
    final highRateFloor = _minimumBitRateFor(
      high,
      fps,
      source,
      sourceFps,
      sourceBitRate,
    );
    // Keep the higher cadence through the resolution drop. Once the smaller
    // frame is also below its floor, halve 60 or 59.94 fps for even cadence.
    final hasHighResolutionBudget = videoBudget >= highRateFloor;
    final frame = hasHighResolutionBudget
        ? high
        : _fit(region, (shortEdge: 720, longEdge: 1280));
    final reduceFrameRate =
        !hasHighResolutionBudget &&
        (fps == 60 || fps == 60000 / 1001) &&
        videoBudget <
            _minimumBitRateFor(frame, fps, source, sourceFps, sourceBitRate);
    final outputFps = reduceFrameRate ? fps / 2 : fps;

    return ExportPlan(
      destination: discordUploadLimit == null
          ? ExportProfile.phone
          : ExportProfile.discord,
      discordUploadLimit: discordUploadLimit,
      crop: crop,
      width: frame.width,
      height: frame.height,
      frameRate: outputFps,
      videoBitRate: videoBudget,
      audioBitRate: audioBitRate,
      crf: encoder.isHardware
          ? null
          : _crfFor(frame.width, frame.height, outputFps, videoBudget),
      encoder: encoder,
    );
  }

  /// Retarget an oversized file using the rate the encoder actually received.
  /// Local exports first switch from CRF to two passes. For short clips
  /// the byte budget can far exceed the HEVC Main tier ceiling.
  ExportPlan? retryForSize(int actualBytes, Duration duration) {
    if (isAudioOnly) return null;
    if (!isTikTok && crf != null) {
      return withVideoBitRate(math.min(videoBitRate, maximumVideoBitRate));
    }
    final target = _targetBytes(sizeLimitBytes);
    final nonVideoBytes =
        (audioBitRate + containerBitRate) * duration.inMicroseconds ~/ 8000000;
    final current = encoder.isHardware
        ? hardwareRateControl.targetBitRate
        : videoBitRate;
    final actualVideoBytes = math.max(1, actualBytes - nonVideoBytes);
    final reduced = math.min(
      current - 1,
      current * (target - nonVideoBytes) ~/ actualVideoBytes,
    );
    if (reduced < minimumVideoBitRate) return null;
    // Convert the lower GPU target back to the TikTok VBR ceiling.
    return withVideoBitRate(
      isTikTok && encoder.isHardware ? reduced * 5 ~/ 4 : reduced,
    );
  }

  /// Lower the budget for a size retry. TikTok keeps its CRF or GPU mode.
  ExportPlan withVideoBitRate(int bitRate) {
    if (isAudioOnly) return this;
    if (isTikTok) return _copyTikTok(encoder, bitRate);
    return ExportPlan(
      destination: destination,
      discordUploadLimit: discordUploadLimit,
      crop: crop,
      width: width,
      height: height,
      frameRate: frameRate,
      videoBitRate: bitRate,
      audioBitRate: audioBitRate,
      encoder: encoder,
    );
  }

  /// Keep the selected profile when detection or fallback changes encoders.
  ExportPlan withEncoder(HevcEncoder encoder) {
    if (isAudioOnly) return this;
    if (isTikTok) return _copyTikTok(encoder, videoBitRate);
    return ExportPlan(
      destination: destination,
      discordUploadLimit: discordUploadLimit,
      crop: crop,
      width: width,
      height: height,
      frameRate: frameRate,
      videoBitRate: videoBitRate,
      audioBitRate: audioBitRate,
      crf: encoder.isHardware
          ? null
          : _crfFor(width, height, frameRate, videoBitRate),
      encoder: encoder,
    );
  }

  ExportPlan _copyTikTok(HevcEncoder encoder, int rate) => ExportPlan._tikTok(
    crop: crop,
    width: width,
    height: height,
    frameRate: frameRate,
    videoBitRate: rate,
    audioBitRate: audioBitRate,
    encoder: encoder,
  );

  ({int crf, int maxBitRate, int bufferBits})? qualityRateControl(
    Duration duration,
  ) {
    final quality = crf;
    if (quality == null || encoder.isHardware) return null;

    if (isTikTok) {
      // The TikTok budget already reserves room for the VBV buffer.
      return (
        crf: quality,
        maxBitRate: videoBitRate,
        bufferBits: videoBitRate ~/ 2,
      );
    }

    final microseconds = duration.inMicroseconds;
    final frameMicroseconds = (Duration.microsecondsPerSecond / frameRate)
        .clamp(1, microseconds)
        .ceil();
    final bufferMicroseconds = math.max(
      Duration.microsecondsPerSecond ~/ 2,
      frameMicroseconds,
    );
    // Reserve the whole VBV buffer within the video budget for the clip.
    final maxBitRate = math.min(
      maximumVideoBitRate,
      videoBitRate * microseconds ~/ (microseconds + bufferMicroseconds),
    );
    final bufferBits =
        maxBitRate * bufferMicroseconds ~/ Duration.microsecondsPerSecond;
    return (crf: quality, maxBitRate: maxBitRate, bufferBits: bufferBits);
  }

  /// The lowest HEVC level whose Main tier supports this frame, frame rate,
  /// and peak bitrate. Hardware encoders may otherwise choose the High tier
  /// for short, high-bitrate exports, which some decoders reject.
  ///
  /// [name] is the dotted level, such as `4.1`. [idc] is general_level_idc,
  /// which is 30 times the level.
  ({String name, int idc}) mainTierLevel(int peakBitRate) {
    // Level limits apply to the coded picture, which HEVC pads to multiples
    // of the minimum coding block size of 8.
    final pictureSize = ((width + 7) & ~7) * ((height + 7) & ~7);
    final sampleRate = pictureSize * frameRate;
    for (final level in _hevcLevels) {
      if (pictureSize <= level.maxPictureSize &&
          sampleRate <= level.maxSampleRate &&
          peakBitRate <= level.maxBitRate) {
        return (name: level.name, idc: level.idc);
      }
    }
    final highest = _hevcLevels.last;
    return (name: highest.name, idc: highest.idc);
  }

  // Main tier limits from ITU-T H.265 Table A.8. The CPB size limit at each
  // of these levels equals its bitrate limit in bits.
  static const _hevcLevels = [
    (
      name: '3',
      idc: 90,
      maxPictureSize: 552960,
      maxSampleRate: 16588800,
      maxBitRate: 6000000,
    ),
    (
      name: '3.1',
      idc: 93,
      maxPictureSize: 983040,
      maxSampleRate: 33177600,
      maxBitRate: 10000000,
    ),
    (
      name: '4',
      idc: 120,
      maxPictureSize: 2228224,
      maxSampleRate: 66846720,
      maxBitRate: 12000000,
    ),
    (
      name: '4.1',
      idc: 123,
      maxPictureSize: 2228224,
      maxSampleRate: 133693440,
      maxBitRate: 20000000,
    ),
    (
      name: '5',
      idc: 150,
      maxPictureSize: 8912896,
      maxSampleRate: 267386880,
      maxBitRate: 25000000,
    ),
    (
      name: '5.1',
      idc: 153,
      maxPictureSize: 8912896,
      maxSampleRate: 534773760,
      maxBitRate: 40000000,
    ),
  ];

  // Scale the VBR target with pixels per second (about 20 Mb/s at 1080p60).
  // Reserve peak headroom for complex frames.
  static int _tikTokGpuTarget(int width, int height, double fps) =>
      (width * height * fps * 0.16 / 1000000).round().clamp(4, 80) * 1000000;

  /// Single-pass VBR limits for hardware encoders. Hardware rate control
  /// follows the target only approximately, so the engine checks the size.
  ({int targetBitRate, int maxBitRate, int bufferBits})
  get hardwareRateControl {
    if (isTikTok) {
      final target = math.min(
        _tikTokGpuTarget(width, height, frameRate),
        videoBitRate * 4 ~/ 5,
      );
      final peak = math.min(target * 2, videoBitRate);
      return (targetBitRate: target, maxBitRate: peak, bufferBits: peak);
    }
    final target = math.min(videoBitRate, _maximumHardwareTargetBitRate);
    final peak = math.min(target * 2, maximumVideoBitRate);
    return (targetBitRate: target, maxBitRate: peak, bufferBits: peak);
  }

  static int? _crfFor(int width, int height, double fps, int videoBitRate) =>
      videoBitRate >= width * height * fps * _qualityBitsPerPixel
      ? _qualityCrf
      : null;

  static double _sourceFrameRate(double? frameRate) =>
      frameRate != null && frameRate.isFinite && frameRate > 0
      ? standardFrameRate(frameRate)
      : 30.0;

  static double _outputFrameRate(double sourceFps) {
    if (sourceFps <= 60) return sourceFps;
    // Halve 119.88 fps captures to 59.94 fps instead of dropping frames
    // unevenly.
    return _isNtscRate(sourceFps) ? 60000 / 1001 : 60.0;
  }

  static bool _isNtscRate(double fps) {
    final base = (fps * 1.001).roundToDouble();
    return fps != fps.roundToDouble() &&
        (fps - base * 1000 / 1001).abs() < 1e-6;
  }

  static ({int width, int height}) _fit(
    ({int width, int height}) source,
    ({int shortEdge, int longEdge}) bounds,
  ) {
    final landscape = source.width >= source.height;
    final maxWidth = landscape ? bounds.longEdge : bounds.shortEdge;
    final maxHeight = landscape ? bounds.shortEdge : bounds.longEdge;
    var width = source.width;
    var height = source.height;

    if (width > maxWidth || height > maxHeight) {
      if (width * maxHeight >= height * maxWidth) {
        height = height * maxWidth ~/ width;
        width = maxWidth;
      } else {
        width = width * maxHeight ~/ height;
        height = maxHeight;
      }
    }

    // HEVC encoders require at least 16 pixels per edge and even 4:2:0
    // dimensions.
    return (
      width: math.max(_minimumEncoderEdge, width & ~1),
      height: math.max(_minimumEncoderEdge, height & ~1),
    );
  }

  static int _minimumBitRateFor(
    ({int width, int height}) frame,
    double fps,
    ({int width, int height}) source,
    double sourceFps,
    int? sourceBitRate,
  ) {
    // Whole-source average bitrate is a weak estimate for a trim. Bound how
    // much it can move the bitrate floor for a frame size and rate.
    final baseline = math.max(
      minimumVideoBitRate,
      (frame.width * frame.height * math.max(1.0, fps) * 0.08).round(),
    );
    if (sourceBitRate == null || sourceBitRate <= 0) return baseline ~/ 2;
    final estimate =
        sourceBitRate *
        (frame.width / source.width) *
        (frame.height / source.height) *
        (fps / sourceFps) *
        1.35;
    final boundedEstimate = estimate
        .clamp(math.max(minimumVideoBitRate, baseline ~/ 2), baseline * 3 ~/ 2)
        .round();
    return boundedEstimate ~/ 2;
  }
}
