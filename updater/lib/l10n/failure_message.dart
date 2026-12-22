import '../core/update_failure.dart';
import 'generated/updater_localizations.dart';

// Archive names are untrusted. Keep them on one logical line and bound the
// space they can take in the error footer.
String _displayPath(String path) {
  final clean = path.replaceAll(
    RegExp(r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]'),
    '?',
  );
  if (clean.length <= 48) return clean;
  final runes = clean.runes.toList();
  return '${String.fromCharCodes(runes.take(22))}…'
      '${String.fromCharCodes(runes.skip(runes.length - 22))}';
}

String failureMessage(
  UpdaterLocalizations strings,
  UpdateIssue issue, {
  String? rejectedPath,
}) => switch (issue) {
  UpdateIssue.invalidVersion => strings.invalidVersion,
  UpdateIssue.invalidUrl => strings.invalidUrl,
  UpdateIssue.rateLimited => strings.rateLimited,
  UpdateIssue.packageUnavailable => strings.packageUnavailable,
  UpdateIssue.invalidMetadata => strings.invalidMetadata,
  UpdateIssue.downloadSizeMismatch => strings.downloadSizeMismatch,
  UpdateIssue.checksumMismatch => strings.checksumMismatch,
  UpdateIssue.unsafePath =>
    rejectedPath == null || rejectedPath.isEmpty
        ? strings.unsafePath
        : strings.unsafeEntry(_displayPath(rejectedPath)),
  UpdateIssue.linksUnsupported => strings.linksUnsupported,
  UpdateIssue.invalidPackage => strings.invalidPackage,
  UpdateIssue.tooManyFiles => strings.tooManyFiles,
  UpdateIssue.packageTooLarge => strings.packageTooLarge,
  UpdateIssue.versionMismatch => strings.versionMismatch,
  UpdateIssue.missingRuntime => strings.missingRuntime,
  UpdateIssue.invalidInstallation => strings.invalidInstallation,
  UpdateIssue.recoveryRequired => strings.recoveryRequired,
  UpdateIssue.invalidJournal => strings.invalidJournal,
  UpdateIssue.updateBusy => strings.updateBusy,
  UpdateIssue.closeStudio => strings.closeStudio,
  UpdateIssue.startStudio => strings.startStudioFailed,
  UpdateIssue.cancelled => strings.cancelled,
  UpdateIssue.network => strings.networkError,
  UpdateIssue.fileSystem => strings.fileError,
  UpdateIssue.unexpected => strings.unexpectedError,
};
