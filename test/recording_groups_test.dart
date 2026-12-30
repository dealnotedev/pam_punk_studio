import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/recording_groups.dart';

void main() {
  final midnight = DateTime(2026, 1, 1);

  GameplayRecordingClip clip(
    String path,
    int minutes, {
    int? created,
    String game = 'Race',
  }) => (
    path: path,
    name: path.split('/').last,
    game: game,
    created: midnight.add(Duration(minutes: created ?? minutes)).toUtc(),
    modified: midnight.add(Duration(minutes: minutes)).toUtc(),
    size: 10,
  );

  test('an empty scan produces no groups', () {
    expect(RecordingGroups([]).all, isEmpty);
    expect(groupRecordingDates([]), isEmpty);
    expect(groupRecordingSessions([]), isEmpty);
  });

  test('keeps the latest version per path and breaks time ties by path', () {
    final old = clip('A/clip.mp4', -10, created: 30);
    final first = clip('A/clip.mp4', 0);
    final second = clip('B/clip.mp4', 0);
    final latest = clip('C/clip.mp4', 1);
    final input = [old, second, first, latest, first];
    expect(RecordingGroups(input).all, [latest, first, second]);
    expect(RecordingGroups(input.reversed).all, [latest, first, second]);
    expect(input.first, old);
  });

  test('All and New use creation dates while sessions use write times', () {
    final early = clip('early.mp4', 90, created: -1);
    final late = clip('late.mp4', 5, created: 1);
    final groups = RecordingGroups([early, late]);

    expect(groups.all, [late, early]);
    expect(groups.byCreation({early.fileKey, late.fileKey}), [late, early]);
    expect(groups.dates, [
      [late],
      [early],
    ]);
    expect(groups.sessions, [
      [early],
      [late],
    ]);
  });

  test('changes date at local midnight across a year boundary', () {
    final late = clip('late.mp4', -1);
    final early = clip('early.mp4', 0);
    final noon = clip('noon.mp4', 720);
    expect(groupRecordingDates([noon, early, late]), [
      [noon, early],
      [late],
    ]);
  });

  test('sessions follow consecutive gaps per game across midnight', () {
    final newest = clip('A/end.mp4', 30);
    final other = clip('B/other.mp4', 15, game: 'Puzzle');
    final middle = clip('B/middle.mp4', 0, game: 'RACE');
    final start = clip('A/start.mp4', -30);
    final older = clip('A/older.mp4', -61);
    final groups = RecordingGroups([newest, other, middle, start, older]);
    expect(groups.sessionOrder, [newest, middle, start, other, older]);
    expect(groups.sessions, [
      [newest, middle, start],
      [other],
      [older],
    ]);
  });

  test('unknown games use their source folder as the session key', () {
    final newest = clip('A/end.mp4', 5, game: '');
    final other = clip('B/other.mp4', 3, game: '');
    final start = clip('A/start.mp4', 0, game: '');
    expect(groupRecordingSessions([newest, other, start]), [
      [newest, start],
      [other],
    ]);
  });
}
