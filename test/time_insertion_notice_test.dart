import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_insertion_notice.dart';
import 'package:pam_punk_studio/src/editor/video_clock.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  const frame = Duration(microseconds: 33334);
  Duration ms(int value) => Duration(milliseconds: value);
  ({bool moved, String? message}) notice(
    TimeKind kind, {
    required int length,
    required int start,
    required int cursor,
  }) => timeInsertionNotice(
    l10n,
    kind: kind,
    length: ms(length),
    start: ms(start),
    cursor: ms(cursor),
    frame: frame,
    // The cut starts one second into the recording.
    clock: const VideoClock(Duration(seconds: 1)),
  );

  test('a time edit added in full at the playhead needs no message', () {
    expect(
      notice(TimeKind.slowMotion, length: 1250, start: 4000, cursor: 4000),
      (moved: false, message: null),
    );
    // Within a frame of the playhead still counts as at the playhead.
    expect(
      notice(TimeKind.slowMotion, length: 1250, start: 4020, cursor: 4000),
      (moved: false, message: null),
    );
  });

  test('a shorter time edit says how much room there was', () {
    expect(
      notice(TimeKind.slowMotion, length: 400, start: 4600, cursor: 4600),
      (
        moved: false,
        message: 'Only 0.4 s is free here, so this Slow Motion is shorter.',
      ),
    );
  });

  test('a time edit placed away from the playhead says where it starts', () {
    expect(
      notice(TimeKind.slowMotion, length: 1250, start: 8750, cursor: 10000),
      (moved: true, message: 'Slow Motion starts at 00:07.750, where it fits.'),
    );
    expect(notice(TimeKind.replay, length: 300, start: 9700, cursor: 10000), (
      moved: true,
      message:
          'Only 0.3 s is free here, so this Replay starts at 00:08.700 and '
          'is shorter.',
    ));
  });

  test('a pause always fits at the playhead', () {
    expect(notice(TimeKind.pause, length: 0, start: 4000, cursor: 4000), (
      moved: false,
      message: null,
    ));
  });
}
