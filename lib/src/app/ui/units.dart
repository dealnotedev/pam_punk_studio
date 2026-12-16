import 'package:intl/intl.dart';

import '../../../l10n/app_localizations.dart';

// A palette or timeline formats many values in one build.
final _formats = <(String, String), NumberFormat>{};

String _number(AppLocalizations l10n, String pattern, num value) {
  final format = _formats.putIfAbsent((
    l10n.localeName,
    pattern,
  ), () => NumberFormat(pattern, l10n.localeName));
  return format.format(value);
}

/// Compact durations for tiles and layer bars. Never round a short cue to zero.
String formatSeconds(AppLocalizations l10n, Duration value) {
  final seconds = value.inMicroseconds / Duration.microsecondsPerSecond;
  final pattern = seconds.abs() < .01 ? '0.######' : '0.##';
  return l10n.durationSeconds(_number(l10n, pattern, seconds));
}

String formatRate(AppLocalizations l10n, double rate) =>
    l10n.previewPlaybackSpeedMultiplier(_number(l10n, '0.###', rate));
