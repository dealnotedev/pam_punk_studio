import '../../../l10n/app_localizations.dart';
import '../../media/video_engine.dart';
import '../../platform/windows/windows_explorer.dart';

String localizedFailure(Object error, AppLocalizations l10n) => switch (error) {
  EncodeCancelled() => l10n.conversionCanceled,
  VideoFailure.toolsMissing => l10n.errorVideoToolsMissing,
  VideoFailure.videoTrackMissing => l10n.errorMissingVideoTrack,
  VideoFailure.audioTrackMissing => l10n.exportAudioMissing,
  VideoFailure.durationUnknown => l10n.errorUnknownVideoDuration,
  VideoFailure.invalidTrimRange => l10n.errorInvalidTrimRange,
  VideoFailure.unsupportedColorComposition =>
    l10n.errorUnsupportedColorComposition,
  VideoFailure.outputAlreadyExists => l10n.errorOutputAlreadyExists,
  VideoFailure.segmentTooLong => l10n.errorSegmentTooLong,
  VideoFailure.emptyOutput => l10n.errorEmptyEncode,
  VideoFailure.fileSizeLimit => l10n.errorEncodeSizeLimit,
  VideoProbeFailure(:final diagnostics) => _withDiagnostics(
    l10n,
    l10n.errorReadVideo,
    diagnostics,
  ),
  VideoEncodingFailure(issue: ExportIssue.diskFull) => l10n.errorExportDiskFull,
  ExportSpaceFailure(:final requiredBytes, :final availableBytes) =>
    l10n.errorExportSpace(
      (requiredBytes / (1 << 20)).ceil(),
      availableBytes ~/ (1 << 20),
    ),
  VideoEncodingFailure(issue: ExportIssue.access) => l10n.errorExportAccess,
  VideoEncodingFailure(issue: ExportIssue.graph) => l10n.errorExportGraph,
  VideoEncodingFailure(issue: ExportIssue.rife) => l10n.errorExportRife,
  VideoEncodingFailure(issue: ExportIssue.input) => l10n.errorExportInput,
  VideoEncodingFailure(:final exitCode) => l10n.errorFfmpegExitCode(exitCode),
  ExportedVideoMissing(:final path) => l10n.errorExportedVideoMissing(path),
  WindowsExplorerUnavailable() => l10n.errorWindowsExplorerUnavailable,
  _ => error.toString(),
};

String _withDiagnostics(
  AppLocalizations l10n,
  String message,
  String diagnostics,
) {
  final details = diagnostics.trimRight();
  return details.isEmpty
      ? message
      : l10n.errorWithDiagnostics(message, details);
}
