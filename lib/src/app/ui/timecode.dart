/// Times before a reference point, such as the start of the cut in the
/// layer editor, are shown with a leading minus.
String timecode(Duration value, {bool showMilliseconds = true}) {
  if (value.isNegative) {
    return '-${timecode(-value, showMilliseconds: showMilliseconds)}';
  }
  String two(int part) => part.toString().padLeft(2, '0');
  final hours = value.inHours;
  final minutes = two(value.inMinutes.remainder(60));
  final seconds = two(value.inSeconds.remainder(60));
  final clock = '${hours > 0 ? '${two(hours)}:' : ''}$minutes:$seconds';
  if (!showMilliseconds) return clock;
  final milliseconds = value.inMilliseconds
      .remainder(1000)
      .toString()
      .padLeft(3, '0');
  return '$clock.$milliseconds';
}

String editableTimecode(Duration value) {
  if (value.isNegative) return '-${editableTimecode(-value)}';
  final milliseconds = timecode(value);
  final remainder = value.inMicroseconds.remainder(1000);
  return remainder == 0
      ? milliseconds
      : '$milliseconds${remainder.toString().padLeft(3, '0')}';
}

final _timecodeInput = RegExp(r'^(?:(?:(\d+):)?(\d+):)?(\d+)(?:\.(\d{1,6}))?$');

/// Parses seconds, MM:SS, or HH:MM:SS with optional fractional seconds.
Duration? parseTimecode(String text) {
  final match = _timecodeInput.firstMatch(text.trim());
  if (match == null) return null;

  final hours = BigInt.parse(match[1] ?? '0');
  final minutes = BigInt.parse(match[2] ?? '0');
  final seconds = BigInt.parse(match[3]!);
  final sixty = BigInt.from(60);
  if ((match[1] != null && minutes >= sixty) ||
      (match[2] != null && seconds >= sixty)) {
    return null;
  }

  final fraction = int.parse((match[4] ?? '').padRight(6, '0'));
  final totalSeconds = (hours * sixty + minutes) * sixty + seconds;
  final microseconds =
      totalSeconds * BigInt.from(Duration.microsecondsPerSecond) +
      BigInt.from(fraction);
  if (!microseconds.isValidInt) return null;
  return Duration(microseconds: microseconds.toInt());
}

/// Like [parseTimecode], but also accepts a leading minus (or the Unicode
/// minus sign) for a time before the reference point.
Duration? parseSignedTimecode(String text) {
  final trimmed = text.trim();
  final negative = trimmed.startsWith('-') || trimmed.startsWith('−');
  final value = parseTimecode(negative ? trimmed.substring(1) : trimmed);
  return negative && value != null ? -value : value;
}
