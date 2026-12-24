import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_waveform.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
import 'package:pam_punk_studio/src/media/source_waveform.dart';
import 'package:pam_punk_studio/src/media/speed_curve.dart';

import 'source_frame.dart';

Duration _s(int seconds) => Duration(seconds: seconds);

Caption _edit(int start, int end, TimeEdit timing) => Caption(
  id: start,
  text: timing.kind.label,
  start: _s(start),
  end: _s(end),
  timing: timing,
);

void main() {
  final source = SourceWaveform(
    duration: _s(8),
    peaks: List.generate(8, (i) => (i + 1) / 8),
  );

  test('a zoomed window preserves peaks on the recording clock', () {
    final columns = waveformColumns(
      source,
      (start: _s(2), end: _s(6)),
      null,
      2,
    );
    expect(columns.map((c) => c.peak), [.5, .75]);
  });

  test(
    'reverse, replay, skipped footage and both trim margins stay aligned',
    () {
      final map = TimeMap(
        start: _s(1),
        end: _s(7),
        sourceFrame: testSourceFrame,
        layers: [
          _edit(1, 3, const TimeEdit(kind: TimeKind.reverse, muteAudio: true)),
          _edit(3, 5, const TimeEdit(kind: TimeKind.replay)),
          _edit(5, 6, const TimeEdit(kind: TimeKind.freezeFrame)),
        ],
      );
      final full = fullTimeline(map.timelineDuration(source.duration));
      final columns = waveformColumns(source, full, map, 10);
      expect(columns.map((c) => c.peak * 8), [1, 3, 2, 4, 5, 4, 5, 0, 7, 8]);
      expect(columns.where((c) => c.muted).map((c) => c.peak * 8), [3, 2]);
      final zoomed = waveformColumns(
        source,
        (start: _s(4), end: _s(9)),
        map,
        5,
      );
      expect(zoomed, columns.sublist(4, 9));
    },
  );

  test('a column spanning a jump only samples the parts that play', () {
    final map = TimeMap(
      start: Duration.zero,
      end: _s(8),
      sourceFrame: testSourceFrame,
      layers: [_edit(1, 7, const TimeEdit(kind: TimeKind.replay))],
    );
    final across = waveformColumns(source, (start: _s(6), end: _s(8)), map, 1);
    expect(across.single.peak, 7 / 8);
    final middle = SourceWaveform(
      duration: _s(8),
      peaks: [0, .25, 0, 1, 0, 0, .5, 0],
    );
    final jump = waveformColumns(middle, (start: _s(6), end: _s(8)), map, 1);
    expect(jump.single.peak, .5);
  });

  test('a pause leaves a silent gap and resumes at the same sample', () {
    final map = TimeMap(
      start: _s(1),
      end: _s(7),
      sourceFrame: testSourceFrame,
      layers: [
        _edit(1, 2, const TimeEdit(kind: TimeKind.slowMotion, speed: .5)),
        _edit(2, 3, const TimeEdit(kind: TimeKind.pause)),
      ],
    );
    final columns = waveformColumns(source, (start: _s(1), end: _s(6)), map, 5);
    expect(columns.map((c) => c.peak * 8), [2, 2, 0, 3, 4]);
  });

  test('a transient follows each speed curve on the edited ruler', () {
    final spike = SourceWaveform(
      duration: _s(8),
      peaks: List.generate(8000, (i) => i == 3300 ? 1 : 0),
    );
    final positions = <int>{};
    for (final curve in SpeedCurve.values) {
      final map = TimeMap(
        start: _s(1),
        end: _s(7),
        sourceFrame: testSourceFrame,
        layers: [
          _edit(
            2,
            6,
            TimeEdit(
              kind: TimeKind.speedRamp,
              speed: .5,
              endSpeed: 2,
              curve: curve,
            ),
          ),
        ],
      );
      final window = (start: map.start, end: map.timelineEnd);
      final columns = waveformColumns(spike, window, map, 500);
      final at = map.timelinePosition(const Duration(milliseconds: 3300));
      final expected = (window.fraction(at) * 500).floor();
      expect(columns[expected].peak, 1, reason: curve.name);
      expect(columns.where((c) => c.peak > 0).length, lessThanOrEqualTo(2));
      positions.add(expected);
    }
    expect(positions, hasLength(4));
  });
}
