String timecode(Duration value, {bool showMilliseconds = true}) {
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
