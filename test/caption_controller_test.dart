import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_library.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/project_export.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  late Directory folder;
  late ClipRatingStore catalog;
  late CaptionStore store;
  late VideoInfo first, second;
  final errors = <Object>[];
  CaptionController controller([CaptionStore? custom]) {
    final value = CaptionController(
      store: custom ?? store,
      onFailure: errors.add,
    );
    addTearDown(value.dispose);
    return value;
  }

  Future<VideoInfo> video(String name) async {
    final file = File.fromUri(folder.uri.resolve(name));
    await file.writeAsBytes([1, 2, 3]);
    return VideoInfo(
      path: file.path,
      duration: const Duration(seconds: 10),
      hasAudio: true,
    );
  }

  setUp(() async {
    errors.clear();
    folder = await Directory.systemTemp.createTemp('pam-captions-');
    addTearDown(() => folder.delete(recursive: true));
    catalog = ClipRatingStore(
      databasePath: File.fromUri(folder.uri.resolve('catalog.sqlite')).path,
    );
    addTearDown(catalog.close);
    store = CaptionStore(database: catalog.database);
    first = await video('A%20clip.mp4');
    second = await video('other.mp4');
  });

  Future<void> setProjectStart(ClipFileKey key, int startUs) async {
    final count = await catalog.database.use(
      (db) => db.update(
        'projects',
        {'start_us': startUs},
        where: 'path_key = ? AND size_bytes = ? AND modified_at_us = ?',
        whereArgs: [key.pathKey, key.sizeBytes, key.modifiedAtUs],
      ),
    );
    expect(count, 1);
  }

  void insert(CaptionController c) => c.add(
    start: const Duration(microseconds: 1256789),
    end: const Duration(seconds: 7),
    text: 'My caption',
  );

  const sound = Caption(
    id: 90,
    text: 'Pop',
    start: Duration(seconds: 2),
    end: Duration(seconds: 4),
    soundId: 'pop',
    soundDuration: Duration(seconds: 3),
    soundOffset: Duration(milliseconds: 500),
    fadeIn: Duration(milliseconds: 120),
    fadeOut: Duration(milliseconds: 230),
    gain: 1.75,
    duck: .3,
  );

  Duration seconds(int value) => Duration(seconds: value);
  const reverse = TimeEdit(kind: TimeKind.reverse);

  /// What the preview and export show and play, whatever the layer IDs.
  List<(String, Duration, Duration)> played(CaptionController c) => [
    for (final layer in c.timeMap.project(c.layers))
      (layer.text, layer.start, layer.end),
  ]..sort((a, b) => a.$2 == b.$2 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  Caption timed(int start, int end, {int id = 1}) => Caption(
    id: id,
    text: 'Reverse',
    timing: reverse,
    start: seconds(start),
    end: seconds(end),
  );

  test(
    'all time edits preserve playback parameters and output lengths on reload',
    () {
      const lengthsMs = {
        TimeKind.slowMotion: 2000,
        TimeKind.speedUp: 500,
        TimeKind.speedRamp: 800,
        TimeKind.freezeFrame: 1000,
        TimeKind.pause: 2000,
        TimeKind.reverse: 1000,
        TimeKind.replay: 2000,
        TimeKind.boomerang: 3000,
        TimeKind.stutter: 4000,
      };
      for (final kind in TimeKind.values) {
        final edit = TimeEdit.defaults(kind).copyWith(muteAudio: true);
        expect(edit.isValid, isTrue);
        expect(edit.outputDuration(seconds(1)).inMilliseconds, lengthsMs[kind]);
        expect(edit.outputDuration(Duration.zero), Duration.zero);
        final layer = timed(1, 2).copyWith(timing: edit, bypassed: true);
        expect(layer.isTime, isTrue);
        expect(layer.isText || layer.isForeground || layer.hasContent, isFalse);
        final restored = Caption.fromJson(layer.toJson());
        expect(restored, layer);
        expect(restored.hashCode, layer.hashCode);
        expect(restored.timing!.muteAudio, isTrue);
        expect(restored.copyWith(bypassed: false), isNot(layer));
        expect(
          restored.copyWith(timing: edit.copyWith(muteAudio: false)),
          isNot(layer),
        );
      }
      final pause = TimeEdit.defaults(TimeKind.pause);
      expect(pause.speedAt(0), 0);
      expect(pause.speedAt(.5, input: seconds(1)), 1);
      final ramp = TimeEdit.defaults(TimeKind.speedRamp);
      expect(ramp.speedAt(0), .5);
      expect(ramp.speedAt(.5), 1.25);
      expect(ramp.speedAt(1), 2);
      expect(
        ramp.copyWith(speed: 2, endSpeed: .5).outputDuration(seconds(1)),
        ramp.outputDuration(seconds(1)),
      );
      for (final bad in [
        {'kind': 'unknown'},
        {'speed': .12},
        {'endSpeed': 8.01},
        {'holdUs': 49999},
        {'holdUs': 10000001},
        {'repeats': 1},
        {'repeats': 9},
        {'muteAudio': 1},
      ]) {
        expect(
          () => TimeEdit.fromJson({...ramp.toJson(), ...bad}),
          throwsFormatException,
        );
      }
      expect(
        () => Caption.fromJson({...sound.toJson(), 'timing': ramp.toJson()}),
        throwsFormatException,
      );
    },
  );

  test('the first resumed frame is free even at the end of the cut', () async {
    final c = controller();
    await c.open(first);
    const at = Duration(milliseconds: 9950);
    const hold = Duration(milliseconds: 1800);
    expect(
      c.addTime(
        timing: const TimeEdit(kind: TimeKind.pause, hold: hold),
        start: at,
        end: at + TimeKind.pause.duration,
      ),
      isTrue,
    );
    final resume = c.timelineSpan(c.selected!).end;
    const tick = Duration(microseconds: 1);
    // The held frame itself also starts the new edit on resumed footage.
    final before = c.timeInsertionRange(TimeKind.slowMotion, resume - tick);
    expect(c.timeConflict(before.start, before.end), isNull);
    final range = c.timeInsertionRange(TimeKind.slowMotion, resume);
    expect(before, range);
    expect(range.end, c.duration);
    final later = c.timeInsertionRange(
      TimeKind.slowMotion,
      resume + const Duration(milliseconds: 15),
    );
    // Only 35 ms are free ahead of this cursor. The edit reaches back to the
    // first resumed frame instead of becoming a sliver.
    expect(later, range);
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: range.start,
        end: range.end,
      ),
      isTrue,
    );
    expect(c.timelineSpan(c.selected!).start, resume + tick);
  });

  test('a time edit added at the end of the cut keeps its length', () async {
    final c = controller();
    await c.open(first);
    // Playback that ran to the end, and a click in the trailing margin.
    for (final cursor in [c.timeMap.timelineEnd, c.timelineDuration]) {
      final range = c.timeInsertionRange(TimeKind.slowMotion, cursor);
      expect(range.end, c.duration, reason: '$cursor');
      expect(range.end - range.start, TimeKind.slowMotion.duration);
    }
  });

  test(
    'a time edit with little room ends at the next edit instead of a sliver',
    () async {
      final c = controller();
      await c.open(first);
      Duration ms(int value) => Duration(milliseconds: value);
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.replay),
        start: ms(5000),
        end: ms(5900),
      );
      // 400 ms are free: the edit starts at the playhead and is shorter.
      final shorter = c.timeInsertionRange(TimeKind.slowMotion, ms(4600));
      expect((shorter.start, shorter.end), (ms(4600), ms(5000)));
      // 100 ms are free: the edit ends at the Replay and keeps its length.
      final earlier = c.timeInsertionRange(TimeKind.slowMotion, ms(4900));
      expect((earlier.start, earlier.end), (ms(3750), ms(5000)));
      expect(c.timeConflict(earlier.start, earlier.end), isNull);
      // It never reaches back over the previous edit.
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.reverse),
        start: ms(3000),
        end: ms(4200),
      );
      final between = c.timeInsertionRange(TimeKind.slowMotion, ms(4900));
      expect((between.start, between.end), (ms(4200), ms(5000)));
      expect(c.timeConflict(between.start, between.end), isNull);
      // A pause takes no footage and stays at the playhead.
      final pause = c.timeInsertionRange(TimeKind.pause, ms(4900));
      expect(pause.start, ms(4900));
    },
  );

  test('Slow Motion starts on resumed footage after a saved pause', () async {
    final clip = VideoInfo(
      path: first.path,
      duration: seconds(30),
      hasAudio: true,
    );
    const at = Duration(microseconds: 19343437);
    const hold = Duration(milliseconds: 1800);
    await store.writeProject(
      await store.identify(clip),
      CaptionProject(
        layers: [
          const Caption(
            id: 1,
            text: 'Pause',
            timing: TimeEdit(kind: TimeKind.pause, hold: hold),
            start: at,
            end: Duration(microseconds: 20291828),
          ),
        ],
      ),
    );
    final c = controller();
    await c.open(clip);
    final bar = c.timelineSpan(c.layers.single);
    expect(bar.end, at + hold);
    final cursor = bar.end + const Duration(milliseconds: 200);
    final range = c.timeInsertionRange(TimeKind.slowMotion, cursor);
    final from = range.start;
    expect(from, const Duration(microseconds: 19543437));
    final to = range.end;
    expect(c.timeConflict(from, to), isNull);
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: from,
        end: to,
      ),
      isTrue,
      reason: 'Resumed footage is free at $cursor',
    );
    expect(c.timelineSpan(c.selected!).start, cursor);
    await c.open(null);
    await c.open(clip);
    expect(c.loadState, ProjectLoadState.loaded);
    expect(c.timelineSpan(c.layers.first).end, bar.end);
    expect(c.timelineSpan(c.layers.last).start, cursor);
  });

  test(
    'a time edit added on a held frame starts where playback resumes',
    () async {
      final c = controller();
      await c.open(first);
      const ms = Duration(milliseconds: 1);
      expect(
        c.addTime(
          timing: const TimeEdit(
            kind: TimeKind.pause,
            hold: Duration(seconds: 2),
          ),
          start: seconds(5),
          end: seconds(5) + TimeKind.pause.duration,
        ),
        isTrue,
      );
      final pause = c.selected!;
      final hold = c.timelineSpan(pause);
      expect((hold.start, hold.end), (seconds(5), seconds(7)));
      // The hold start (where the playhead rests after adding the Pause), a
      // click in the middle and the last 30 fps frame of the hold.
      for (final cursor in [seconds(5), seconds(6), hold.end - ms * 33]) {
        final range = c.timeInsertionRange(TimeKind.slowMotion, cursor);
        expect(range.start, pause.end, reason: '$cursor');
        expect(
          c.timeConflict(range.start, range.end),
          isNull,
          reason: '$cursor',
        );
      }
      expect(
        c.addTime(
          timing: const TimeEdit(
            kind: TimeKind.freezeFrame,
            hold: Duration(seconds: 1),
          ),
          start: seconds(2),
          end: seconds(2) + ms * 500,
        ),
        isTrue,
      );
      final freeze = c.timelineSpan(c.selected!);
      final range = c.timeInsertionRange(
        TimeKind.speedUp,
        freeze.start + ms * 400,
      );
      expect(range.start, seconds(2) + ms * 500);
      expect(c.timeConflict(range.start, range.end), isNull);
      await c.flush();
    },
  );

  test('a time edit added after its preview starts right after it', () async {
    final c = controller();
    await c.open(first);
    final slow = c.timeInsertionRange(TimeKind.slowMotion, seconds(3));
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: slow.start,
        end: slow.end,
      ),
      isTrue,
    );
    final bar = c.timelineSpan(c.selected!);
    expect(bar.end, const Duration(milliseconds: 5500));
    // A finished preview parks on the start of the edit's last frame.
    final map = c.timeMap;
    final clock = PlaybackClock(map, 30);
    final parked =
        map.start +
        clock.timeAt(
          clock.indexAt(bar.end - map.start - const Duration(microseconds: 1)),
        );
    expect(bar.end - parked, lessThanOrEqualTo(c.framePeriod));
    final next = c.timeInsertionRange(TimeKind.speedUp, parked);
    expect(next.start, slow.end);
    expect(c.timeConflict(next.start, next.end), isNull);
    // Two frames before the end the playhead is still inside the edit.
    final inside = c.timeInsertionRange(
      TimeKind.speedUp,
      bar.end - c.framePeriod * 2,
    );
    expect(c.timeConflict(inside.start, inside.end), c.selected);
    await c.flush();
  });

  test(
    'Speed & Time added at the end of the cut fits before the end',
    () async {
      final c = controller();
      await c.open(first);
      final range = c.timeInsertionRange(
        TimeKind.slowMotion,
        c.timeMap.timelineEnd,
      );
      expect(range, (
        start: seconds(10) - TimeKind.slowMotion.duration,
        end: seconds(10),
      ));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.speedUp),
          start: const Duration(milliseconds: 9000),
          end: const Duration(milliseconds: 9500),
        ),
        isTrue,
      );
      // The last frame of the result also counts as the end. The new edit
      // uses the free footage after the previous edit.
      final last = c.timeMap.timelineEnd - const Duration(milliseconds: 20);
      expect(c.timeInsertionRange(TimeKind.slowMotion, last), (
        start: const Duration(milliseconds: 9500),
        end: seconds(10),
      ));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: const Duration(milliseconds: 9500),
          end: seconds(10),
        ),
        isTrue,
      );
      // Without free footage the edit is still reported as a conflict.
      final full = c.timeInsertionRange(
        TimeKind.slowMotion,
        c.timeMap.timelineEnd,
      );
      expect(c.timeConflict(full.start, full.end), isNotNull);
      await c.flush();
    },
  );

  test('a censor beep stretched by a later edit stays valid', () async {
    final c = controller();
    await c.open(first);
    c.add(start: seconds(4), end: seconds(5), text: 'Word', outputTime: true);
    final word = c.selected!;
    c.addSound(
      id: SoundSource.censorId,
      label: 'Censor beep',
      start: seconds(4),
      end: seconds(5),
      duration: seconds(1),
      outputTime: true,
    );
    final beep = c.selected!;
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: const Duration(milliseconds: 3800),
        end: const Duration(milliseconds: 5050),
      ),
      isTrue,
    );
    Caption find(Caption layer) =>
        c.layers.singleWhere((l) => l.id == layer.id);
    final movedWord = find(word);
    final movedBeep = find(beep);
    expect(movedWord.start, const Duration(milliseconds: 4200));
    expect(movedWord.end, const Duration(milliseconds: 6200));
    expect((movedBeep.start, movedBeep.end), (movedWord.start, movedWord.end));
    expect(movedBeep.validSound, isTrue);
    expect(movedBeep.soundDuration, seconds(2));
    c.undo();
    expect(find(beep), beep);
    c.redo();
    expect(find(beep), movedBeep);
    final layers = c.layers;
    await c.open(null);
    await c.open(first);
    expect(c.loadState, ProjectLoadState.loaded);
    expect(c.layers, layers);
    expect(errors, isEmpty);
  });

  test(
    'layers added before any time edit keep following their footage',
    () async {
      final c = controller();
      await c.open(first);
      c.add(
        start: seconds(4),
        end: seconds(6),
        text: 'Title',
        outputTime: true,
      );
      final title = c.selected!;
      c.addSound(
        id: 'pop',
        label: 'Pop',
        start: seconds(5),
        end: const Duration(milliseconds: 5500),
        duration: const Duration(milliseconds: 500),
        outputTime: true,
      );
      final pop = c.selected!;
      Caption find(Caption layer) =>
          c.layers.singleWhere((l) => l.id == layer.id);
      // Without time edits the result clock equals the recording clock,
      // so trimming the cut leaves both layers on the same footage.
      c.setFraming(start: seconds(2), end: seconds(8), crop: null);
      expect(find(title), title);
      expect(find(pop), pop);
      expect(c.timeMap.timelineSource(title.start), seconds(4));
      // A slow motion before them moves both with the footage.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: seconds(3),
          end: const Duration(milliseconds: 3500),
        ),
        isTrue,
      );
      expect(find(title).start, const Duration(milliseconds: 4500));
      expect(find(title).end, const Duration(milliseconds: 6500));
      expect(find(pop).start, const Duration(milliseconds: 5500));
      // Moving the cut start keeps them on the same footage.
      c.setFraming(start: seconds(1), end: seconds(8), crop: null);
      expect(find(title).start, const Duration(milliseconds: 4500));
      expect(c.timeMap.timelineSource(find(title).start), seconds(4));
      await c.flush();
    },
  );

  test(
    'output overlays can occupy a pause past the source end and reopen',
    () async {
      final c = controller();
      await c.open(first);
      c.addTime(
        timing: TimeEdit(kind: TimeKind.pause, hold: seconds(5)),
        start: seconds(8),
        end: seconds(9),
      );
      expect(c.duration, seconds(10));
      expect(c.timelineDuration, seconds(15));
      c.add(
        start: seconds(11),
        end: seconds(12),
        text: 'Wait',
        outputTime: true,
      );
      final title = c.selected!;
      expect(title.outputTime, isTrue);
      expect(title.start, seconds(11));
      expect(title.end, seconds(12));
      c.addSound(
        id: 'pop',
        label: 'Pop',
        start: seconds(12),
        end: seconds(15),
        duration: seconds(2),
        outputTime: true,
      );
      final cue = c.selected!;
      expect(cue.outputTime, isTrue);
      expect(cue.end, seconds(14));
      c.update(cue.copyWith(start: seconds(13), end: seconds(15)));
      expect(c.selected!.end, seconds(15));
      final layers = c.layers;
      await c.open(null);
      await c.open(first);
      expect(c.loadState, ProjectLoadState.loaded);
      expect(c.layers, layers);
      expect(c.timelineDuration, seconds(15));
      expect(errors, isEmpty);
    },
  );

  test(
    'moving one play of a repeated caption moves every play as one layer',
    () async {
      final c = controller();
      await c.open(first);
      // A caption saved on the recording clock appears in every play.
      c.add(start: seconds(3), end: seconds(4), text: 'Replay');
      final title = c.selected!;
      c.addTime(
        timing: const TimeEdit(kind: TimeKind.replay, repeats: 3),
        start: seconds(2),
        end: seconds(5),
      );
      final replay = c.selected!;
      c.select(title.id, spanIndex: 1);
      c.select(title.id);
      expect(c.selectedSpanIndex, 1);
      List<int> plays() => [
        for (final span in c.timeMap.timelineSpans(c.selected!))
          span.start.inSeconds,
      ];
      expect(plays(), [3, 6, 9]);
      c.update(
        title.copyWith(start: seconds(7), end: seconds(8), outputTime: true),
        spanIndex: 1,
      );
      expect(c.layers.where((l) => l.isText), [c.selected]);
      expect(c.selected!.id, title.id);
      expect(c.selected!.outputTime, isFalse);
      expect(c.selected!.start, seconds(4));
      expect(c.selected!.end, seconds(5));
      expect(c.selectedSpanIndex, 1);
      expect(plays(), [4, 7, 10]);
      expect(c.timelineSpan(c.selected!).start, seconds(7));

      // Fewer plays take the caption's last appearance with them.
      c.select(replay.id);
      c.update(replay.copyWith(timing: replay.timing!.copyWith(repeats: 2)));
      final visible = [
        for (final layer in c.timeMap.project(c.layers))
          if (layer.isText) layer.start.inSeconds,
      ];
      expect(visible, [4, 7]);
      c.undo();
      c.undo();
      expect(c.layers.where((l) => l.isText), [title]);
      await c.flush();
    },
  );

  test('trimming one play of a repeated sound trims every play', () async {
    final c = controller();
    await c.open(first);
    c.addSound(
      id: 'pop',
      label: 'Pop',
      start: seconds(3),
      end: seconds(4),
      duration: seconds(2),
    );
    final cue = c.selected!;
    c.addTime(
      timing: const TimeEdit(kind: TimeKind.replay, repeats: 3),
      start: seconds(2),
      end: seconds(5),
    );
    c.select(cue.id, spanIndex: 1);
    final play = c.timelineSpan(c.selected!);
    expect(play.start, seconds(6));
    // The sound panel keeps the start and changes the sample window.
    c.update(
      play
          .trimTo(play.start, play.start + const Duration(milliseconds: 500))
          .copyWith(
            soundOffset: const Duration(milliseconds: 200),
            outputTime: true,
          ),
    );
    final trimmed = c.selected!;
    expect(c.layers.where((l) => l.isSound), [trimmed]);
    expect(trimmed.outputTime, isFalse);
    expect(trimmed.start, seconds(3));
    expect(trimmed.end, const Duration(milliseconds: 3500));
    expect(trimmed.soundOffset, const Duration(milliseconds: 200));
    expect(
      [for (final span in c.timeMap.timelineSpans(trimmed)) span.start],
      [seconds(3), seconds(6), seconds(9)],
    );
    await c.flush();
  });

  test(
    'a repeated caption follows the bar dragged in a backward play',
    () async {
      final c = controller();
      await c.open(first);
      c.add(
        start: seconds(3),
        end: const Duration(milliseconds: 3500),
        text: 'Back',
      );
      final title = c.selected!;
      // Forward 2-4 s, backward 4-6 s and forward again 6-8 s on the ruler.
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.boomerang),
        start: seconds(2),
        end: seconds(4),
      );
      c.select(title.id, spanIndex: 1);
      final backward = c.timelineSpan(c.selected!);
      expect(backward.start, const Duration(milliseconds: 4500));
      expect(backward.end, seconds(5));
      const step = Duration(milliseconds: 250);
      c.update(
        backward.copyWith(
          start: backward.start + step,
          end: backward.end + step,
          outputTime: true,
        ),
      );
      final moved = c.selected!;
      expect(c.layers.where((l) => l.isText), [moved]);
      expect(moved.outputTime, isFalse);
      // The backward play shows the end of the interval first.
      expect(moved.start, const Duration(milliseconds: 2750));
      expect(moved.end, const Duration(milliseconds: 3250));
      final bars = c.timeMap.timelineSpans(moved);
      expect(bars, hasLength(3));
      expect(
        (bars[1].start - backward.start - step).inMicroseconds.abs(),
        lessThanOrEqualTo(1),
      );
      expect(
        (bars[1].end - backward.end - step).inMicroseconds.abs(),
        lessThanOrEqualTo(1),
      );
      expect(bars.first.start, const Duration(milliseconds: 2750));
      await c.flush();
    },
  );

  test(
    'moving or retiming a Time preset member keeps it in the reaction',
    () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addPreset('Instant Replay', [
          Caption(
            id: 1,
            text: 'Replay',
            timing: const TimeEdit(kind: TimeKind.replay),
            start: seconds(2),
            end: seconds(4),
          ),
          Caption(
            id: 2,
            text: 'REPLAY',
            start: seconds(3),
            end: const Duration(milliseconds: 3500),
          ),
        ]),
        isTrue,
      );
      final replay = c.layers.singleWhere((l) => l.isTime);
      final title = c.layers.singleWhere((l) => l.isText);
      c.select(title.id);
      // The title sits halfway through the reaction, at the second play.
      final bar = c.timelineSpan(c.selected!);
      expect(bar.start, seconds(4));
      expect(bar.end, seconds(5));
      const nudge = Duration(milliseconds: 500);
      c.update(
        bar.copyWith(
          start: bar.start + nudge,
          end: bar.end + nudge,
          outputTime: true,
        ),
      );
      expect(c.selected!.outputTime, isFalse);
      expect(c.selected!.groupId, title.groupId);
      expect(c.selected!.start, const Duration(milliseconds: 3250));
      expect(c.timelineSpan(c.selected!).start, bar.start + nudge);
      expect(c.timelineSpan(c.selected!).end, bar.end + nudge);

      // Typing a start trims the bar where it was typed.
      final moved = c.timelineSpan(c.selected!);
      c.update(moved.trimTo(seconds(5), moved.end).copyWith(outputTime: true));
      expect(c.selected!.outputTime, isFalse);
      expect(c.timelineSpan(c.selected!).start, seconds(5));
      expect(c.timelineSpan(c.selected!).end, moved.end);

      // The member still spreads with the reaction when it gets longer.
      final before = c.selected!;
      c.select(replay.id);
      c.update(replay.copyWith(timing: replay.timing!.copyWith(repeats: 3)));
      final after = c.timeMap.timelineSpans(
        c.layers.singleWhere((l) => l.id == title.id),
      );
      expect(after.single.start, seconds(2) + seconds(6) * .75);
      expect(c.layers.singleWhere((l) => l.id == title.id), before);
      await c.flush();
    },
  );

  test('layers on the video clock follow the footage when an uncut clip is trimmed', () async {
    final c = controller();
    await c.open(first);
    c.add(start: seconds(3), end: seconds(4), text: 'Clutch', outputTime: true);
    final title = c.selected!;
    expect(c.timeMap.plan, isNull);
    void expectSameFootage() {
      final layer = c.layers.singleWhere((l) => l.id == title.id);
      expect(c.timeMap.timelineSource(layer.start), seconds(3));
      expect(c.timeMap.timelineSource(layer.end), seconds(4));
    }

    for (final (start, end) in [(2, 8), (0, 6), (0, 10)]) {
      c.setFraming(start: seconds(start), end: seconds(end), crop: null);
      expect(c.layers.singleWhere((l) => l.id == title.id), title);
      expectSameFootage();
    }
    // The same holds once a later slow motion stretches the result.
    c.addTime(
      timing: TimeEdit.defaults(TimeKind.slowMotion),
      start: seconds(6),
      end: seconds(7),
    );
    for (final (start, end) in [(2, 10), (1, 9), (0, 10)]) {
      c.setFraming(start: seconds(start), end: seconds(end), crop: null);
      expectSameFootage();
    }
    await c.flush();
  });

  test('a caption reacts to a later Replay the same way with or without other edits', () async {
    Future<List<(Duration, Duration)>> bars({required bool earlier}) async {
      final c = controller();
      await c.open(earlier ? second : first);
      if (earlier) {
        expect(
          c.addTime(
            timing: TimeEdit.defaults(TimeKind.speedUp),
            start: seconds(8),
            end: seconds(10),
          ),
          isTrue,
        );
      }
      c.add(
        start: seconds(3),
        end: seconds(5),
        text: 'No way',
        outputTime: true,
      );
      final title = c.selected!;
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: const Duration(milliseconds: 2500),
          end: const Duration(milliseconds: 3400),
        ),
        isTrue,
      );
      final result = [
        for (final span in c.timeMap.timelineSpans(
          c.layers.singleWhere((l) => l.id == title.id),
        ))
          (span.start, span.end),
      ];
      await c.flush();
      return result;
    }

    final alone = await bars(earlier: false);
    expect(alone, [(seconds(3), const Duration(milliseconds: 5900))]);
    expect(await bars(earlier: true), alone);
  });

  test('a visual preset moves as a group inside the expanded result', () async {
    final c = controller();
    await c.open(first);
    c.addTime(
      timing: TimeEdit(kind: TimeKind.pause, hold: seconds(5)),
      start: seconds(8),
      end: seconds(9),
    );
    expect(
      c.addPreset('Hold', [
        Caption(id: 1, text: 'Title', start: seconds(10), end: seconds(11)),
        sound.copyWith(start: seconds(11), end: seconds(13)),
      ], outputTime: true),
      isTrue,
    );
    expect(c.timelineGroupStart, seconds(10));
    expect(c.timelineGroupEnd, seconds(13));
    expect(c.selectedGroup.every((layer) => layer.outputTime), isTrue);
    expect(c.moveGroup(seconds(11), timeline: true), isTrue);
    expect(c.timelineGroupStart, seconds(11));
    expect(c.timelineGroupEnd, seconds(14));
    c.undo();
    expect(c.timelineGroupStart, seconds(10));
    await c.flush();
  });

  test(
    'resizing a pause ripples later overlays without moving cues inside it',
    () async {
      final c = controller();
      await c.open(first);
      c.addTime(
        timing: TimeEdit(kind: TimeKind.pause, hold: seconds(3)),
        start: seconds(2),
        end: seconds(3),
      );
      final pause = c.selected!;
      for (final start in [1, 3, 5, 11]) {
        c.add(
          start: seconds(start),
          end: seconds(start + 1),
          text: 'Title $start',
          outputTime: true,
        );
      }
      final initial = c.layers;
      c.select(pause.id);
      c.beginGesture();
      void resize(Duration hold) =>
          c.update(pause.copyWith(timing: pause.timing!.copyWith(hold: hold)));
      resize(const Duration(milliseconds: 250));
      resize(seconds(5));
      c.endGesture();
      expect(c.timelineDuration, seconds(15));
      final titles = c.layers.where((l) => l.isText);
      expect(titles.map((l) => l.start.inSeconds), [1, 3, 7, 13]);
      expect(titles.map((l) => l.end.inSeconds), [2, 4, 8, 14]);
      c.undo();
      expect(c.layers, initial);
      c.redo();
      final resized = c.layers;
      c.update(c.selected!.copyWith(bypassed: true));
      expect(c.timelineDuration, seconds(10));
      expect(c.layers.last.end, seconds(9));
      c.undo();
      expect(c.layers, resized);
      c.remove();
      expect(c.layers.last.end, seconds(9));
      c.undo();
      expect(c.layers, resized);
      c.setFraming(start: seconds(4), end: seconds(10), crop: null);
      expect(c.layers.last.end, seconds(9));
      c.undo();
      expect(c.layers, resized);
      await c.flush();
    },
  );

  test(
    'a temporarily disabled pause keeps overlay offsets across reopen',
    () async {
      final c = controller();
      await c.open(first);
      c.addTime(
        timing: TimeEdit(kind: TimeKind.pause, hold: seconds(4)),
        start: seconds(4),
        end: seconds(5),
      );
      final pause = c.selected!;
      c.add(
        start: seconds(5),
        end: seconds(6),
        text: 'Inside',
        outputTime: true,
      );
      final original = c.layers;
      c.select(pause.id);
      c.update(pause.copyWith(bypassed: true));
      await c.open(null);
      await c.open(first);
      c.select(pause.id);
      c.update(pause);
      expect(c.layers, original);
      c.setFraming(start: seconds(6), end: seconds(10), crop: null);
      c.setFraming(start: Duration.zero, end: seconds(10), crop: null);
      expect(c.layers, original);
      await c.flush();
    },
  );

  test(
    'selecting a group header selects the group until a member is chosen',
    () async {
      final c = controller();
      await c.open(first);
      c.add(start: seconds(1), end: seconds(2), text: 'First');
      c.add(start: seconds(2), end: seconds(3), text: 'Second');
      final ids = {for (final layer in c.layers) layer.id};
      expect(c.groupLayers(ids, 'Combo'), isTrue);
      expect(c.groupSelected, isFalse);
      final leader = c.layers.first;
      c.selectGroup(leader.id);
      expect(c.groupSelected, isTrue);
      expect(c.selected, leader);
      c.select(leader.id);
      expect(c.groupSelected, isFalse);
      c.selectGroup(leader.id);
      c.removeGroup();
      expect(c.layers, isEmpty);
      c.undo();
      expect(c.groupSelected, isTrue, reason: 'Undo restores the group');
      c.add(start: seconds(4), end: seconds(5), text: 'Alone');
      expect(c.groupSelected, isFalse);
      await c.flush();
    },
  );

  test(
    'deleting a layer selects nothing and dissolves a group of one',
    () async {
      final c = controller();
      await c.open(first);
      c.add(start: seconds(1), end: seconds(2), text: 'Keep');
      c.add(start: seconds(2), end: seconds(3), text: 'Drop');
      final drop = c.selected!;
      expect(c.groupLayers({for (final l in c.layers) l.id}, 'Pair'), isTrue);
      c.select(drop.id);
      c.remove();
      expect(c.selected, isNull);
      expect(c.layers.single.text, 'Keep');
      expect(c.layers.single.groupId, isNull);
      c.undo();
      expect(c.layers.every((l) => l.groupName == 'Pair'), isTrue);
      expect(c.selected!.id, drop.id);
      await c.flush();
    },
  );

  test(
    'duplicating a timed group places the copy after it in one step',
    () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: seconds(2),
          end: seconds(3),
        ),
        isTrue,
      );
      final replay = c.selected!;
      // A title added in the editor is on the video clock (D2). Grouping
      // keeps it one layer, so the group has two members.
      c.add(
        start: seconds(2),
        end: seconds(3),
        text: 'REPLAY',
        outputTime: true,
      );
      expect(c.groupLayers({replay.id, c.selected!.id}, 'Replay'), isTrue);
      c.selectGroup(replay.id);
      final before = c.layers;
      expect(c.canDuplicateGroup, isTrue);
      expect(c.duplicateGroup(), isTrue);
      expect(c.layers, hasLength(4));
      expect(c.groupSelected, isTrue);
      final copy = c.selectedGroup;
      expect(copy.map((l) => l.text).toSet(), {replay.text, 'REPLAY'});
      expect(copy.first.groupId, isNot(replay.groupId));
      final edit = copy.singleWhere((l) => l.isTime);
      expect(edit.start, greaterThanOrEqualTo(replay.end));
      expect(Caption.validTimeTrack(c.layers), isTrue);
      c.undo();
      expect(c.layers, before);
      await c.flush();
    },
  );

  test('checked layers drop out when they are grouped or removed', () async {
    final c = controller();
    await c.open(first);
    for (final text in ['A', 'B', 'C']) {
      c.add(start: seconds(1), end: seconds(2), text: text);
    }
    final [a, b, cc] = c.layers;
    c.toggleChecked(a.id);
    c.toggleChecked(b.id);
    c.toggleChecked(cc.id);
    c.toggleChecked(cc.id);
    expect(c.checked, {a.id, b.id});
    c.select(b.id);
    c.remove();
    expect(c.checked, {a.id});
    c.undo();
    expect(c.checked, {a.id});
    expect(c.groupLayers({b.id, cc.id}, 'Pair'), isTrue);
    c.toggleChecked(b.id);
    expect(c.checked, {a.id}, reason: 'Grouped layers cannot be checked');
    c.clearChecked();
    expect(c.checked, isEmpty);
    await c.flush();
  });

  test('moving a mixed group moves its pause and title exactly once', () async {
    final c = controller();
    await c.open(first);
    c.addTime(
      timing: TimeEdit(kind: TimeKind.pause, hold: seconds(4)),
      start: seconds(4),
      end: seconds(5),
    );
    final pause = c.selected!;
    c.add(start: seconds(5), end: seconds(6), text: 'Inside', outputTime: true);
    expect(c.groupLayers({pause.id, c.selected!.id}, 'Moment'), isTrue);
    expect(c.selectedGroup, hasLength(2));
    expect(c.moveGroup(seconds(5), timeline: true), isTrue);
    expect(c.timelineGroupStart, seconds(5));
    expect(c.timelineGroupEnd, seconds(9));
    expect(c.layers.last.start, seconds(6));
    expect(c.renameGroup('Hold'), isTrue);
    expect(c.selectedGroup.map((l) => l.groupName), ['Hold', 'Hold']);
    c.ungroup();
    expect(c.layers.every((l) => l.groupId == null), isTrue);
    await c.flush();
  });

  for (final (kind, plays) in [
    (TimeKind.replay, 2),
    (TimeKind.boomerang, 3),
    (TimeKind.stutter, 4),
  ]) {
    test(
      'moving a reaction that repeats in ${kind.label} keeps one copy of each member',
      () async {
        final c = controller();
        await c.open(first);
        const ms = Duration(milliseconds: 1);
        // Inserted on the recording clock, before the repeat existed.
        expect(
          c.addPreset('Bruh', [
            Caption(id: 1, text: 'BRUH', start: ms * 2000, end: ms * 2500),
            Caption(id: 2, text: 'Zoom', start: ms * 2500, end: ms * 3000),
          ]),
          isTrue,
        );
        final member = c.selected!;
        expect(
          c.addTime(
            timing: TimeEdit.defaults(kind),
            start: seconds(2),
            end: seconds(3),
          ),
          isTrue,
        );
        final repeat = c.selected!;
        c.select(member.id);
        final ids = c.layers.map((l) => l.id).toSet();
        int appearances(String text) => [
          for (final layer in c.timeMap.project(c.layers))
            if (layer.text == text) layer,
        ].length;
        expect(appearances('BRUH'), plays);

        // A one-frame nudge moves every appearance together.
        final start = c.timelineGroupStart!;
        expect(c.moveGroup(start + ms * 200, timeline: true), isTrue);
        expect(c.selectedGroup, hasLength(2));
        expect(c.layers.map((l) => l.id).toSet(), ids);
        expect(c.selectedGroup.every((l) => !l.outputTime), isTrue);
        expect(c.timelineGroupStart, start + ms * 200);
        expect(appearances('BRUH'), plays);

        // Moved after the repeat, the reaction plays once.
        final after = c.timeMap.timelineSpans(repeat).single.end;
        expect(c.moveGroup(after + seconds(1), timeline: true), isTrue);
        expect(c.timelineGroupStart, after + seconds(1));
        expect(appearances('BRUH'), 1);
        expect(c.layers.map((l) => l.id).toSet(), ids);

        // Deleting the repeat leaves one copy of each member.
        c.undo();
        c.select(repeat.id);
        c.remove();
        final titles = [
          for (final layer in c.layers)
            if (layer.text == 'BRUH') (layer.start, layer.end),
        ];
        expect(titles, [(ms * 2200, ms * 2700)]);
        await c.flush();
      },
    );
  }

  test('a dragged group stops flush against the next time edit, a typed start is rejected', () async {
    final c = controller();
    await c.open(first);
    expect(
      c.addPreset('Combo', [
        timed(2, 3),
        Caption(id: 2, text: 'Headline', start: seconds(2), end: seconds(3)),
      ]),
      isTrue,
    );
    final member = c.selected!;
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: seconds(5),
        end: seconds(6),
      ),
      isTrue,
    );
    final slow = c.selected!;
    c.select(member.id);
    Caption reverse() =>
        c.layers.singleWhere((l) => l.isTime && l.groupId != null);
    final blocked = <Caption>[];
    expect(
      c.moveGroup(seconds(5), timeline: true, onConflict: blocked.add),
      isFalse,
    );
    expect(blocked, [slow]);
    expect(reverse().start, seconds(2));

    blocked.clear();
    for (final at in [4, 6, 8, 10]) {
      expect(
        c.moveGroup(
          seconds(at),
          timeline: true,
          stopAtEdits: true,
          onConflict: blocked.add,
        ),
        isTrue,
      );
      expect(reverse().start, seconds(4));
      expect(reverse().end, slow.start);
    }
    expect(blocked, [slow, slow, slow]);
    expect(c.timelineGroupStart, seconds(4));
    expect(
      c.moveGroup(Duration.zero, timeline: true, stopAtEdits: true),
      isTrue,
    );
    expect(reverse().start, Duration.zero);
    await c.flush();
  });

  test(
    'a cue in the second replay pass stays there when an earlier edit changes',
    () async {
      final c = controller();
      await c.open(first);
      c.addTime(
        timing: const TimeEdit(kind: TimeKind.replay),
        start: seconds(4),
        end: seconds(6),
      );
      final replay = c.selected!;
      c.addSound(
        id: 'cue',
        label: 'Cue',
        duration: seconds(1),
        start: seconds(7),
        end: seconds(8),
        outputTime: true,
      );
      c.select(replay.id);
      c.update(replay.copyWith(timing: replay.timing!.copyWith(repeats: 4)));
      expect(c.layers.last.start, seconds(7));
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: seconds(1),
        end: seconds(3),
      );
      expect(c.layers.last.start, seconds(9));
      expect(c.layers.last.end, seconds(10));
      c.update(
        c.selected!.copyWith(timing: TimeEdit.defaults(TimeKind.speedUp)),
      );
      expect(c.layers.last.start, seconds(6));
      expect(c.layers.last.end, seconds(7));
      await c.flush();
    },
  );

  test('a mixed group cannot strand its title beyond the result by leaving the cut', () async {
    final c = controller();
    await c.open(first);
    c.setFraming(start: Duration.zero, end: seconds(8), crop: null);
    c.addTime(
      timing: TimeEdit(kind: TimeKind.pause, hold: seconds(5)),
      start: seconds(6),
      end: seconds(7),
    );
    final pause = c.selected!;
    c.add(
      start: seconds(10),
      end: seconds(11),
      text: 'Inside',
      outputTime: true,
    );
    expect(c.groupLayers({pause.id, c.selected!.id}, 'Moment'), isTrue);
    final initial = c.layers;
    expect(c.moveGroup(seconds(8), timeline: true), isFalse);
    expect(c.layers, initial);
    await c.flush();
  });

  test(
    'the time track is chronological and disjoint, including bypassed edits',
    () async {
      final c = controller();
      await c.open(first);
      insert(c);
      final text = c.selected!;
      expect(
        c.addTime(timing: reverse, start: seconds(4), end: seconds(6)),
        isTrue,
      );
      c.update(c.selected!.copyWith(bypassed: true));
      final later = c.selected!;
      expect(c.fitsTime(seconds(4), seconds(6)), isFalse);
      expect(c.fitsTime(seconds(4), seconds(6), exceptId: later.id), isTrue);
      for (final (from, to) in [
        (3, 5),
        (5, 8),
        (2, 9),
        (6, 6),
        (6, 11),
        (-1, 1),
      ]) {
        expect(
          c.addTime(timing: reverse, start: seconds(from), end: seconds(to)),
          isFalse,
        );
      }
      expect(
        c.addTime(timing: reverse, start: seconds(2), end: seconds(4)),
        isTrue,
      );
      final earlier = c.selected!;
      expect(c.layers, [earlier, later, text]);
      expect(c.canMoveForward || c.canMoveBackward, isFalse);
      c.update(earlier.copyWith(end: seconds(5)));
      expect(c.selected, earlier);
      c.update(earlier.copyWith(start: seconds(7), end: seconds(9)));
      expect(c.layers.first, later);
      c.undo();
      expect(c.layers, [earlier, later, text]);
      await c.open(null);
      await c.open(first);
      expect(c.loadState, ProjectLoadState.loaded);
      expect(c.layers, [earlier, later, text]);
      expect(errors, isEmpty);
    },
  );

  test(
    'duplicate prefers the next adjacent gap and never shortens a time edit',
    () async {
      final c = controller();
      await c.open(first);
      c.addTime(timing: reverse, start: seconds(3), end: seconds(6));
      final original = c.selected!;
      c.duplicate();
      expect(c.selected!.start, seconds(6));
      expect(c.selected!.end, seconds(9));
      c.select(original.id);
      c.duplicate();
      expect(c.selected!.start, Duration.zero);
      expect(c.selected!.end, seconds(3));
      expect(c.canDuplicate, isFalse);
      c.duplicate();
      expect(c.layers, hasLength(3));
      c.undo();
      expect(c.layers, hasLength(2));
      expect(c.canDuplicate, isTrue);
      await c.flush();
    },
  );

  test('a duplicated time edit prefers a free slot inside the cut', () async {
    final c = controller();
    await c.open(first);
    c.setFraming(start: seconds(2), end: seconds(6), crop: null);
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: seconds(5),
        end: seconds(6),
      ),
      isTrue,
    );
    final original = c.selected!;
    final before = c.timeMap.duration;
    final copy = c.duplicate()!;
    expect(c.selected, copy);
    expect((copy.start, copy.end), (seconds(4), seconds(5)));
    expect(c.timeMap.duration, greaterThan(before));
    // Fill the rest of the cut. Only then does a copy go outside it.
    c.duplicate();
    c.duplicate();
    expect(c.layers.where((l) => l.isTime), hasLength(4));
    c.select(original.id);
    final outside = c.duplicate()!;
    expect((outside.start, outside.end), (seconds(6), seconds(7)));
    expect(c.timeMap.includes(outside), isFalse);
    await c.flush();
  });

  test('a duplicated sound or effect plays next to the original', () async {
    final c = controller();
    await c.open(first);
    c.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(3),
      end: seconds(4),
      duration: seconds(1),
    );
    final cue = c.selected!;
    final copy = c.duplicate()!;
    expect(c.selected, copy);
    expect(copy, cue.copyWith(id: copy.id, start: seconds(4), end: seconds(5)));
    // No room after an effect at the end, so the copy goes before it.
    c.add(
      start: seconds(8),
      end: seconds(10),
      effect: EffectKind.punchZoom,
      outputTime: true,
    );
    final zoom = c.selected!;
    expect(
      c.duplicate(),
      zoom.copyWith(id: c.selected!.id, start: seconds(6), end: seconds(8)),
    );

    // The copy stays inside the trimmed video.
    final trimmed = controller();
    await trimmed.open(second);
    trimmed.setFraming(start: seconds(2), end: seconds(7), crop: null);
    trimmed.add(
      start: seconds(5),
      end: seconds(7),
      effect: EffectKind.shake,
      outputTime: true,
    );
    final shake = trimmed.duplicate()!;
    expect((shake.start, shake.end), (seconds(3), seconds(5)));
    // An effect as long as the cut has no free place beside it.
    trimmed.add(
      start: seconds(2),
      end: seconds(7),
      effect: EffectKind.blackAndWhite,
      outputTime: true,
    );
    final mono = trimmed.selected!;
    expect(trimmed.duplicate(), mono.copyWith(id: trimmed.selected!.id));
    await c.flush();
    await trimmed.flush();
  });

  test('preset insertion and moves either fit all time edits or leave the group unchanged', () async {
    final c = controller();
    await c.open(first);
    c.addTime(timing: reverse, start: seconds(4), end: seconds(5));
    final previous = c.layers;
    expect(c.addPreset('Internal', [timed(1, 3), timed(2, 4), sound]), isFalse);
    expect(c.addPreset('External', [sound, timed(3, 5)]), isFalse);
    expect(c.layers, same(previous));
    expect(c.addPreset('Pair', [timed(0, 1), timed(2, 3), sound]), isTrue);
    final grouped = c.layers;
    expect(c.moveGroup(seconds(2)), isFalse);
    expect(c.layers, same(grouped));
    expect(c.moveGroup(seconds(5)), isTrue);
    expect(c.layers.first, previous.single);
    expect(c.selectedGroup.last.end, seconds(9));
    c.undo();
    expect(c.layers, grouped);
    c.undo();
    expect(c.layers, previous);
    await c.flush();
  });

  test('sound data and preset membership survive a strict JSON round trip', () {
    final imported = sound.copyWith(
      soundId: 'file-${'a' * 64}',
      muted: true,
      groupId: 5,
      groupName: 'Reaction',
    );
    expect(imported.isSound, isTrue);
    expect(imported.isText, isFalse);
    expect(imported.isForeground, isFalse);
    expect(imported.hasContent, isFalse);
    expect(imported.visibleAt(imported.end), isFalse);
    final json = imported.toJson();
    final restored = Caption.fromJson(json);
    expect(restored, imported);
    expect(restored.hashCode, imported.hashCode);
    expect(restored.copyWith(clearGroup: true), isNot(imported));
    expect(restored.copyWith(muted: false), isNot(imported));
    expect(restored.copyWith(duck: 0), isNot(imported));
    expect(restored.copyWith(gain: 0), isNot(imported));
    for (final invalid in [
      {'soundId': '../file'},
      {'soundId': 'file-123'},
      {'soundDurationUs': 0},
      {'soundOffsetUs': -1},
      {'soundOffsetUs': 1000001},
      {'gain': 2.01},
      {'duck': -1},
      {'duck': double.nan},
      {'fadeInUs': 2000001},
      {'fadeOutUs': -1},
      {'muted': 'yes'},
      {'effect': 'shake'},
      {'stickerId': 'heart'},
      {'groupName': '   '},
      {'groupId': 0},
    ]) {
      expect(
        () => Caption.fromJson({...json, ...invalid}),
        throwsFormatException,
      );
    }
  });

  test('a stretched beep survives reopening and preset placement', () async {
    final c = controller();
    await c.open(first);
    c.addSound(
      id: 'censor',
      label: 'Censor beep',
      start: seconds(2),
      end: seconds(3),
      duration: seconds(1),
    );
    c.update(c.selected!.trimTo(seconds(1), seconds(9)));
    final beep = c.selected!;
    expect(beep.end - beep.start, seconds(8));
    await c.open(null);
    await c.open(first);
    expect(c.layers.single, beep);
    expect(c.addPreset('Long beep', [beep]), isTrue);
    expect(c.selected!.end - c.selected!.start, seconds(8));
    await c.flush();
  });

  test(
    'audio is independent of foreground order, deduplicated and saved',
    () async {
      final loaded = <Set<String>>[];
      final c = CaptionController(
        store: store,
        loadSounds: (ids) async => loaded.add(ids),
      );
      addTearDown(c.dispose);
      await c.open(first);
      insert(c);
      final text = c.selected!;
      c.addSound(
        id: 'pop',
        label: 'Pop',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 10),
        duration: const Duration(seconds: 3),
      );
      final added = c.selected!;
      expect(added.end, const Duration(seconds: 5));
      expect((added.gain, added.duck, added.muted), (1, .45, false));
      c.update(added.copyWith(soundOffset: const Duration(milliseconds: 1)));
      expect(c.selected, added);
      c.update(sound.copyWith(id: added.id));
      final adjusted = c.selected!;
      expect(adjusted.gain, 1.75);
      c.duplicate();
      final copy = c.selected!;
      // The copy plays right after the cue instead of doubling its volume.
      expect(
        copy,
        adjusted.copyWith(
          id: copy.id,
          start: adjusted.end,
          end: adjusted.end * 2 - adjusted.start,
        ),
      );
      c.add(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        effect: EffectKind.impact,
      );
      final effect = c.selected!;
      c.select(copy.id);
      expect(c.canMoveForward || c.canMoveBackward, isFalse);
      c.moveForward();
      c.moveBackward();
      c.select(text.id);
      expect(c.canMoveBackward, isFalse);
      c.moveBackward();
      final saved = [effect, adjusted, copy, text];
      expect(c.layers, saved);
      await c.open(null);
      await c.open(first);
      expect(c.loadState, ProjectLoadState.loaded);
      expect(c.layers, saved);
      expect(loaded, [
        {'pop'},
      ]);
    },
  );

  test('grouping preserves track order, timing and selection', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final text = c.selected!;
    c.add(start: seconds(1), end: seconds(2), stickerId: 'heart');
    final sticker = c.selected!;
    c.addSound(
      id: 'pop',
      label: 'Pop',
      start: seconds(3),
      end: seconds(5),
      duration: seconds(3),
    );
    final pop = c.selected!;
    c.select(text.id);
    final before = c.layers;
    expect(c.groupLayers({pop.id, text.id}, '  Reveal  '), isTrue);
    final group = c.selected!.groupId!;
    expect(c.selected!.id, text.id);
    Caption member(Caption layer) =>
        layer.copyWith(groupId: group, groupName: 'Reveal');
    final grouped = [member(pop), member(text), sticker];
    expect(c.layers, grouped);
    c.undo();
    expect(c.layers, before);
    expect(c.selected, text);
    c.redo();
    expect(c.layers, grouped);
    await c.open(null);
    final restored = controller();
    await restored.open(first);
    expect(restored.layers, grouped);
    restored.select(pop.id);
    restored.ungroup();
    expect(restored.layers, before);
    restored.undo();
    expect(restored.layers, grouped);
    await restored.flush();
    expect(errors, isEmpty);
  });

  test('grouping with a time edit and ungrouping keep what plays', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final text = c.selected!;
    c.add(start: seconds(1), end: seconds(2), stickerId: 'heart');
    final sticker = c.selected!;
    c.addSound(
      id: 'pop',
      label: 'Pop',
      start: seconds(3),
      end: seconds(5),
      duration: seconds(3),
    );
    final pop = c.selected!;
    c.addTime(timing: reverse, start: seconds(2), end: seconds(4));
    final time = c.selected!;
    c.select(text.id);
    final before = c.layers;
    final plays = played(c);
    expect(c.groupLayers({pop.id, time.id, text.id}, 'Reveal'), isTrue);
    expect(c.selected!.id, text.id);
    expect(played(c), plays);
    // A footage layer whose timing would change moves onto the video clock
    // where it plays, one layer per play.
    final members = c.selectedGroup;
    expect(members.map((l) => l.groupName).toSet(), {'Reveal'});
    expect(members.where((l) => l.isTime).single.start, time.start);
    expect(members.map((l) => l.text).toSet(), {
      'Reverse',
      'Pop',
      'My caption',
    });
    expect(c.layers, contains(sticker));
    c.undo();
    expect(c.layers, before);
    c.redo();
    final grouped = c.layers;
    await c.open(null);
    final restored = controller();
    await restored.open(first);
    expect(restored.layers, grouped);
    expect(played(restored), plays);
    restored.select(pop.id);
    restored.ungroup();
    expect(restored.layers.every((l) => l.groupId == null), isTrue);
    expect(played(restored), plays);
    restored.undo();
    expect(restored.layers, grouped);
    await restored.flush();
    expect(errors, isEmpty);
  });

  test('ungrouping and regrouping a Time preset keep what plays', () async {
    final sounds = {for (final s in buildSoundPack()) s.id: s};
    final presets = FunPreset.builtIns(sounds).where((p) => p.hasTime);
    expect(presets, hasLength(16));
    for (final (index, preset) in presets.indexed) {
      final c = controller();
      await c.open(await video('preset-$index.mp4'));
      final clock = c.timeMap;
      final placement = preset.place(
        timeline: clock,
        at: clock.timeEditSource(seconds(2)),
        start: c.framing.start,
        end: c.framing.end,
      );
      expect(c.addPreset(preset.name, placement.layers), isTrue);
      final plays = played(c);
      expect(plays, isNotEmpty);
      c.ungroup();
      expect(c.layers.every((l) => l.groupId == null), isTrue);
      expect(played(c), plays, reason: '${preset.name} after Ungroup');
      final ids = {for (final layer in c.layers) layer.id};
      expect(c.groupLayers(ids, preset.name), isTrue);
      expect(played(c), plays, reason: '${preset.name} after Group');
      await c.flush();
    }
    expect(errors, isEmpty);
  });

  test(
    'ungrouping To Be Continued keeps its title where it is shown',
    () async {
      final c = controller();
      await c.open(first);
      final preset = FunPreset.builtIns(const {})
          .singleWhere((p) => p.id == 'to-be-continued');
      final clock = c.timeMap;
      final placement = preset.place(
        timeline: clock,
        at: clock.timeEditSource(seconds(2)),
        start: c.framing.start,
        end: c.framing.end,
      );
      expect(c.addPreset(preset.name, placement.layers), isTrue);
      final title = c.layers.singleWhere((l) => l.isText);
      final bar = c.timeMap.timelineSpans(title).single;
      c.ungroup();
      final ungrouped = c.layers.singleWhere((l) => l.isText);
      expect(ungrouped.id, title.id);
      expect(c.timeMap.timelineSpans(ungrouped).single.start, bar.start);
      expect(c.timeMap.timelineSpans(ungrouped).single.end, bar.end);
      expect(
        c.timeMap.project(c.layers).where((l) => l.isText).map((l) => l.text),
        ['TO BE CONTINUED'],
      );
      c.undo();
      expect(c.layers.singleWhere((l) => l.isText), title);
      await c.flush();
    },
  );

  test(
    'layers join and leave a group in one undo step and keep playing',
    () async {
      Duration ms(int value) => Duration(milliseconds: value);
      final c = controller();
      await c.open(first);
      final preset = FunPreset.builtIns(const {})
          .singleWhere((p) => p.id == 'instant-replay');
      final clock = c.timeMap;
      final placement = preset.place(
        timeline: clock,
        at: clock.timeEditSource(seconds(2)),
        start: c.framing.start,
        end: c.framing.end,
      );
      expect(c.addPreset(preset.name, placement.layers), isTrue);
      final leader = c.selected!;
      final group = leader.groupId!;
      // A caption on the video and an older one that follows the footage.
      c.add(
        start: seconds(3),
        end: seconds(4),
        text: 'NO WAY',
        outputTime: true,
      );
      final own = c.selected!;
      c.add(start: ms(2100), end: ms(2300), text: 'AGAIN');
      final older = c.selected!;
      expect(c.timeMap.timelineSpans(older), hasLength(2));
      c.select(leader.id);
      final before = c.layers;
      final plays = played(c);

      expect(c.addToGroup({own.id, older.id}, group), isTrue);
      expect(c.selected!.id, leader.id);
      expect(played(c), plays);
      final members = c.selectedGroup;
      expect(
        members.singleWhere((l) => l.text == 'NO WAY'),
        own.copyWith(groupId: group, groupName: preset.name),
      );
      // The older caption keeps showing in both plays, one layer per play.
      expect(members.where((l) => l.text == 'AGAIN'), hasLength(2));
      c.undo();
      expect(c.layers, before);
      c.redo();
      expect(c.addToGroup({own.id}, group), isFalse);
      expect(c.addToGroup(const {}, group), isFalse);

      final replay = members.firstWhere((l) => l.text == 'REPLAY');
      final grouped = c.layers;
      expect(c.removeFromGroup(replay.id), isTrue);
      expect(c.selected!.id, replay.id);
      expect(c.selected!.groupId, isNull);
      expect(c.selectedGroup, isEmpty);
      expect(
        c.layers.where((l) => l.groupId == group),
        hasLength(members.length - 1),
      );
      expect(played(c), plays);
      c.undo();
      expect(c.layers, grouped);
      expect(c.removeFromGroup(999), isFalse);

      // A group needs two members. Taking out one of two ungroups both.
      c.add(start: seconds(8), end: seconds(9), text: 'One', outputTime: true);
      final one = c.selected!;
      c.add(start: seconds(8), end: seconds(9), text: 'Two', outputTime: true);
      final two = c.selected!;
      expect(c.groupLayers({one.id, two.id}, 'Pair'), isTrue);
      expect(c.removeFromGroup(two.id), isTrue);
      expect(c.layers.firstWhere((l) => l.id == one.id).groupId, isNull);
      expect(c.selected!.id, two.id);
      await c.flush();
      expect(errors, isEmpty);
    },
  );

  test('a saved preset plays like the layers it was saved from', () async {
    Duration ms(int value) => Duration(milliseconds: value);
    final library = FunLibrary(directory: folder);
    await library.open({});
    final replay = FunPreset.builtIns(const {})
        .singleWhere((p) => p.id == 'instant-replay');
    final scenarios = [
      const TimeEdit(kind: TimeKind.reverse),
      TimeEdit.defaults(TimeKind.replay),
      TimeEdit.defaults(TimeKind.stutter),
      null,
    ];
    for (final (index, timing) in scenarios.indexed) {
      final c = controller();
      await c.open(await video('saved-$index.mp4'));
      if (timing != null) {
        // Older layers that follow the footage, then a time edit over them.
        c.add(start: ms(3000), end: ms(3500), text: 'NOOO');
        c.addSound(
          id: 'pop',
          label: 'Pop',
          start: ms(2600),
          end: ms(2900),
          duration: ms(300),
        );
        expect(
          c.addTime(timing: timing, start: ms(2500), end: ms(3700)),
          isTrue,
        );
      } else {
        final clock = c.timeMap;
        final placement = replay.place(
          timeline: clock,
          at: clock.timeEditSource(ms(2500)),
          start: clock.start,
          end: clock.end,
        );
        expect(c.addPreset(replay.name, placement.layers), isTrue);
      }
      final seen = played(c);
      final preset = await library.save(
        'My bit $index',
        c.layers,
        timeline: c.timeMap,
      );
      if (timing == null) {
        // Members of a reaction keep following its footage.
        expect(preset.layers.where((l) => l.outputTime), isEmpty);
      }
      while (c.canUndo) {
        c.undo();
      }
      expect(c.layers, isEmpty);
      final clock = c.timeMap;
      final placement = preset.place(
        timeline: clock,
        at: clock.timeEditSource(ms(2500)),
        start: clock.start,
        end: clock.end,
      );
      expect(c.addPreset(preset.name, placement.layers), isTrue);
      expect(played(c), seen, reason: preset.name);
      await c.flush();
    }
    expect(errors, isEmpty);
  });

  test('invalid grouping leaves existing groups and redo intact', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final text = c.selected!;
    c.duplicate();
    final copy = c.selected!;
    c.addPreset('Cue', [sound]);
    final cue = c.selected!;
    final before = c.layers;
    final ids = {text.id, copy.id};
    expect(c.groupLayers(ids, 'Title'), isTrue);
    expect(c.selected!.id, copy.id);
    expect(c.selected!.groupId, isNot(cue.groupId));
    c.undo();
    expect(c.groupLayers({text.id}, 'One'), isFalse);
    expect(c.groupLayers({...ids, 999}, 'Missing'), isFalse);
    expect(c.groupLayers({...ids, cue.id}, 'Nested'), isFalse);
    expect(c.groupLayers(ids, '   '), isFalse);
    expect(c.groupLayers(ids, 'x' * (Caption.maxLength + 1)), isFalse);
    expect(c.layers, before);
    expect(c.selected, cue);
    c.redo();
    expect(c.selected!.groupName, 'Title');
    await c.flush();
  });

  test('renaming a group changes all its members in one edit', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final text = c.selected!;
    expect(c.renameGroup('Missing'), isFalse);
    c.addPreset('Cue', [sound, timed(1, 2)]);
    final before = c.layers;
    final selected = c.selected!;
    final name = 'e\u0301' * Caption.maxLength;
    expect(c.renameGroup('  $name  '), isTrue);
    final renamed = c.layers;
    expect(renamed.last, text);
    expect(c.selected!.id, selected.id);
    expect(c.selectedGroup.map((l) => l.groupName), [name, name]);
    expect(c.renameGroup(name), isTrue);
    expect(c.renameGroup('   '), isFalse);
    expect(c.renameGroup('${name}x'), isFalse);
    c.undo();
    expect(c.layers, before);
    c.redo();
    await c.open(second);
    await c.open(first);
    expect(c.layers, renamed);
    expect(errors, isEmpty);
  });

  test(
    'preset insertion, editing, group moves and removal undo independently',
    () async {
      final c = controller();
      await c.open(first);
      insert(c);
      final original = c.selected!;
      final children = [
        original.copyWith(
          id: 90,
          text: 'Hello',
          start: const Duration(seconds: 1),
        ),
        sound,
        const Caption(
          id: 90,
          text: 'Impact',
          effect: EffectKind.impact,
          start: Duration(seconds: 3),
          end: Duration(seconds: 4),
        ),
        const Caption(
          id: 90,
          text: 'Heart',
          stickerId: 'heart',
          start: Duration(seconds: 3),
          end: Duration(seconds: 5),
        ),
      ];
      c.addPreset('  Reaction  ', children);
      final child = c.selected!;
      final group = child.groupId!;
      expect(child.text, 'Hello');
      expect(c.selectedGroup, hasLength(4));
      expect(c.selectedGroup.every((l) => l.groupName == 'Reaction'), isTrue);
      expect(c.layers.map((l) => l.id).toSet(), hasLength(5));
      expect(c.layers.map((l) => l.text), [
        'Impact',
        'Pop',
        'My caption',
        'Hello',
        'Heart',
      ]);
      final saved = c.layers;
      c.undo();
      expect(c.layers, [original]);
      c.redo();
      c.update(child.copyWith(text: 'Changed'));
      expect(c.selected!.groupId, group);
      c.undo();
      expect(c.layers, saved);
      expect(c.groupStart, const Duration(seconds: 1));
      expect(c.groupEnd, const Duration(seconds: 7));
      c.moveGroup(const Duration(seconds: 9));
      expect(c.groupStart, const Duration(seconds: 4));
      expect(c.groupEnd, c.duration);
      final movedSound = c.layers.singleWhere((l) => l.isSound);
      expect(movedSound.start, const Duration(seconds: 5));
      expect(movedSound.soundOffset, sound.soundOffset);
      expect(c.layers, contains(original));
      c.moveGroup(const Duration(seconds: -1));
      expect(c.groupStart, Duration.zero);
      c.undo();
      c.undo();
      expect(c.layers, saved);
      c.ungroup();
      expect(
        c.layers.every((l) => l.groupId == null && l.groupName == null),
        isTrue,
      );
      expect(c.groupStart, isNull);
      c.undo();
      c.removeGroup();
      expect(c.layers, [original]);
      c.undo();
      expect(c.layers, saved);
      await c.open(null);
      final reopened = controller();
      await reopened.open(first);
      expect(reopened.layers, saved);
      reopened.addPreset('Again', children);
      expect(reopened.selected!.groupId, isNot(group));
      reopened.removeGroup();
      expect(reopened.layers, saved);
      await reopened.flush();
    },
  );

  test(
    'preset clipping adjusts sound offsets and rejects invalid batches',
    () async {
      final c = controller();
      await c.open(first);
      c.addPreset('Broken', [sound, sound.copyWith(duck: 2)]);
      expect(c.layers, isEmpty);
      expect(c.canUndo, isFalse);
      c.addPreset('Short', [
        sound.copyWith(
          start: const Duration(milliseconds: -250),
          end: const Duration(milliseconds: 50),
        ),
        sound.copyWith(
          start: const Duration(milliseconds: 9900),
          end: const Duration(seconds: 11),
        ),
        sound.copyWith(
          start: const Duration(seconds: 11),
          end: const Duration(seconds: 12),
        ),
      ]);
      expect(c.layers, hasLength(2));
      final left = c.layers.first;
      final right = c.layers.last;
      expect(left.start, Duration.zero);
      expect(left.soundOffset, const Duration(milliseconds: 750));
      expect(left.fadeOut, const Duration(milliseconds: 50));
      expect(right.end, c.duration);
      expect(right.soundOffset, sound.soundOffset);
      expect(right.fadeIn, const Duration(milliseconds: 100));
      await c.flush();
      expect(errors, isEmpty);
    },
  );

  test('a delayed audio restore cannot replace the next recording', () async {
    final pending = Completer<void>();
    final loading = Completer<void>();
    final c = CaptionController(
      store: store,
      loadSounds: (_) async {
        loading.complete();
        await pending.future;
      },
    );
    addTearDown(c.dispose);
    await c.open(first);
    c.addPreset('Sound', [sound]);
    await c.open(null);
    final old = c.open(first);
    await loading.future;
    expect(c.ready, isFalse);
    await c.open(second);
    insert(c);
    pending.complete();
    await old;
    expect(c.layers.single.isText, isTrue);
    await c.flush();
  });

  test('grouped and ungrouped text survive reopening the project', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    c.addPreset('Words', [c.selected!]);
    final layer = c.selected!;
    await c.open(null);
    await c.open(first);
    c.select(layer.id);
    expect(c.selectedGroup, [layer]);
    c.ungroup();
    await c.open(null);
    await c.open(first);
    expect(c.layers.last, layer.copyWith(clearGroup: true));
  });

  test('all 19 effect kinds preserve settings without drawing their names', () {
    expect(EffectKind.values, hasLength(19));
    expect(
      EffectGroup.values.map(
        (group) =>
            EffectKind.values.where((kind) => kind.group == group).length,
      ),
      [4, 4, 6, 5],
    );
    for (final kind in EffectKind.values) {
      expect(kind.duration, greaterThan(Duration.zero));
      expect(kind.defaultIntensity, inInclusiveRange(0.0, 1.0));
      final layer = Caption(
        id: kind.index,
        text: kind.label,
        start: Duration.zero,
        end: kind.duration,
        effect: kind,
        intensity: .42,
        x: .12,
        y: .83,
      );
      expect(layer.isEffect, isTrue);
      expect(layer.isText, isFalse);
      expect(layer.hasContent, isFalse);
      expect(layer.visibleAt(kind.duration), isFalse);
      expect(layer.copyWith(bypassed: true), isNot(layer));
      expect(layer.copyWith(intensity: .43), isNot(layer));
      final json = layer.toJson();
      expect(json['effect'], kind.name);
      final restored = Caption.fromJson(json);
      expect(restored, layer);
      expect(restored.hashCode, layer.hashCode);
      for (final invalid in [
        {'effect': 'unknown'},
        {'intensity': 1.01},
        {'intensity': double.nan},
        {'bypassed': 1},
        {'stickerId': 'arrow'},
      ]) {
        expect(
          () => Caption.fromJson({...json, ...invalid}),
          throwsFormatException,
        );
      }
    }
  });

  test(
    'source effects stay below text and stickers through undo and reload',
    () async {
      final c = controller();
      await c.open(first);
      insert(c);
      final text = c.selected!;
      c.add(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        effect: EffectKind.punchZoom,
      );
      expect(c.selected!.intensity, EffectKind.punchZoom.defaultIntensity);
      c.beginGesture();
      c.update(c.selected!.copyWith(x: .4, y: .2));
      c.update(c.selected!.copyWith(x: .64, intensity: .94));
      c.endGesture();
      c.undo();
      expect(c.selected!.x, .5);
      c.redo();
      c.update(c.selected!.copyWith(bypassed: true));
      final zoom = c.selected!;
      c.add(
        start: Duration.zero,
        end: const Duration(seconds: 2),
        stickerId: 'heart',
        text: 'Heart',
      );
      final heart = c.selected!;
      c.select(zoom.id);
      c.duplicate();
      final copy = c.selected!;
      expect(copy.id, isNot(zoom.id));
      // The copy follows the effect instead of doubling its strength.
      expect(
        copy,
        zoom.copyWith(id: copy.id, start: zoom.end, end: zoom.end * 2),
      );
      expect(c.canMoveForward, isFalse);
      expect(c.canMoveBackward, isFalse);
      c.moveForward();
      c.moveBackward();
      expect(c.layers, [zoom, copy, text, heart]);
      c.select(text.id);
      expect(c.canMoveBackward, isFalse);
      c.moveBackward();
      expect(c.layers, [zoom, copy, text, heart]);
      c.moveForward();
      final saved = [zoom, copy, heart, text];
      expect(c.layers, saved);
      await c.open(null);
      final key = await store.identify(first);
      await c.open(first);
      expect(c.layers, saved);
      c.select(copy.id);
      c.remove();
      expect(c.selected, isNull);
      c.undo();
      expect(c.selected, copy);
      c.redo();
      c.select(zoom.id);
      c.remove();
      expect(c.selected, isNull);
      await c.flush();
      expect((await store.readProject(key))!.layers, [heart, text]);
      c.select(heart.id);
      c.remove();
      await c.flush();
      expect((await store.readProject(key))!.layers, [text]);
      expect(errors, isEmpty);
    },
  );

  test('old sticker layers retain their original playback behavior', () {
    const sticker = Caption(
      id: 1,
      stickerId: 'gg',
      text: 'GG!',
      start: Duration.zero,
      end: Duration(seconds: 2),
    );
    final old = sticker.toJson()..remove('animateSticker');
    expect(Caption.fromJson(old).animateSticker, isFalse);
    for (final id in ['pam', 'pressf', 'file:${'a' * 64}']) {
      final layer = Caption.fromJson({...old, 'stickerId': id});
      expect(layer.animateSticker, isTrue, reason: id);
    }
    expect(Caption.fromJson(sticker.toJson()).animateSticker, isTrue);
    expect(
      () => Caption.fromJson({...old, 'animateSticker': 'no'}),
      throwsFormatException,
    );
  });

  test(
    'mixed layers keep their order, flips and playback through undo and reopen',
    () async {
      final loaded = <Set<String>>[];
      final c = CaptionController(
        store: store,
        loadStickers: (ids) async => loaded.add(ids),
      );
      addTearDown(c.dispose);
      await c.open(first);
      insert(c);
      final text = c.selected;
      c.add(
        start: Duration.zero,
        end: const Duration(seconds: 3),
        text: 'Pointer',
        stickerId: 'pointer',
      );
      c.update(
        c.selected!.copyWith(
          width: .05,
          flipX: true,
          flipY: true,
          animateSticker: false,
          angle: -.3,
          entrance: CaptionMotion.bounce,
          exit: CaptionMotion.spin,
        ),
      );
      final pointer = c.selected!;
      c.moveBackward();
      expect(c.layers, [pointer, text]);
      c.undo();
      expect(c.layers, [text, pointer]);
      c.redo();
      c.duplicate();
      final copy = c.selected!;
      expect(copy.id, isNot(pointer.id));
      expect(copy.stickerId, pointer.stickerId);
      expect(copy.flipY, isTrue);
      expect(copy.animateSticker, isFalse);
      c.update(copy.copyWith(animateSticker: true));
      expect(c.selected!.animateSticker, isTrue);
      expect(c.layers.first.animateSticker, isFalse);
      c.undo();
      expect(c.selected!.animateSticker, isFalse);
      final saved = c.layers;
      expect(saved, [pointer, text, copy]);
      await c.open(second);
      await c.open(first);
      expect(c.layers, saved);
      expect(loaded, [
        {'pointer'},
      ]);
      expect(c.selected, isNull);
    },
  );

  test('a late sticker decode cannot overwrite a newer selection', () async {
    final old = controller();
    await old.open(first);
    old.add(
      start: Duration.zero,
      end: const Duration(seconds: 2),
      text: 'Heart',
      stickerId: 'heart',
    );
    await old.flush();
    final loading = Completer<void>();
    final proceed = Completer<void>();
    final c = CaptionController(
      store: store,
      loadStickers: (ids) async {
        loading.complete();
        await proceed.future;
      },
    );
    addTearDown(c.dispose);
    final opening = c.open(first);
    await loading.future;
    expect(c.ready, isFalse);
    await c.open(second);
    insert(c);
    proceed.complete();
    await opening;
    expect(c.layers.single.isSticker, isFalse);
    await c.flush();
  });

  test(
    'changing clips flushes the full styled project and restores its order',
    () async {
      final c = controller();
      await c.open(first);
      expect(c.ready, isTrue);
      expect(c.selected, isNull);
      insert(c);
      c.update(
        c.selected!
            .applyPreset(CaptionPreset.comic)
            .copyWith(
              angle: .1234,
              bold: false,
              entrance: CaptionMotion.pop,
              exit: CaptionMotion.fade,
              text: 'Look!\nSecond line',
            ),
      );
      final layer = c.selected!;
      c.duplicate();
      final copy = c.selected!;
      expect(copy.id, isNot(layer.id));
      expect(copy.x, greaterThan(layer.x));
      expect(c.canMoveBackward, isTrue);
      c.moveBackward();
      expect(c.layers, [copy, layer]);
      expect(c.selected, copy);
      expect(c.canMoveForward, isTrue);
      c.moveForward();
      expect(c.layers, [layer, copy]);
      c.undo();
      expect(c.layers, [copy, layer]);
      await c.open(second);
      expect(c.layers, isEmpty);
      expect(c.canUndo, isFalse);
      expect(c.canRedo, isFalse);
      expect(c.dirty, isFalse);
      final next = controller();
      await next.open(first);
      expect(next.layers, [copy, layer]);
      expect(next.selected, isNull);
      next.select(layer.id);
      next.remove();
      expect(next.selected, isNull);
      next.select(copy.id);
      next.remove();
      expect(next.layers, isEmpty);
      await next.flush();
      expect(
        (await store.readProject(await store.identify(first)))!.layers,
        isEmpty,
      );
      expect(await File(first.path).readAsBytes(), [1, 2, 3]);
      expect(errors, isEmpty);
    },
  );

  test('switching clips never saves an unfinished drag', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final previous = c.selected!;
    c.beginGesture();
    c.update(previous.copyWith(x: .95));
    await c.open(second);
    expect(c.gestureActive, isFalse);
    await c.open(first);
    expect(c.layers.single, previous);
  });

  test('typing and pointer gestures each create one reversible edit', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final caption = c.selected!;
    for (final text in ['a', 'ab', 'abc']) {
      c.update(c.selected!.copyWith(text: text), coalesceKey: 'typing');
    }
    c.undo();
    expect(c.selected, caption);
    c.redo();
    final edited = c.selected!;
    expect(edited.text, 'abc');
    c.beginGesture();
    c.update(edited.copyWith(x: .1));
    c.update(edited.copyWith(x: .2));
    c.endGesture();
    c.undo();
    expect(c.selected, edited);
    c.beginGesture();
    c.update(edited.copyWith(x: .8));
    c.cancelGesture();
    expect(c.selected, edited);
    c.redo();
    expect(c.selected!.x, .2);
    c.undo();
    c.update(edited.copyWith(end: const Duration(seconds: 20)));
    expect(c.selected, edited);
    c.update(edited.copyWith(y: .1));
    expect(c.canRedo, isFalse);
    await c.flush();
    expect(errors, isEmpty);
  });

  test('a failed read blocks editing and still allows local export', () async {
    final c = controller();
    await c.open(first);
    expect(c.loadState, ProjectLoadState.newProject);
    insert(c);
    final key = c.sourceKey!;
    await c.open(null);
    await setProjectStart(key, -1);
    await c.open(first);
    expect(c.loadState, ProjectLoadState.damaged);
    expect(c.canExportWithoutLayers, isTrue);
    expect(c.ready, isFalse);
    await c.flush();
    await expectLater(store.readProject(key), throwsFormatException);
    await setProjectStart(key, 0);
    await c.open(first);
    expect(c.loadState, ProjectLoadState.loaded);
    expect(c.canExportWithoutLayers, isFalse);
    expect(c.layers.single.text, 'My caption');
  });

  test(
    'source mute has its own history and invalidates a pending export',
    () async {
      final c = controller();
      await c.open(first);
      expect(c.sourceMuted, isFalse);
      c.setSourceMuted(true);
      c.setSourceMuted(true);
      final snapshot = ProjectExport.capture(
        c,
        first,
        c.framing,
        withoutLayers: false,
        posting: false,
      )!;
      expect(snapshot.sourceMuted, isTrue);
      expect(snapshot.matches(c, first, c.framing), isTrue);
      c.undo();
      expect(c.sourceMuted, isFalse);
      expect(c.canUndo, isFalse);
      expect(snapshot.matches(c, first, c.framing), isFalse);
      c.redo();
      expect(c.sourceMuted, isTrue);
      await c.open(second);
      expect(c.sourceMuted, isFalse);
      final reopened = controller();
      await reopened.open(first);
      expect(reopened.sourceMuted, isTrue);
      expect(reopened.layers, isEmpty);
      insert(reopened);
      reopened.select(null);
      reopened.setFraming(start: seconds(1), end: seconds(9), crop: null);
      expect(reopened.sourceMuted, isTrue);
      reopened.setSourceMuted(false);
      await reopened.open(first, reload: true);
      expect(reopened.sourceMuted, isFalse);
      expect(reopened.layers.single.text, 'My caption');
      expect(reopened.framing.start, seconds(1));
    },
  );

  test(
    'trim, crop and layers share history, including an empty reopened edit',
    () async {
      final c = controller();
      await c.open(first);
      final crop = VideoCrop.vertical.positioned(.8, .5);
      c.beginGesture();
      c.setFraming(start: seconds(1), end: seconds(8), crop: null);
      c.setFraming(start: seconds(2), end: seconds(8), crop: null);
      c.endGesture();
      c.setFraming(start: seconds(2), end: seconds(8), crop: crop);
      insert(c);
      c.undo();
      expect(c.layers, isEmpty);
      expect(c.framing.crop, crop);
      c.undo();
      expect(c.framing, (start: seconds(2), end: seconds(8), crop: null));
      c.undo();
      expect(c.framing, (start: seconds(0), end: seconds(10), crop: null));
      expect(c.canUndo, isFalse);
      c.redo();
      c.redo();
      c.beginGesture();
      c.setFraming(start: seconds(3), end: seconds(7), crop: null);
      c.cancelGesture();
      await c.open(second);
      expect(c.framing.crop, isNull);
      final reopened = controller();
      await reopened.open(first);
      expect(reopened.framing, (
        start: seconds(2),
        end: seconds(8),
        crop: crop,
      ));
      expect(reopened.layers, isEmpty);
    },
  );

  test('a held arrow key on a trim handle is one undo step', () async {
    final c = controller();
    await c.open(first);
    const frame = Duration(microseconds: 33333);
    var end = seconds(10);
    for (var i = 0; i < 6; i++) {
      end -= frame;
      c.setFraming(
        start: Duration.zero,
        end: end,
        crop: null,
        coalesceKey: ('trim', 'end'),
      );
    }
    // Another handle starts a new step.
    c.setFraming(
      start: frame,
      end: end,
      crop: null,
      coalesceKey: ('trim', 'start'),
    );
    c.undo();
    expect(c.framing.start, Duration.zero);
    expect(c.framing.end, end);
    c.undo();
    expect(c.framing.end, seconds(10));
    expect(c.canUndo, isFalse);
    // Changes without a key stay separate.
    c.setFraming(start: Duration.zero, end: seconds(9), crop: null);
    c.setFraming(start: Duration.zero, end: seconds(8), crop: null);
    c.undo();
    expect(c.framing.end, seconds(9));
    await c.flush();
  });

  test(
    'a held arrow key on a group keeps older edits in the history',
    () async {
      final c = controller();
      await c.open(first);
      c.add(start: seconds(1), end: seconds(2), text: 'Title');
      c.addPreset('Intro', [
        Caption(id: 1, text: 'First', start: seconds(2), end: seconds(3)),
      ]);
      var start = seconds(2);
      // About four seconds of key repeat.
      for (var i = 0; i < 120; i++) {
        start += const Duration(microseconds: 33333);
        expect(
          c.moveGroup(start, timeline: true, coalesceKey: 'nudge'),
          isTrue,
        );
      }
      c.undo();
      expect(c.groupStart, seconds(2));
      c.undo();
      c.undo();
      expect(c.layers, isEmpty);
      await c.flush();
    },
  );

  test(
    'a renamed recording keeps the crop, exact trim and all five layer types',
    () async {
      VideoInfo rotated(String path) => VideoInfo(
        path: path,
        duration: seconds(10),
        hasAudio: true,
        averageFrameRate: 60,
        rotation: 90,
        codedFrameSize: (width: 1080, height: 1920),
        frameSize: (width: 1920, height: 1080),
      );
      final c = controller();
      await c.open(rotated(first.path));
      final oldKey = c.sourceKey!;
      final crop = VideoCrop.vertical.positioned(.85, .5);
      c.setFraming(
        start: const Duration(microseconds: 123456),
        end: seconds(9),
        crop: crop,
      );
      insert(c);
      c.add(start: seconds(2), end: seconds(5), stickerId: 'heart');
      c.add(start: seconds(1), end: seconds(3), effect: EffectKind.negative);
      c.addSound(
        id: 'pop',
        label: 'Pop',
        start: seconds(4),
        end: seconds(5),
        duration: seconds(3),
      );
      c.addTime(timing: reverse, start: seconds(2), end: seconds(4));
      final layers = c.layers;
      final frame = c.framing;
      expect(layers, hasLength(5));
      await c.open(null);
      final id = (await store.readProject(oldKey))!.projectId;
      await catalog.toggleRating(await ClipRatingSource.fromVideo(first), 8);
      final clip = catalog.annotatedClips.value.single;
      final renamed = await File(first.path)
          .rename('${folder.path}/renamed.mp4');
      final target = rotated(renamed.path);
      final source = await ClipRatingSource.fromVideo(target);
      final key = source.fileKey;
      await catalog.relink(
        clip,
        source,
        relinkProject: (txn) => store.relink(txn, oldKey, key, video: target),
      );
      expect(catalog.ratings.value, {key: 8});
      expect(await store.readProject(oldKey), isNull);
      final restored = controller();
      await restored.open(target);
      expect(restored.framing, frame);
      expect(restored.layers, layers);
      expect((await store.readProject(key))!.projectId, id);
      final snapshot = ProjectExport.capture(
        restored,
        target,
        frame,
        withoutLayers: false,
        posting: false,
      )!;
      expect(snapshot.clock.duration, frame.end - frame.start);
      expect(
        snapshot.frame.crop!.origin(target.frameSize!),
        crop.origin(target.frameSize!),
      );
      expect(await snapshot.verifySource(store), isTrue);
    },
  );

  test('new file versions never inherit text from the old recording', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    await c.open(null);
    final source = File(first.path);
    await source.setLastModified(
      (await source.lastModified()).add(const Duration(minutes: 1)),
    );
    await c.open(first);
    expect(c.layers, isEmpty);
    insert(c);
    await c.open(null);
    final modified = await source.lastModified();
    await source.writeAsBytes([1, 2, 3, 4]);
    await source.setLastModified(modified);
    await c.open(first);
    expect(c.layers, isEmpty);
    expect(errors, isEmpty);
  });

  final shake = Caption(
    id: 3,
    text: 'Shake',
    start: seconds(1),
    end: seconds(2),
    effect: EffectKind.shake,
  );
  final invalidIntensity = shake.toJson()
    ..remove('id')
    ..remove('startUs')
    ..remove('endUs')
    ..['intensity'] = -1;
  for (final (problem, layerId, damage) in [
    ('overlapping time edits', 1, {'end_us': 5000000}),
    ('duplicate layer positions', 2, {'position': 0}),
    ('unreadable parameters', 2, {'params_json': '{'}),
    ('mismatched layer kind', 2, {'kind': 'effect'}),
    ('unknown layer kind', 3, {'kind': 'unknown'}),
    ('out-of-range layer', 3, {'end_us': 999999999}),
    ('invalid intensity', 3, {'params_json': jsonEncode(invalidIntensity)}),
  ]) {
    test('a project with $problem is protected from autosave', () async {
      final c = controller();
      final key = await store.identify(first);
      final project = CaptionProject(
        layers: [timed(1, 3), timed(4, 6, id: 2), shake],
      );
      await store.writeProject(key, project);
      final count = await catalog.database.use(
        (db) => db.update(
          'layers',
          damage,
          where: 'project_id = ? AND layer_id = ?',
          whereArgs: [project.projectId, layerId],
        ),
      );
      expect(count, 1);
      await c.open(first);
      expect(c.loadState, ProjectLoadState.damaged);
      expect(c.ready, isFalse);
      insert(c);
      await c.flush();
      expect(c.dirty, isFalse);
      final reopened = controller();
      await reopened.open(first);
      expect(reopened.loadState, ProjectLoadState.damaged);
      expect(errors, hasLength(2));
      expect(errors, everyElement(isA<CaptionReadFailure>()));
    });
  }

  test(
    'discarding a stale edit leaves the other window’s save intact',
    () async {
      final firstWindow = controller();
      await firstWindow.open(first);
      insert(firstWindow);
      await firstWindow.flush();
      final key = firstWindow.sourceKey!;
      final other = ClipRatingStore(databasePath: await catalog.database.path);
      addTearDown(other.close);
      final secondWindow = controller(CaptionStore(database: other.database));
      await secondWindow.open(first);
      firstWindow.update(
        firstWindow.selected!.copyWith(text: 'Saved elsewhere'),
      );
      await firstWindow.flush();
      insert(secondWindow);
      await secondWindow.flush();
      expect(secondWindow.dirty, isTrue);
      expect(secondWindow.conflictedKeys, {key});
      expect(secondWindow.hasRetryableWrites, isFalse);
      expect(errors.single, isA<ProjectConflictException>());

      secondWindow.discardConflicts({key});
      await secondWindow.flush();
      expect(secondWindow.dirty, isFalse);
      await secondWindow.open(first, reload: true);
      expect(secondWindow.layers.single.text, 'Saved elsewhere');
      expect(errors, hasLength(1));
    },
  );

  test(
    'a slow read cannot replace another clip, and write failures retry',
    () async {
      final delayed = _DelayedStore(database: catalog.database);
      final c = controller(delayed);
      final read = c.open(first);
      await delayed.entered.future;
      await c.open(second);
      insert(c);
      final pending = c.selected!;
      delayed.resume.complete();
      await read;
      expect(c.selected, pending);
      await c.flush();
      expect(c.dirty, isTrue);
      expect(errors, hasLength(1));
      expect(errors.single, isA<FileSystemException>());
      delayed.writable = true;
      await c.open(first);
      expect(c.layers, isEmpty);
      await c.open(second);
      expect(c.dirty, isFalse);
      expect(c.layers, [pending]);
      expect(errors, hasLength(1));
    },
  );

  test(
    'a local recovery export cannot be reused for another clip or post',
    () async {
      final c = controller();
      await c.open(second);
      insert(c);
      final key = await store.identify(first);
      await store.writeProject(key, CaptionProject(layers: [sound]));
      await setProjectStart(key, -1);
      await c.open(first);
      const frame = (
        start: Duration(microseconds: 123456),
        end: Duration(seconds: 4),
        crop: VideoCrop.square,
      );
      ProjectExport? capture({bool plain = true, bool post = false}) =>
          ProjectExport.capture(
            c,
            first,
            frame,
            withoutLayers: plain,
            posting: post,
          );
      expect(capture(plain: false), isNull);
      expect(capture(post: true), isNull);
      final snapshot = capture()!;
      expect(snapshot.layers, isEmpty);
      expect(snapshot.sourceMuted, isFalse);
      expect(snapshot.clock.plan, isNull);
      expect(snapshot.clock.start, frame.start);
      expect(await snapshot.verifySource(store), isTrue);
      expect(snapshot.matches(c, first, frame), isTrue);
      expect(snapshot.matches(c, first, c.framing), isFalse);
      await c.open(second);
      expect(snapshot.matches(c, second, frame), isFalse);
      expect(capture(), isNull);
      await File(first.path).writeAsBytes([5]);
      expect(await snapshot.verifySource(store), isFalse);
      await expectLater(store.readProject(key), throwsFormatException);
    },
  );

  test(
    'an in-flight autosave and a later edit finish in source order',
    () async {
      final delayed = _DelayedWriteStore(database: catalog.database);
      final c = controller(delayed);
      await c.open(first);
      insert(c);
      await delayed.entered.future.timeout(const Duration(seconds: 5));
      c.update(c.selected!.copyWith(text: 'Later edit'));
      final opening = c.open(second);
      expect(c.loading, isTrue);
      expect(c.layers, isEmpty);
      delayed.resume.complete();
      await opening;
      await c.open(first);
      expect(c.layers.single.text, 'Later edit');
      expect(await store.readProject(await store.identify(second)), isNull);
      expect(
        await folder
            .list(recursive: true)
            .where((file) => file.path.endsWith('.json'))
            .toList(),
        isEmpty,
      );
      expect(errors, isEmpty);
    },
  );

  group('grouping keeps what plays', () {
    Duration ms(int value) => Duration(milliseconds: value);

    test('a sound moved onto the video clock ends with the video', () async {
      final c = controller();
      await c.open(first);
      // A 1.7.0 project stores every sound on the recording clock.
      c.addSound(
        id: 'bass',
        label: 'Bass drop',
        start: seconds(9),
        end: seconds(10),
        duration: seconds(1),
      );
      final bass = c.selected!;
      expect(bass.outputTime, isFalse);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.speedRamp),
          start: seconds(8),
          end: seconds(10),
        ),
        isTrue,
      );
      final ramp = c.selected!;
      expect(c.timelineDuration, ms(9600));
      expect(c.groupLayers({ramp.id, bass.id}, 'Drop'), isTrue);
      final moved = c.layers.singleWhere((l) => l.isSound);
      expect(moved.outputTime, isTrue);
      expect(moved.end, c.timelineDuration);
      expect(moved.validSound, isTrue);
      // The layer is still editable and the project opens again.
      c.select(moved.id);
      c.update(moved.copyWith(gain: .5));
      expect(c.selected!.gain, .5);
      await c.flush();
      await c.open(null);
      await c.open(first);
      expect(c.layers.where((l) => l.isSound), hasLength(1));
      expect(errors, isEmpty);
    });

    test('a member the cut hides stays unseen after Ungroup', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addPreset('Replay', [
          Caption(
            id: 1,
            text: 'Replay',
            start: seconds(2),
            end: seconds(3),
            timing: const TimeEdit(kind: TimeKind.replay),
          ),
          Caption(id: 2, text: 'Flash', start: ms(2550), end: ms(2650)),
        ]),
        isTrue,
      );
      // The cut keeps only the end of each play. On the whole reaction the
      // title falls in a part that was cut away.
      c.setFraming(start: ms(2500), end: seconds(10), crop: null);
      expect(played(c).where((p) => p.$1 == 'Flash'), isEmpty);
      final flash = c.layers.singleWhere((l) => l.text == 'Flash');
      c.select(flash.id);
      c.ungroup();
      expect(c.layers.singleWhere((l) => l.text == 'Flash').bypassed, isTrue);
      await c.flush();
    });

    test('grouping says when a layer in every play becomes one per '
        'play', () async {
      final c = controller();
      await c.open(first);
      c.add(start: ms(2200), end: ms(2600), text: 'Legacy');
      final legacy = c.selected!;
      c.add(start: seconds(6), end: seconds(7), text: 'Plain');
      final plain = c.selected!;
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: seconds(2),
          end: seconds(3),
        ),
        isTrue,
      );
      final replay = c.selected!;
      expect(c.timeMap.timelineSpans(legacy), hasLength(2));
      expect(c.groupingSplits({replay.id, legacy.id}), 1);
      expect(c.groupingSplits({replay.id, plain.id}), 0);
      expect(c.groupingSplits({legacy.id, plain.id}), 0);
      expect(c.groupLayers({replay.id, plain.id}, 'Replay'), isTrue);
      final group = c.layers.singleWhere((l) => l.isTime).groupId!;
      expect(c.groupingSplits({legacy.id}, group: group), 1);
      expect(c.addToGroup({legacy.id}, group), isTrue);
      expect(c.layers.where((l) => l.text == 'Legacy'), hasLength(2));
      await c.flush();
    });

    test('Duplicate group goes before a group near the end instead of '
        'stacking sounds and effects', () async {
      final c = controller();
      await c.open(first);
      c.add(start: ms(9000), end: seconds(10), text: 'Bruh', outputTime: true);
      final text = c.selected!;
      c.addSound(
        id: 'bass',
        label: 'Bass',
        start: ms(9000),
        end: ms(9500),
        duration: ms(500),
        outputTime: true,
      );
      final bass = c.selected!;
      c.add(
        start: ms(9000),
        end: seconds(10),
        effect: EffectKind.blackAndWhite,
        outputTime: true,
      );
      final effect = c.selected!;
      expect(c.groupLayers({text.id, bass.id, effect.id}, 'Bruh'), isTrue);
      c.selectGroup(text.id);
      expect(c.duplicateGroup(), isTrue);
      final copies = c.selectedGroup;
      expect(copies.map((l) => (l.start, l.end)).toSet(), {
        (ms(8000), ms(9000)),
        (ms(8000), ms(8500)),
      });
      await c.flush();
    });

    test('Duplicate group never stacks a sound when there is no room', () async {
      final c = controller();
      await c.open(first);
      c.add(start: seconds(1), end: seconds(9), text: 'Long', outputTime: true);
      final text = c.selected!;
      c.addSound(
        id: 'bass',
        label: 'Bass',
        start: seconds(1),
        end: seconds(2),
        duration: seconds(1),
        outputTime: true,
      );
      final bass = c.selected!;
      expect(c.groupLayers({text.id, bass.id}, 'Long'), isTrue);
      c.selectGroup(text.id);
      expect(c.canDuplicateGroup, isFalse);
      expect(c.duplicateGroup(), isFalse);
      // Text and stickers alone still share the moment, moved aside.
      c.select(bass.id);
      c.remove();
      c.add(start: seconds(1), end: seconds(9), text: 'Two', outputTime: true);
      final two = c.selected!;
      final long = c.layers.singleWhere((l) => l.text == 'Long');
      expect(c.groupLayers({long.id, two.id}, 'Texts'), isTrue);
      c.selectGroup(two.id);
      expect(c.duplicateGroup(), isTrue);
      expect(c.selectedGroup.first.start, seconds(1));
      await c.flush();
    });

    test('a duplicated timed group keeps its title as far from the time '
        'edit', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: seconds(5),
          end: seconds(6),
        ),
        isTrue,
      );
      final replay = c.selected!;
      // The title starts on play 2 and runs past the Replay.
      c.add(start: seconds(6), end: ms(7500), text: 'Title', outputTime: true);
      expect(c.groupLayers({replay.id, c.selected!.id}, 'Replay'), isTrue);
      c.selectGroup(replay.id);
      expect(c.duplicateGroup(), isTrue);
      final copy = c.selectedGroup;
      final edit = copy.singleWhere((l) => l.isTime);
      final title = copy.singleWhere((l) => l.isText);
      final start = c.timelineSpan(edit).start;
      expect(start, seconds(7));
      expect(title.start - start, seconds(1));
      expect(title.end - title.start, ms(1500));
      await c.flush();
    });
  });
}

class _DelayedWriteStore extends CaptionStore {
  _DelayedWriteStore({required super.database});

  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {
    if (!entered.isCompleted) {
      entered.complete();
      await resume.future;
    }
    return super.writeProject(key, project);
  }
}

class _DelayedStore extends CaptionStore {
  _DelayedStore({required super.database});

  bool writable = false;
  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async {
    if (!entered.isCompleted) {
      entered.complete();
      await resume.future;
    }
    return super.readProject(key);
  }

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) {
    if (!writable) throw const FileSystemException('Store unavailable');
    return super.writeProject(key, project);
  }
}
