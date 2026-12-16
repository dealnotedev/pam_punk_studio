import 'dart:io';

import '../../l10n/app_localizations.dart';
import '../media/video_engine.dart';
import 'video_limits.dart';

/// Metadata of the finished MP4. The upload client checks its size and
/// modification time again before sending the file.
final class PostClip {
  const PostClip({
    required this.video,
    required this.size,
    required this.modified,
  });

  final VideoInfo video;
  final int size;
  final DateTime modified;

  static Future<PostClip> inspect(File output) async {
    final stat = await output.stat();
    if (stat.type != FileSystemEntityType.file ||
        !output.path.toLowerCase().endsWith('.mp4') ||
        stat.size <= 0 ||
        stat.size > TikTokVideoLimits.maxBytes) {
      throw const FormatException();
    }
    final engine = await VideoEngine.discover();
    final video = await engine.probe(output.path);
    final after = await output.stat();
    if (after.modified != stat.modified || after.size != stat.size) {
      throw const FormatException();
    }
    return PostClip(video: video, size: stat.size, modified: stat.modified);
  }

  String? issue(AppLocalizations l10n, int? maxDurationSeconds) {
    final frame = video.codedFrameSize ?? video.frameSize;
    final fps = video.averageFrameRate;
    if (!const {'hevc', 'h264', 'vp8', 'vp9'}.contains(video.videoCodec) ||
        video.duration <= Duration.zero) {
      return l10n.tiktokInvalidClip;
    }
    if (frame == null ||
        frame.width < TikTokVideoLimits.minEdge ||
        frame.height < TikTokVideoLimits.minEdge ||
        frame.width > TikTokVideoLimits.maxEdge ||
        frame.height > TikTokVideoLimits.maxEdge) {
      return l10n.tiktokFrameSize;
    }
    if (fps == null ||
        !fps.isFinite ||
        fps < TikTokVideoLimits.minFps ||
        fps > TikTokVideoLimits.maxFps) {
      return l10n.tiktokFrameRate;
    }
    if (maxDurationSeconds == null) {
      return video.duration >
              const Duration(seconds: TikTokVideoLimits.maxDraftSeconds)
          ? l10n.tiktokDraftLength
          : null;
    }
    if (video.duration > Duration(seconds: maxDurationSeconds)) {
      return l10n.tiktokDuration(maxDurationSeconds);
    }
    return null;
  }
}
