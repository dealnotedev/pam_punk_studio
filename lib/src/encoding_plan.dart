import 'dart:math' as math;

final class ExportPlan {
  const ExportPlan({
    required this.width,
    required this.height,
    required this.frameRate,
    required this.videoBitRate,
    required this.audioBitRate,
    this.crf,
  });

  static const maxOutputBytes = 20000000;
  static const containerBitRate = 24000;
  static const minimumVideoBitRate = 16000;
  static const retryTargetBytes = 19400000;
  static const _initialTargetBytes = 19600000;
  static const _qualityCrf = 20;
  static const _minimumEncoderEdge = 16;

  final int width;
  final int height;
  final double frameRate;

  /// The two-pass bitrate, used only as a fallback target when CRF is set.
  final int videoBitRate;
  final int audioBitRate;
  final int? crf;

  static ExportPlan? forClip({
    required Duration duration,
    ({int width, int height})? frameSize,
    double? frameRate,
    int? sourceBitRate,
    required bool hasAudio,
  }) {
    final microseconds = duration.inMicroseconds;
    if (microseconds <= 0) return null;

    final source = frameSize ?? (width: 1280, height: 720);
    if (source.width < 2 || source.height < 2) return null;
    final sourceFps = frameRate != null && frameRate.isFinite && frameRate > 0
        ? frameRate
        : 30.0;
    final fps = math.min(sourceFps, 60.0);
    final availableBitRate =
        _initialTargetBytes * 8000000 ~/ microseconds - containerBitRate;
    final audioBitRate = hasAudio
        ? (availableBitRate ~/ 8).clamp(24000, 128000)
        : 0;
    final videoBudget = availableBitRate - audioBitRate;
    if (videoBudget < minimumVideoBitRate) return null;

    final high = _fit(source, shortEdge: 1080, longEdge: 1920);
    final highRate = _qualityBitRate(
      high,
      fps,
      source,
      sourceFps,
      sourceBitRate,
    );
    // At low rates, spend the bits on fewer pixels instead of retaining a
    // larger frame at the expense of detail in motion.
    final frame = videoBudget >= highRate ~/ 2
        ? high
        : _fit(source, shortEdge: 720, longEdge: 1280);
    final qualityRate = frame == high
        ? highRate
        : _qualityBitRate(frame, fps, source, sourceFps, sourceBitRate);
    final useCrf = videoBudget >= qualityRate;

    return ExportPlan(
      width: frame.width,
      height: frame.height,
      frameRate: fps,
      videoBitRate: videoBudget,
      audioBitRate: audioBitRate,
      crf: useCrf ? _qualityCrf : null,
    );
  }

  ExportPlan withVideoBitRate(int bitRate) => ExportPlan(
    width: width,
    height: height,
    frameRate: frameRate,
    videoBitRate: bitRate,
    audioBitRate: audioBitRate,
  );

  static ({int width, int height}) _fit(
    ({int width, int height}) source, {
    required int shortEdge,
    required int longEdge,
  }) {
    final landscape = source.width >= source.height;
    final maxWidth = landscape ? longEdge : shortEdge;
    final maxHeight = landscape ? shortEdge : longEdge;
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

    // libx265 requires at least 16 pixels per edge and even 4:2:0 dimensions.
    return (
      width: math.max(_minimumEncoderEdge, width & ~1),
      height: math.max(_minimumEncoderEdge, height & ~1),
    );
  }

  static int _qualityBitRate(
    ({int width, int height}) frame,
    double fps,
    ({int width, int height}) source,
    double sourceFps,
    int? sourceBitRate,
  ) {
    // The rate is a planning estimate for moving footage, not a requirement
    // imposed on the CRF encode. Whole-source average bitrate is a weak signal
    // for a trim, so bound its influence to leave room for bursts of motion.
    final baseline = math.max(
      minimumVideoBitRate,
      (frame.width * frame.height * math.max(1.0, fps) * 0.08).round(),
    );
    if (sourceBitRate == null || sourceBitRate <= 0) return baseline;
    final estimate =
        sourceBitRate *
        (frame.width / source.width) *
        (frame.height / source.height) *
        (fps / sourceFps) *
        1.35;
    return estimate
        .clamp(math.max(minimumVideoBitRate, baseline ~/ 2), baseline * 3 ~/ 2)
        .round();
  }
}
