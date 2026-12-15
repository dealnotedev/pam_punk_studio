import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/app/ui/timecode.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';

void main() {
  test(
    'restore a truncated fractional frame without snapping off-grid samples',
    () {
      const rate = 30000 / 1001;
      expect(
        playerFramePosition(const Duration(microseconds: 33366), rate),
        const Duration(microseconds: 33367),
      );
      const between = Duration(microseconds: 33700);
      expect(playerFramePosition(between, rate), between);
      expect(playerFramePosition(between, null), between);
    },
  );
  test('fractional frame stepping stays on the same grid late in a clip', () {
    const period = 1001000 / 30;
    const frameRate = 30000 / 1001;
    Duration frame(int index) =>
        Duration(microseconds: (index * period).round());

    const index = 215000;
    final position = frame(index);
    expect(stepTimelineFrame(position, frameRate, 1), frame(index + 1));
    expect(stepTimelineFrame(position, frameRate, -1), frame(index - 1));
    final between = position + const Duration(milliseconds: 10);
    expect(stepTimelineFrame(between, frameRate, 1), frame(index + 1));
    expect(stepTimelineFrame(between, frameRate, -1), position);
  });

  test('editable timecodes round-trip hours and fractional milliseconds', () {
    const value = Duration(
      hours: 12,
      minutes: 34,
      seconds: 56,
      microseconds: 789123,
    );
    expect(editableTimecode(value), '12:34:56.789123');
    expect(parseTimecode(editableTimecode(value)), value);
    expect(
      parseTimecode(' 24:02.6 '),
      const Duration(minutes: 24, seconds: 2, milliseconds: 600),
    );
    expect(parseTimecode('90'), const Duration(seconds: 90));
    for (final invalid in [
      '1:60',
      '1:60:00',
      '-1',
      '0.1234567',
      '99999999999999:00:00',
    ]) {
      expect(parseTimecode(invalid), isNull, reason: invalid);
    }
  });
}
