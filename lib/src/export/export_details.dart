import 'package:intl/intl.dart';

import '../../l10n/app_localizations.dart';
import '../media/video_engine.dart';

/// Saved exports may have only the file size until the metadata probe finishes.
String formatExportDetails(
  AppLocalizations l10n,
  int sizeBytes,
  VideoInfo? video,
) {
  final format = NumberFormat('0.##', l10n.localeName);
  final size = sizeBytes >= 1000000
      ? '${format.format(sizeBytes / 1000000)} MB'
      : '${format.format(sizeBytes / 1000)} kB';
  return [
    size,
    if (video?.frameSize case final frame?)
      l10n.sourceFrameSize(frame.width, frame.height),
    if (video?.averageFrameRate case final rate?)
      l10n.sourceFrameRate(format.format(rate)),
  ].join(' · ');
}
