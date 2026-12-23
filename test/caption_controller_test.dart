import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_library.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/project_export.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_track.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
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

  for (final cancel in [false, true]) {
    test(
      '${cancel ? "Cancelling" : "Returning from"} another drag preserves a title inside a shortened hold',
      () async {
        final c = controller();
        await c.open(first);
        expect(
          c.addTime(timing: reverse, start: seconds(6), end: seconds(8)),
          isTrue,
        );
        final other = c.selected!;
        expect(
          c.addTime(
            timing: TimeEdit(kind: TimeKind.pause, hold: seconds(3)),
            start: seconds(1),
            end: seconds(1) + TimeKind.pause.duration,
          ),
          isTrue,
        );
        final pause = c.selected!;
        c.add(
          start: seconds(3),
          end: const Duration(milliseconds: 3500),
          text: 'Reveal',
          outputTime: true,
        );
        final title = c.selected!;
        c.select(pause.id);
        c.update(
          pause.copyWith(timing: pause.timing!.copyWith(hold: seconds(1))),
        );
        final shortened = c.layers;
        expect(shortened.last, isNot(title));

        c.select(other.id);
        c.beginGesture();
        c.update(other.copyWith(start: seconds(5)));
        if (cancel) {
          c.cancelGesture();
        } else {
          c.update(other);
          c.endGesture();
        }
        expect(c.layers, shortened);

        c.select(pause.id);
        c.update(pause);
        expect(c.layers.last, title);
        c.undo();
        expect(c.layers, shortened);
        c.redo();
        expect(c.layers.last, title);
        await c.flush();
        expect(errors, isEmpty);
      },
    );
  }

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

  test('speed edits remember pitch and default to preserving it on reload', () {
    for (final kind in [TimeKind.slowMotion, TimeKind.speedUp]) {
      final edit = TimeEdit.defaults(kind);
      expect(edit.preservePitch, isTrue);
      final legacy = edit.toJson()..remove('preservePitch');
      expect(TimeEdit.fromJson(legacy), edit);
      final changed = edit.copyWith(preservePitch: false);
      expect(changed, isNot(edit));
      final layer = timed(1, 2).copyWith(timing: changed);
      final restored = Caption.fromJson(layer.toJson());
      expect(restored, layer);
      expect(restored.timing!.preservePitch, isFalse);
    }
  });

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
        {'preservePitch': 'false'},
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
    expect(bar.end - parked, lessThanOrEqualTo(c.sourceFrame));
    final next = c.timeInsertionRange(TimeKind.speedUp, parked);
    expect(next.start, slow.end);
    expect(c.timeConflict(next.start, next.end), isNull);
    // Two frames before the end the playhead is still inside the edit.
    final inside = c.timeInsertionRange(
      TimeKind.speedUp,
      bar.end - c.sourceFrame * 2,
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
    // The beep masks the recording's own audio, so it stays on the footage.
    expect(beep.outputTime, isFalse);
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
    expect(movedWord.start, const Duration(milliseconds: 4200));
    expect(movedWord.end, const Duration(milliseconds: 6200));
    expect(find(beep), beep);
    final bar = c.timelineSpan(beep);
    expect((bar.start, bar.end), (movedWord.start, movedWord.end));
    expect(bar.validSound, isTrue);
    expect(bar.soundDuration, seconds(2));
    c.undo();
    expect(find(beep), beep);
    c.redo();
    expect(find(beep), beep);
    final layers = c.layers;
    await c.open(null);
    await c.open(first);
    expect(c.loadState, ProjectLoadState.loaded);
    expect(c.layers, layers);
    expect(errors, isEmpty);
  });

  group('a censor beep follows the footage', () {
    Duration ms(int value) => Duration(milliseconds: value);
    final censor = SoundSource(
      id: SoundSource.censorId,
      label: 'Censor beep',
      category: 'Comedy',
      samples: Int16List(96000),
    );
    ({Duration start, Duration end}) range(Caption layer) =>
        (start: layer.start, end: layer.end);
    Caption find(CaptionController c, Caption layer) =>
        c.layers.singleWhere((l) => l.id == layer.id);

    // Like the editor: a one-second beep at the playhead on the video
    // clock, then its right edge dragged on the timeline to [end].
    Caption placeBeep(CaptionController c, Duration start, Duration end) {
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: start,
        end: start + ms(1000),
        duration: ms(1000),
        outputTime: true,
      );
      final beep = c.selected!;
      // The bar under the playhead, which can be a later play.
      final spans = c.timeMap.timelineSpans(beep);
      c.select(beep.id, spanIndex: spans.indexWhere((s) => s.visibleAt(start)));
      final bar = c.timelineSpan(beep);
      final next = bar.trimTo(bar.start, end);
      c.update(c.timeMap.plan == null ? next : next.copyWith(outputTime: true));
      return c.selected!;
    }

    // The word under the beep is said from 2.25 to 2.75 s of the recording.
    const word = Caption(
      id: 0,
      text: 'Word',
      start: Duration(milliseconds: 2250),
      end: Duration(milliseconds: 2750),
    );

    List<({Duration start, Duration end})> beeps(CaptionController c) => [
      for (final layer in c.timeMap.project(c.layers))
        if (layer.isCensor) range(layer),
    ];

    // Every time the video plays the word, the beep plays and the original
    // audio is silent.
    void expectMasked(
      CaptionController c, {
      Caption spoken = word,
      String? as,
    }) {
      final said = c.timeMap.project([spoken]).map(range).toList();
      expect(said, isNotEmpty, reason: as);
      expect(beeps(c), said, reason: as);
      final played = c.timeMap.project(c.layers);
      for (final layer in played.where((l) => l.isCensor)) {
        expect(layer.validSound, isTrue, reason: as);
      }
      final mix = soundTrack(played, {censor.id: censor});
      for (final part in said) {
        final middle = (part.start + part.end) ~/ 2;
        expect(mix.background(middle.inMicroseconds * .048), 0, reason: as);
      }
    }

    test('placed in the editor, it covers the word in every play of a time '
        'edit added later', () async {
      final c = controller();
      await c.open(first);
      final beep = placeBeep(c, ms(2250), ms(2750));
      expect(beep.outputTime, isFalse);
      expect(range(beep), range(word));
      expect(beep.soundDuration, ms(500));
      for (final (timing, start, end) in [
        (TimeEdit.defaults(TimeKind.replay), 2000, 3000),
        (TimeEdit.defaults(TimeKind.stutter), 2200, 2800),
        (TimeEdit.defaults(TimeKind.boomerang), 2000, 3000),
        (TimeEdit.defaults(TimeKind.reverse), 2000, 4000),
        (TimeEdit.defaults(TimeKind.slowMotion), 2000, 3000),
        (TimeEdit.defaults(TimeKind.pause), 2500, 2500),
      ]) {
        expect(
          c.addTime(
            timing: timing,
            start: ms(start),
            end:
                ms(end) +
                (start == end ? TimeKind.pause.duration : Duration.zero),
          ),
          isTrue,
        );
        expect(find(c, beep), beep, reason: timing.kind.name);
        expectMasked(c, as: timing.kind.name);
        c.undo();
      }
      // Two plays of the word, and a beep on each.
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      expect(beeps(c), [
        (start: ms(2250), end: ms(2750)),
        (start: ms(3250), end: ms(3750)),
      ]);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('releasing a dragged beep after its second play disappears keeps '
        'the same words masked', () async {
      final c = controller();
      await c.open(first);
      final beep = placeBeep(c, ms(1800), ms(2200));
      c.addTime(
        timing: const TimeEdit(kind: TimeKind.replay, repeats: 2),
        start: ms(2000),
        end: ms(4000),
      );
      c.select(beep.id, spanIndex: 1);
      final bar = c.timelineSpan(beep);
      expect(range(bar), (start: ms(4000), end: ms(4200)));
      final dropped = bar.copyWith(
        start: ms(6500),
        end: ms(6700),
        outputTime: true,
      );
      c.beginGesture();
      c.update(dropped);
      expect(c.selection.span, 0);
      expect(range(c.selected!), (start: ms(4500), end: ms(4900)));
      c.update(dropped);
      c.endGesture();
      expect(range(c.selected!), (start: ms(4500), end: ms(4900)));
      expect(beeps(c), [(start: ms(6500), end: ms(6900))]);
      c.undo();
      expect(c.selected, beep);
      expect(c.selection.span, 1);
      await c.flush();
    });

    test('Instant Replay over the beep repeats it', () async {
      final c = controller();
      await c.open(first);
      placeBeep(c, ms(2250), ms(2750));
      final preset = FunPreset.builtIns(const {})
          .singleWhere((p) => p.id == 'instant-replay');
      final clock = c.timeMap;
      final placement = preset.place(timeline: clock, position: ms(2000));
      expect(c.addPreset(preset.name, placement.layers), isTrue);
      expectMasked(c);
      expect(beeps(c), hasLength(2));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a beep placed on a later play covers every play, also after adding '
        'one', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(2000),
          end: ms(4000),
        ),
        isTrue,
      );
      final replay = c.selected!;
      // The second play shows the word from 4.25 to 4.75 s.
      final beep = placeBeep(c, ms(4250), ms(4750));
      expect(beep.outputTime, isFalse);
      expect(range(beep), range(word));
      expectMasked(c);
      c.select(replay.id);
      c.update(replay.copyWith(timing: replay.timing!.copyWith(repeats: 3)));
      expectMasked(c);
      expect(beeps(c), hasLength(3));
      // Extending the Replay over more footage keeps the beep on the word.
      c.update(c.selected!.copyWith(start: ms(1500)));
      expectMasked(c);
      expect(find(c, beep), beep);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a beep from before this change stays on the recording when it is '
        'edited', () async {
      final c = controller();
      await c.open(first);
      // Projects from earlier versions keep beeps on the recording.
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(2250),
        end: ms(2850),
        duration: ms(600),
      );
      final beep = c.selected!;
      expect(beep.outputTime, isFalse);
      // A single play elsewhere puts the timeline on the video clock.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.speedUp),
          start: ms(6000),
          end: ms(8000),
        ),
        isTrue,
      );
      c.select(beep.id);
      final bar = c.timelineSpan(beep);
      c.update(bar.trimTo(bar.start, ms(2750)).copyWith(outputTime: true));
      final edited = find(c, beep);
      expect(edited.outputTime, isFalse);
      expect(range(edited), range(word));
      expect(edited.soundDuration, ms(500));
      expect(edited.validSound, isTrue);
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      expectMasked(c);
      await c.flush();
      expect(errors, isEmpty);
    });

    test(
      'dragging the right edge on a backward play moves that edge',
      () async {
        final c = controller();
        await c.open(first);
        final beep = placeBeep(c, ms(2250), ms(2750));
        expect(
          c.addTime(
            timing: TimeEdit.defaults(TimeKind.boomerang),
            start: ms(2000),
            end: ms(3000),
          ),
          isTrue,
        );
        c.select(beep.id, spanIndex: 1);
        final backward = c.timelineSpan(beep);
        expect(range(backward), (start: ms(3250), end: ms(3750)));
        c.update(
          backward.trimTo(backward.start, ms(3550)).copyWith(outputTime: true),
        );
        final edited = find(c, beep);
        expect(edited.outputTime, isFalse);
        // The backward play shows the end of the word first.
        expect(range(edited), (start: ms(2450), end: ms(2750)));
        expect(edited.validSound, isTrue);
        expect(beeps(c)[1], (start: ms(3250), end: ms(3550)));
        expectMasked(c, spoken: edited);
        await c.flush();
        expect(errors, isEmpty);
      },
    );

    test('placed on a backward play, it covers the word there', () async {
      final c = controller();
      await c.open(first);
      // Like the editor, a beep over the word where the video shows it.
      Caption beepAt(Duration start, Duration end) {
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: start,
          end: end,
          duration: ms(1000),
          outputTime: true,
        );
        return c.selected!;
      }

      // A Reverse over 2-4 s plays the word from 3.25 to 3.75 s.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: ms(2000),
          end: ms(4000),
        ),
        isTrue,
      );
      expect(c.timeMap.project([word]).map(range), [
        (start: ms(3250), end: ms(3750)),
      ]);
      var beep = beepAt(ms(3250), ms(3750));
      expect(beep.outputTime, isFalse);
      expect(range(beep), range(word));
      expectMasked(c, as: 'reverse');
      c.undo();
      // The editor's one-second beep needs more than the 0.75 s of the
      // Reverse left from the word. Ending on the word, it would also play
      // on the footage before the Reverse, ahead of the playhead, so it
      // starts after the Reverse instead.
      beep = beepAt(ms(3250), ms(4250));
      expect(range(beep), (start: ms(4000), end: ms(5000)));
      expect(beeps(c), [(start: ms(4000), end: ms(5000))]);
      c.undo();
      c.undo();
      expect(c.layers, isEmpty);

      // A Boomerang over 2-3 s plays it backward from 3.25 to 3.75 s.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.boomerang),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      beep = beepAt(ms(3250), ms(3750));
      expect(range(beep), range(word));
      expect(beeps(c), [
        (start: ms(2250), end: ms(2750)),
        (start: ms(3250), end: ms(3750)),
        (start: ms(4250), end: ms(4750)),
      ]);
      expectMasked(c, as: 'boomerang');
      await c.flush();
      expect(errors, isEmpty);
    });

    test('its bar inside a Reverse follows an edge or a drag', () async {
      final c = controller();
      await c.open(first);
      final beep = placeBeep(c, ms(2250), ms(2750));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: ms(2000),
          end: ms(4000),
        ),
        isTrue,
      );
      c.select(beep.id);
      final bar = c.timelineSpan(beep);
      expect(range(bar), (start: ms(3250), end: ms(3750)));
      // The bar is one play, so each change maps through the Reverse.
      for (final (step, edited, footage) in [
        ('left edge', bar.trimTo(ms(3350), bar.end), (2250, 2650)),
        ('right edge', bar.trimTo(bar.start, ms(3650)), (2350, 2750)),
        ('move', bar.copyWith(start: ms(3350), end: ms(3850)), (2150, 2650)),
      ]) {
        c.update(edited.copyWith(outputTime: true));
        final now = find(c, beep);
        expect(now.outputTime, isFalse, reason: step);
        expect(range(now), (
          start: ms(footage.$1),
          end: ms(footage.$2),
        ), reason: step);
        expect(now.validSound, isTrue, reason: step);
        expect(beeps(c), [range(edited)], reason: step);
        expectMasked(c, spoken: now, as: step);
        c.undo();
        expect(find(c, beep), beep, reason: step);
      }
      await c.flush();
      expect(errors, isEmpty);
    });

    test('dragged onto a reversed word, it covers the word', () async {
      final c = controller();
      await c.open(first);
      final beep = placeBeep(c, ms(1000), ms(1500));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: ms(2000),
          end: ms(4000),
        ),
        isTrue,
      );
      c.select(beep.id);
      final bar = c.timelineSpan(beep);
      // From before the Reverse onto the word it plays at 3.25-3.75 s.
      c.update(
        bar.copyWith(start: ms(3250), end: ms(3750)).copyWith(outputTime: true),
      );
      expect(range(find(c, beep)), range(word));
      expectMasked(c);
      // And on past the Reverse, where the video shows the recording again.
      c.select(beep.id);
      final reversed = c.timelineSpan(beep);
      c.update(
        reversed
            .copyWith(start: ms(5000), end: ms(5500))
            .copyWith(outputTime: true),
      );
      expect(range(find(c, beep)), (start: ms(5000), end: ms(5500)));
      expect(beeps(c), [(start: ms(5000), end: ms(5500))]);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('its right edge can reach into Slow Motion after it', () async {
      final c = controller();
      await c.open(first);
      final beep = placeBeep(c, ms(1000), ms(1500));
      // Slow Motion turns 2-3 s of the recording into 2-4 s of the video.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      c.select(beep.id);
      final bar = c.timelineSpan(beep);
      c.update(bar.trimTo(bar.start, ms(3000)).copyWith(outputTime: true));
      final now = find(c, beep);
      expect(range(now), (start: ms(1000), end: ms(2500)));
      expect(beeps(c), [(start: ms(1000), end: ms(3000))]);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('an edge dragged outward keeps what it covers in its other '
        'plays', () async {
      // Drag an edge of bar [span] of [layer] like the timeline does.
      void drag(
        CaptionController c,
        Caption layer,
        int span, {
        Duration? start,
        Duration? end,
      }) {
        c.select(layer.id, spanIndex: span);
        final bar = c.timelineSpan(find(c, layer));
        c.update(
          bar
              .trimTo(start ?? bar.start, end ?? bar.end)
              .copyWith(outputTime: true),
        );
      }

      List<({Duration start, Duration end})> bars(
        CaptionController c,
        Caption layer,
      ) => [
        for (final bar in c.timeMap.timelineSpans(find(c, layer))) range(bar),
      ];

      // The editor's one-second beep at 2.7 s, just before a Reverse over
      // 3-5 s, plays at 2.7-3 s and again backward at 4.3-5 s.
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: ms(3000),
          end: ms(5000),
        ),
        isTrue,
      );
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(2700),
        end: ms(3700),
        duration: ms(1000),
        outputTime: true,
      );
      final beep = c.selected!;
      expect(range(beep), (start: ms(2700), end: ms(3700)));
      final both = [
        (start: ms(2700), end: ms(3000)),
        (start: ms(4300), end: ms(5000)),
      ];
      expect(bars(c, beep), both);
      const frame = Duration(microseconds: 33333);
      // An edge pushed past the end of its play has no footage to add there.
      drag(c, beep, 0, end: ms(3000) + frame);
      expect(find(c, beep), beep, reason: 'first bar, right edge');
      drag(c, beep, 1, end: ms(5200));
      expect(find(c, beep), beep, reason: 'backward bar, right edge');
      expect(bars(c, beep), both);
      // Inside its play an outward edge still adds footage: the left edge of
      // the backward bar reaches later footage.
      drag(c, beep, 1, start: ms(4200));
      expect(range(find(c, beep)), (start: ms(2700), end: ms(3800)));
      expect(bars(c, beep), [
        (start: ms(2700), end: ms(3000)),
        (start: ms(4200), end: ms(5000)),
      ]);
      expectMasked(c, spoken: find(c, beep));

      // A beep and an older text on footage that a Replay over 3-4 s plays
      // twice.
      final replayed = controller();
      await replayed.open(second);
      replayed.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(2800),
        end: ms(3200),
        duration: ms(400),
      );
      final early = replayed.selected!;
      replayed.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(3800),
        end: ms(4300),
        duration: ms(500),
      );
      final late = replayed.selected!;
      replayed.add(start: ms(3800), end: ms(4300), text: 'Older');
      final older = replayed.selected!;
      expect(
        replayed.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(3000),
          end: ms(4000),
        ),
        isTrue,
      );
      expect(bars(replayed, early), [
        (start: ms(2800), end: ms(3200)),
        (start: ms(4000), end: ms(4200)),
      ]);
      for (final layer in [late, older]) {
        expect(bars(replayed, layer), [
          (start: ms(3800), end: ms(4000)),
          (start: ms(4800), end: ms(5300)),
        ]);
      }
      final before = replayed.layers;
      drag(replayed, late, 0, end: ms(4100));
      drag(replayed, older, 0, end: ms(4100));
      drag(replayed, early, 1, start: ms(3900));
      expect(replayed.layers, before);
      // The left edge of the second play still reaches earlier footage.
      drag(replayed, late, 1, start: ms(4700));
      expect(range(find(replayed, late)), (start: ms(3700), end: ms(4300)));
      await c.flush();
      await replayed.flush();
      expect(errors, isEmpty);
    });

    test('the keyboard moves its bar one frame at a time, also off the end '
        'of an edit or a hold', () async {
      for (final (name, timing, end, bar) in [
        ('Slow Motion', TimeEdit.defaults(TimeKind.slowMotion), 3000, 4000),
        ('Freeze & Skip', TimeEdit.defaults(TimeKind.freezeFrame), 2500, 3000),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        expect(
          c.addTime(timing: timing, start: ms(2000), end: ms(end)),
          isTrue,
          reason: name,
        );
        // The beep starts on the first frame after the edit.
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: ms(end),
          end: ms(end + 500),
          duration: ms(500),
        );
        final beep = c.selected!;
        var shown = c.timelineSpan(beep);
        expect(shown.start, ms(bar), reason: name);
        for (final direction in [-1, -1, -1, -1, 1, 1, 1, 1]) {
          final to = stepTimelineFrame(shown.start, c.frameRate, direction);
          c.select(beep.id);
          c.update(
            shown.copyWith(
              start: to,
              end: to + (shown.end - shown.start),
              outputTime: true,
            ),
          );
          c.select(beep.id);
          final next = c.timelineSpan(find(c, beep));
          final moved = next.start - shown.start;
          expect(moved.inMicroseconds.sign, direction, reason: name);
          expect(
            (next.start - to).abs(),
            lessThanOrEqualTo(const Duration(microseconds: 1)),
            reason: name,
          );
          final now = find(c, beep);
          expect(now.end - now.start, ms(500), reason: name);
          expect(now.validSound, isTrue, reason: name);
          shown = next;
        }
        // Back on the first frame after the edit.
        expect(range(find(c, beep)), range(beep), reason: name);
        await c.flush();
      }

      // A Pause holds one frame, so no footage starts on its hold after its
      // first frame. Toward the end the beep skips the hold, and toward the
      // start it comes back to where the hold begins.
      final c = controller();
      await c.open(await video('pause.mp4'));
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.pause),
          start: ms(3000),
          end: ms(3000) + TimeKind.pause.duration,
        ),
        isTrue,
      );
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(2900),
        end: ms(3400),
        duration: ms(500),
      );
      final beep = c.selected!;
      Duration press(int direction) {
        c.select(beep.id);
        final shown = c.timelineSpan(find(c, beep));
        final to = stepTimelineFrame(shown.start, c.frameRate, direction);
        c.update(
          shown.copyWith(
            start: to,
            end: to + (shown.end - shown.start),
            outputTime: true,
          ),
        );
        c.select(beep.id);
        return c.timelineSpan(find(c, beep)).start;
      }

      expect(
        [
          for (final direction in [1, 1, 1, 1, -1, -1, -1, -1])
            press(direction),
        ],
        [
          for (final us in [
            2933333,
            2966667,
            3000000,
            4000001,
            3000000,
            2966667,
            2933333,
            2900000,
          ])
            Duration(microseconds: us),
        ],
      );
      expect(range(find(c, beep)), range(beep));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('placed on a hold or the end of an edit that a Reverse follows, it '
        'covers what plays next', () async {
      const pause = TimeEdit(kind: TimeKind.pause);
      for (final (name, edits, at, footage, plays) in [
        (
          'Freeze & Skip',
          [
            (TimeEdit.defaults(TimeKind.freezeFrame), ms(2000), ms(2500)),
            (reverse, ms(2500), ms(4500)),
          ],
          ms(2500),
          (start: ms(3500), end: ms(4500)),
          ms(3000),
        ),
        (
          'Pause',
          [
            (pause, ms(2500), ms(2500) + TimeKind.pause.duration),
            (reverse, ms(2500) + TimeKind.pause.duration, ms(4500)),
          ],
          ms(3000),
          (start: ms(3500), end: ms(4500)),
          ms(3500) + TimeKind.pause.duration,
        ),
        (
          'Slow Motion',
          [
            (TimeEdit.defaults(TimeKind.slowMotion), ms(2000), ms(3000)),
            (reverse, ms(3000), ms(5000)),
          ],
          ms(3980),
          (start: ms(4000), end: ms(5000)),
          ms(4000),
        ),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        for (final (timing, start, end) in edits) {
          expect(
            c.addTime(timing: timing, start: start, end: end),
            isTrue,
            reason: name,
          );
        }
        // The editor's one-second beep at the playhead.
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: at,
          end: at + ms(1000),
          duration: ms(1000),
          outputTime: true,
        );
        final beep = c.selected!;
        expect(range(beep), footage, reason: name);
        // The Reverse plays the end of that footage first, right where
        // playback resumes.
        final heard = beeps(c).single;
        expect(heard.start, plays, reason: name);
        expect(
          (heard.end - heard.start - ms(1000)).abs(),
          lessThanOrEqualTo(const Duration(microseconds: 1)),
          reason: name,
        );
        await c.flush();
      }
      expect(errors, isEmpty);
    });

    test('a beep longer than the rest of a backward play never starts before '
        'the playhead', () async {
      const pause = TimeEdit(kind: TimeKind.pause);
      final slow = TimeEdit.defaults(TimeKind.slowMotion);
      final freeze = TimeEdit.defaults(TimeKind.freezeFrame);
      final boomerang = TimeEdit.defaults(TimeKind.boomerang);
      const us = Duration(microseconds: 1);
      for (final (name, edits, at, footage, plays) in [
        // Slow Motion turns 2-2.5 s into 2-3 s of the video, and a half
        // second Reverse plays at 3-3.5 s. At the end of the Slow Motion the
        // beep starts as the Reverse starts, with all of its footage.
        (
          'end of an edit',
          [(slow, ms(2000), ms(2500)), (reverse, ms(2500), ms(3000))],
          ms(2980),
          (start: ms(2500), end: ms(3500)),
          ms(3000),
        ),
        // Inside the Reverse only 0.3 s of it is left. The beep starts with
        // the footage after it.
        (
          'inside a Reverse',
          [(slow, ms(2000), ms(2500)), (reverse, ms(2500), ms(3000))],
          ms(3200),
          (start: ms(3000), end: ms(4000)),
          ms(3500),
        ),
        // On the first frame of a Reverse, after a Freeze & Skip.
        (
          'first frame of a Reverse',
          [(freeze, ms(1500), ms(2500)), (reverse, ms(2500), ms(3000))],
          ms(2500),
          (start: ms(2500), end: ms(3500)),
          ms(2500),
        ),
        // On a Pause hold, the beep starts as playback resumes with the
        // Reverse.
        (
          'Pause',
          [
            (pause, ms(2500), ms(2500) + us),
            (reverse, ms(2500) + us, ms(3000)),
          ],
          ms(3000),
          (start: ms(2500) + us, end: ms(3500) + us),
          ms(3500) + us,
        ),
        // A Boomerang over 2-3 s plays backward at 3-4 s and forward again
        // at 4-5 s. That last play also shows the footage of the backward
        // play, around the playhead, so the beep starts after the Boomerang.
        (
          'Boomerang',
          [(boomerang, ms(2000), ms(3000))],
          ms(3500),
          (start: ms(3000), end: ms(4000)),
          ms(5000),
        ),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        for (final (timing, start, end) in edits) {
          expect(
            c.addTime(timing: timing, start: start, end: end),
            isTrue,
            reason: name,
          );
        }
        // The editor's one-second beep at the playhead.
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: at,
          end: at + ms(1000),
          duration: ms(1000),
          outputTime: true,
        );
        final beep = c.selected!;
        expect(range(beep), footage, reason: name);
        expect(beep.validSound, isTrue, reason: name);
        // Where it plays around the playhead, it starts there or later and
        // plays its whole second in one go.
        final heard = beeps(c).firstWhere((b) => b.end > at);
        expect(heard.start, plays, reason: name);
        expect(
          (heard.end - heard.start - ms(1000)).abs(),
          lessThanOrEqualTo(const Duration(microseconds: 2)),
          reason: name,
        );
        await c.flush();
      }

      // A preset inserted there puts its beep on the same footage. Its
      // title moves on with it, so the beep starts under its title.
      final c = controller();
      await c.open(await video('preset.mp4'));
      expect(c.addTime(timing: slow, start: ms(2000), end: ms(2500)), isTrue);
      expect(
        c.addTime(timing: reverse, start: ms(2500), end: ms(3000)),
        isTrue,
      );
      expect(
        c.addPreset('Bleep', [
          Caption(id: 2, text: 'BLEEP', start: ms(3200), end: ms(3700)),
          Caption(
            id: 1,
            text: censor.label,
            start: ms(3200),
            end: ms(4200),
            soundId: censor.id,
            soundDuration: ms(1000),
            duck: 1,
          ),
        ], outputTime: true),
        isTrue,
      );
      final beep = c.layers.singleWhere((l) => l.isCensor);
      expect(range(beep), (start: ms(3000), end: ms(4000)));
      final title = c.layers.singleWhere((l) => l.text == 'BLEEP');
      expect(range(title), (start: ms(3500), end: ms(4000)));
      expect(c.timeMap.timelineSpans(beep).single.start, title.start);
      await c.flush();

      // A Reverse over 2-2.3 s, and the video ends at 2.5 s. A preset at
      // 2.15 s, cut to end with the video, would run past that end if it
      // moved on with its beep. It stays inside the video instead, and its
      // beep starts after the Reverse.
      final d = controller();
      await d.open(await video('preset-end.mp4'));
      expect(
        d.addTime(timing: reverse, start: ms(2000), end: ms(2300)),
        isTrue,
      );
      d.setFraming(start: Duration.zero, end: ms(2500), crop: null);
      expect(d.timeMap.timelineEnd, ms(2500));
      expect(
        d.addPreset('Bleep', [
          Caption(id: 2, text: 'BLEEP', start: ms(2150), end: ms(2500)),
          Caption(
            id: 1,
            text: censor.label,
            start: ms(2150),
            end: ms(2500),
            soundId: censor.id,
            soundDuration: ms(350),
            duck: 1,
          ),
        ], outputTime: true),
        isTrue,
      );
      expect(range(d.layers.singleWhere((l) => l.text == 'BLEEP')), (
        start: ms(2150),
        end: ms(2500),
      ));
      expect(range(d.layers.singleWhere((l) => l.isCensor)), (
        start: ms(2300),
        end: ms(2650),
      ));
      await d.flush();
      expect(errors, isEmpty);
    });

    test('at the end of the video a beep still plays from the playhead, and '
        'after a still frame that ends it nothing is added', () async {
      final boomerang = TimeEdit.defaults(TimeKind.boomerang);
      final freeze = TimeEdit.defaults(TimeKind.freezeFrame);
      const rounding = Duration(microseconds: 10);
      // Like the editor: a beep of [length] at the playhead [at].
      bool beepAt(CaptionController c, Duration at, Duration length) =>
          c.addSound(
            id: censor.id,
            label: censor.label,
            start: at,
            end: at + length,
            duration: length,
            outputTime: true,
          );
      Caption title(Duration at, Duration length) =>
          Caption(id: 2, text: 'BLEEP', start: at, end: at + length);
      Caption bleep(Duration at, Duration length) => Caption(
        id: 1,
        text: censor.label,
        start: at,
        end: at + length,
        soundId: censor.id,
        soundDuration: length,
        duck: 1,
      );

      for (final (name, cut, at, footage) in [
        // A Boomerang over 9.35-10 s ends the recording, so the video is
        // 11.3 s long. After playback the editor adds the beep over the last
        // second, from 10.3 s in the backward play. Nothing plays after the
        // Boomerang, so the beep ends on the frame shown at 10.3 s.
        ('Boomerang', ms(10000), ms(10300), (start: ms(8700), end: ms(9700))),
        // The same at 10.1 s.
        ('early', ms(10000), ms(10100), (start: ms(8900), end: ms(9900))),
        // A Boomerang over 3-3.9 s ends the cut, so the video is 5.7 s long.
        ('cut', ms(3900), ms(4300), (start: ms(2500), end: ms(3500))),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        final edit = name == 'cut'
            ? (start: ms(3000), end: ms(3900))
            : (start: ms(9350), end: ms(10000));
        expect(
          c.addTime(timing: boomerang, start: edit.start, end: edit.end),
          isTrue,
        );
        c.setFraming(start: Duration.zero, end: cut, crop: null);
        expect(beepAt(c, at, ms(1000)), isTrue, reason: name);
        final beep = c.selected!;
        expect(range(beep), footage, reason: name);
        // In the play under the playhead it starts there.
        expect(
          c.timeMap
              .timelineSpans(beep)
              .where((bar) => (bar.start - at).abs() <= rounding)
              .length,
          1,
          reason: name,
        );
        c.undo();
        // A preset puts its beep there too, under its title.
        expect(
          c.addPreset('Bleep', [
            title(at, ms(500)),
            bleep(at, ms(500)),
          ], outputTime: true),
          isTrue,
          reason: name,
        );
        final members = c.selectedGroup;
        expect(members, hasLength(2), reason: name);
        final placed = members.singleWhere((l) => l.isCensor);
        final shown = members.singleWhere((l) => !l.isCensor);
        expect(shown.start, at, reason: name);
        expect(
          c.timeMap
              .timelineSpans(placed)
              .any((bar) => (bar.start - at).abs() <= rounding),
          isTrue,
          reason: name,
        );
        await c.flush();
      }

      // A Freeze & Skip over 9.5-10 s ends the recording, or a cut at 9.8 s,
      // so nothing plays after its hold. A beep there has nothing to cover.
      for (final cut in [ms(10000), ms(9800)]) {
        final c = controller();
        await c.open(await video('freeze-${cut.inMilliseconds}.mp4'));
        expect(
          c.addTime(timing: freeze, start: ms(9500), end: ms(10000)),
          isTrue,
        );
        c.setFraming(start: Duration.zero, end: cut, crop: null);
        final before = c.layers;
        expect(beepAt(c, ms(9700), ms(300)), isFalse);
        expect(beepAt(c, ms(9600), ms(300)), isFalse);
        expect(
          c.addPreset('Bleep', [
            title(ms(9600), ms(300)),
            bleep(ms(9600), ms(300)),
          ], outputTime: true),
          isFalse,
        );
        expect(c.layers, same(before));
        // Before the hold a beep still fits.
        expect(beepAt(c, ms(9000), ms(300)), isTrue);
        await c.flush();
      }

      // A Boomerang over 0-1 s of a recording cut there plays backward at
      // 1-2 s, then forward again. Late in the backward play a beep ending on
      // the frame at the playhead would start before the recording does, so
      // it would be shorter and nothing is added. The same with a Boomerang
      // over 0.5-1.5 s, cut there, at 2.4 s.
      for (final (name, edit, at, preset) in [
        ('1.9 s', (start: 0, end: 1000), ms(1900), true),
        (
          'a frame before the end',
          (start: 0, end: 1000),
          const Duration(microseconds: 1966667),
          true,
        ),
        ('2.4 s', (start: 500, end: 1500), ms(2400), false),
      ]) {
        final c = controller();
        await c.open(await video('start-$name.mp4'));
        expect(
          c.addTime(
            timing: boomerang,
            start: ms(edit.start),
            end: ms(edit.end),
          ),
          isTrue,
          reason: name,
        );
        c.setFraming(start: Duration.zero, end: ms(edit.end), crop: null);
        final before = c.layers;
        expect(beepAt(c, at, ms(1000)), isFalse, reason: name);
        if (preset) {
          expect(
            c.addPreset('Bleep', [
              title(at, ms(500)),
              bleep(at, ms(500)),
            ], outputTime: true),
            isFalse,
            reason: name,
          );
        }
        expect(c.layers, same(before), reason: name);
        await c.flush();
      }
      expect(errors, isEmpty);
    });

    test('its right edge reaches the end of a video that a Reverse '
        'ends', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(timing: reverse, start: ms(8000), end: ms(10000)),
        isTrue,
      );
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(9500),
        end: ms(10000),
        duration: ms(500),
      );
      final beep = c.selected!;
      c.select(beep.id);
      final bar = c.timelineSpan(beep);
      expect(range(bar), (start: ms(8000), end: ms(8500)));
      expect(c.timeMap.timelineEnd, ms(10000));
      c.update(bar.trimTo(bar.start, ms(10000)).copyWith(outputTime: true));
      expect(range(find(c, beep)), (start: ms(8000), end: ms(10000)));
      expect(beeps(c), [(start: ms(8000), end: ms(10000))]);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('an edge dragged into a whole Reverse keeps all or none of '
        'it', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(timing: reverse, start: ms(3000), end: ms(5000)),
        isTrue,
      );
      // One bar from 2.7 s on the video, through the Reverse, to 5.3 s.
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(2700),
        end: ms(5300),
        duration: ms(2600),
      );
      final beep = c.selected!;
      c.select(beep.id);
      final bar = c.timelineSpan(beep);
      expect(range(bar), range(beep));
      for (final (edited, footage) in [
        (bar.trimTo(ms(3100), bar.end), (start: ms(3000), end: ms(5300))),
        (bar.trimTo(ms(3999), bar.end), (start: ms(3000), end: ms(5300))),
        (bar.trimTo(ms(4100), bar.end), (start: ms(5000), end: ms(5300))),
        (bar.trimTo(bar.start, ms(3500)), (start: ms(2700), end: ms(3000))),
      ]) {
        c.select(beep.id);
        c.update(edited.copyWith(outputTime: true));
        final now = find(c, beep);
        final reason = 'to ${edited.start}-${edited.end}';
        expect(range(now), footage, reason: reason);
        expect(beeps(c), [range(now)], reason: reason);
        c.undo();
      }
      await c.flush();
      expect(errors, isEmpty);
    });

    test('nudging a group keeps its beep under its title at the end of an '
        'edit', () async {
      final c = controller();
      await c.open(first);
      // Slow Motion turns 2-3 s of the recording into 2-4 s of the video.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(4100),
        end: ms(4600),
        duration: ms(500),
        outputTime: true,
      );
      final beep = c.selected!;
      c.add(start: ms(4100), end: ms(4600), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      var footage = find(c, beep).start;
      for (var press = 0; press < 8; press++) {
        final start = c.timelineGroupBounds!.start;
        expect(
          c.moveGroup(
            stepTimelineFrame(start, c.frameRate, -1),
            timeline: true,
          ),
          isTrue,
        );
        final now = find(c, beep);
        expect(now.start, lessThan(footage), reason: 'press $press');
        expect(now.end - now.start, ms(500));
        final bar = c.timeMap.timelineSpans(now).first;
        expect(
          (bar.start - find(c, title).start).abs(),
          lessThanOrEqualTo(const Duration(microseconds: 10)),
          reason: 'press $press',
        );
        footage = now.start;
      }
      await c.flush();
      expect(errors, isEmpty);
    });

    test('the arrow keys move a group across repeats and holds with its beep '
        'under its title', () async {
      const us = Duration(microseconds: 1);
      final instant = FunPreset.builtIns(const {})
          .singleWhere((p) => p.id == 'instant-replay');
      for (final (name, timing, length) in [
        // Shorter than the beep, so it skips the end of the Reverse.
        ('short Reverse', reverse, 300),
        ('Reverse', reverse, 1000),
        ('Boomerang', TimeEdit.defaults(TimeKind.boomerang), 600),
        ('Replay', const TimeEdit(kind: TimeKind.replay), 900),
        ('Stutter', TimeEdit.defaults(TimeKind.stutter), 120),
        ('Instant Replay', null, 0),
        ('Pause', const TimeEdit(kind: TimeKind.pause), 0),
        ('Freeze & Skip', TimeEdit.defaults(TimeKind.freezeFrame), 500),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        if (timing == null) {
          final clock = c.timeMap;
          final placement = instant.place(timeline: clock, position: ms(3000));
          expect(c.addPreset(instant.name, placement.layers), isTrue);
        } else {
          expect(
            c.addTime(
              timing: timing,
              start: ms(3000),
              end: ms(3000) + (length == 0 ? us : ms(length)),
            ),
            isTrue,
            reason: name,
          );
        }
        // The edits end here on the video, where the recording plays on.
        final last = c.layers
            .where((l) => l.isTime)
            .map((l) => l.end)
            .reduce((a, b) => a > b ? a : b);
        final edits = c.timeMap.timelineEnd - (c.duration - last);
        Caption beepAt(Duration start, Duration length) {
          c.addSound(
            id: censor.id,
            label: censor.label,
            start: start,
            end: start + length,
            duration: length,
            outputTime: true,
          );
          return c.selected!;
        }

        final beep = beepAt(ms(2000), ms(500));
        c.add(start: ms(2000), end: ms(2500), text: 'BLEEP', outputTime: true);
        final title = c.selected!;
        // Two more beeps, alone in their group, keep their spacing on the
        // recording.
        final early = beepAt(ms(1500), ms(300));
        final late = beepAt(ms(1900), ms(400));
        // The members of each group, with where a play of each beep starts
        // from the start of the title.
        for (final grouped in <Map<Caption, Duration> Function()>[
          () => {beep: Duration.zero, title: Duration.zero},
          () => {early: Duration.zero, late: Duration.zero},
          // One beep 250 ms into the title and one 400 ms before it.
          () {
            final at = find(c, title).start;
            return {
              title: Duration.zero,
              beepAt(at + ms(250), ms(500)): ms(250),
              beepAt(at - ms(400), ms(300)): -ms(400),
            };
          },
        ]) {
          final offsets = grouped();
          final group = offsets.keys.toList();
          final ids = {for (final layer in group) layer.id};
          expect(c.groupLayers(ids, 'Bleep'), isTrue, reason: name);
          c.selectGroup(ids.first);
          final titled = ids.contains(title.id);
          final spacing = find(c, late).start - find(c, early).start;
          Duration position() =>
              titled ? find(c, title).start : c.timelineGroupBounds!.start;
          var presses = 0;
          for (final direction in [1, -1]) {
            bool more() => direction > 0
                ? position() < edits + ms(300)
                : position() > ms(2000);
            while (more()) {
              final reason =
                  '$name, ${titled ? 'title' : 'beeps'}, press ${++presses} '
                  'toward $direction';
              expect(presses, lessThan(400), reason: reason);
              final before = position();
              expect(
                c.moveGroup(
                  stepTimelineFrame(
                    c.timelineGroupBounds!.start,
                    c.frameRate,
                    direction,
                  ),
                  timeline: true,
                  stopAtEdits: true,
                ),
                isTrue,
                reason: reason,
              );
              final moved = position() - before;
              expect(moved.inMicroseconds.sign, direction, reason: reason);
              for (final layer in group.where((l) => l.isCensor)) {
                final now = find(c, layer);
                expect(
                  now.end - now.start,
                  layer.end - layer.start,
                  reason: reason,
                );
                expect(now.validSound, isTrue, reason: reason);
              }
              if (!titled) {
                expect(
                  find(c, late).start - find(c, early).start,
                  spacing,
                  reason: reason,
                );
                continue;
              }
              // One of the plays of each beep keeps its place under the
              // title.
              for (final MapEntry(key: layer, value: offset)
                  in offsets.entries) {
                if (!layer.isCensor) continue;
                expect(
                  c.timeMap
                      .timelineSpans(find(c, layer))
                      .map(
                        (bar) =>
                            (bar.start - find(c, title).start - offset).abs(),
                      )
                      .reduce((a, b) => a < b ? a : b),
                  lessThanOrEqualTo(const Duration(microseconds: 10)),
                  reason: '$reason, beep at $offset',
                );
              }
            }
          }
          c.ungroup();
        }
        await c.flush();
      }
      expect(errors, isEmpty);
    });

    test('a title keeps two beeps in their places across two Reverses, by key '
        'and by drag', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(timing: reverse, start: ms(3000), end: ms(3900)),
        isTrue,
      );
      expect(
        c.addTime(timing: reverse, start: ms(3900), end: ms(4500)),
        isTrue,
      );
      Caption beepAt(Duration start, Duration length) {
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: start,
          end: start + length,
          duration: length,
          outputTime: true,
        );
        return c.selected!;
      }

      // A beep under the title and a shorter one 400 ms before it.
      final under = beepAt(ms(2000), ms(500));
      c.add(start: ms(2000), end: ms(2500), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      final before = beepAt(ms(1600), ms(300));
      expect(c.groupLayers({under.id, title.id, before.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      void expectInPlace(String reason) {
        for (final (beep, offset) in [(under, ms(0)), (before, -ms(400))]) {
          final now = find(c, beep);
          expect(now.end - now.start, beep.end - beep.start, reason: reason);
          expect(
            c.timeMap
                .timelineSpans(now)
                .map((bar) => (bar.start - find(c, title).start - offset).abs())
                .reduce((a, b) => a < b ? a : b),
            lessThanOrEqualTo(const Duration(microseconds: 10)),
            reason: '$reason, beep at $offset',
          );
        }
      }

      expect(c.moveGroup(ms(2900), timeline: true), isTrue);
      expect(find(c, title).start, ms(3300));
      expectInPlace('moved');
      for (final direction in [1, -1]) {
        for (var press = 1; press <= 40; press++) {
          final reason = 'press $press toward $direction';
          final at = find(c, title).start;
          expect(
            c.moveGroup(
              stepTimelineFrame(
                c.timelineGroupBounds!.start,
                c.frameRate,
                direction,
              ),
              timeline: true,
              stopAtEdits: true,
            ),
            isTrue,
            reason: reason,
          );
          expect(
            (find(c, title).start - at).inMicroseconds.sign,
            direction,
            reason: reason,
          );
          expectInPlace(reason);
        }
      }
      // A drag moves the group to where the pointer is, step by step.
      c.beginGesture();
      var dragged = 0;
      for (var step = 0; step <= 60; step++) {
        final start = ms(2600) + ms(20) * step;
        if (!c.moveGroup(start, timeline: true)) continue;
        dragged++;
        expectInPlace('drag to $start');
      }
      c.endGesture();
      expect(dragged, greaterThan(40));
      expect(find(c, title).start, greaterThan(ms(3500)));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('beeps alone in a group step through a Reverse one frame at a time '
        'and keep their spacing', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(timing: reverse, start: ms(3000), end: ms(4000)),
        isTrue,
      );
      Caption beepAt(Duration start, Duration length) {
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: start,
          end: start + length,
          duration: length,
          outputTime: true,
        );
        return c.selected!;
      }

      final early = beepAt(ms(2500), ms(300));
      final late = beepAt(ms(2900), ms(400));
      expect(c.groupLayers({early.id, late.id}, 'Bleep'), isTrue);
      c.selectGroup(early.id);
      final starts = <int>[];
      while (c.timelineGroupBounds!.start < ms(4050)) {
        expect(
          c.moveGroup(
            stepTimelineFrame(c.timelineGroupBounds!.start, c.frameRate, 1),
            timeline: true,
            stopAtEdits: true,
          ),
          isTrue,
        );
        expect(find(c, late).start - find(c, early).start, ms(400));
        starts.add(
          (c.timelineGroupBounds!.start.inMicroseconds / 1000).round(),
        );
      }
      // Inside the Reverse the later beep shows first. Both beeps play there
      // backward until the group starts 200 ms into it. The next frame would
      // put the earlier beep before the Reverse, so the group goes on to
      // where the Reverse ends.
      expect(starts.sublist(starts.indexOf(3000)), [
        3000,
        3033,
        3067,
        3100,
        3133,
        3167,
        3200,
        4000,
        4033,
        4067,
      ]);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a group moves on past a run of short Reverses until every beep '
        'starts in its place', () async {
      final c = controller();
      await c.open(first);
      // Five Reverses of 350 ms from 3 s. Late in one, a 300 ms beep cannot
      // start, so it starts with the next one.
      for (var i = 0; i < 5; i++) {
        expect(
          c.addTime(
            timing: reverse,
            start: ms(3000 + 350 * i),
            end: ms(3350 + 350 * i),
          ),
          isTrue,
        );
      }
      Caption beepAt(Duration start) {
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: start,
          end: start + ms(300),
          duration: ms(300),
          outputTime: true,
        );
        return c.selected!;
      }

      // A beep under the title and one 200 ms into it.
      final under = beepAt(ms(2000));
      c.add(start: ms(2000), end: ms(2500), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      final inside = beepAt(ms(2200));
      expect(c.groupLayers({under.id, title.id, inside.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      // Moved to 2.95 s, the later beep lands late in the first Reverse, and
      // so on: whenever one beep moves on, the other cannot start. They
      // first both start after the last Reverse.
      expect(c.moveGroup(ms(2950), timeline: true), isTrue);
      expect(find(c, title).start, ms(4750));
      expect(range(find(c, under)), (start: ms(4750), end: ms(5050)));
      expect(range(find(c, inside)), (start: ms(4950), end: ms(5250)));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a moved group keeps an older layer of every Replay play in step '
        'when its beep plays backward', () async {
      final c = controller();
      await c.open(first);
      // An older title on the recording, which a Replay over 3-4 s then
      // shows twice.
      c.add(start: ms(3200), end: ms(3400), text: 'Older');
      final older = c.selected!;
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(3000),
          end: ms(4000),
        ),
        isTrue,
      );
      expect(
        c.addTime(timing: reverse, start: ms(1000), end: ms(2000)),
        isTrue,
      );
      // A beep and its title on the Reverse, which plays its footage
      // backward.
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(1500),
        end: ms(1800),
        duration: ms(300),
        outputTime: true,
      );
      final beep = c.selected!;
      expect(range(beep), (start: ms(1200), end: ms(1500)));
      c.add(start: ms(1500), end: ms(1800), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({older.id, beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      List<Duration> plays(Caption layer) => [
        for (final bar in c.timeMap.timelineSpans(find(c, layer))) bar.start,
      ];
      expect(plays(older), [ms(3200), ms(4200)]);
      expect(
        c.moveGroup(
          stepTimelineFrame(c.timelineGroupBounds!.start, c.frameRate, 1),
          timeline: true,
        ),
        isTrue,
      );
      // Everything moves one frame later, the older title in both plays.
      const step = Duration(microseconds: 33333);
      expect(find(c, title).start, ms(1500) + step);
      expect(plays(beep), [ms(1500) + step]);
      for (final (i, bar) in plays(older).indexed) {
        expect(
          (bar - ms(3200 + 1000 * i) - step).abs(),
          lessThanOrEqualTo(const Duration(microseconds: 1)),
          reason: 'play $i',
        );
      }
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a group dragged onto a backward play puts its beep under the '
        'title', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: ms(2000),
          end: ms(4000),
        ),
        isTrue,
      );
      final beep = placeBeep(c, ms(5000), ms(5500));
      c.add(start: ms(5000), end: ms(5500), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      // The title moves over the reversed word.
      expect(c.moveGroup(ms(3250), timeline: true), isTrue);
      expect(range(find(c, title)), (start: ms(3250), end: ms(3750)));
      final moved = find(c, beep);
      expect(moved.outputTime, isFalse);
      expect(range(moved), range(word));
      expect(beeps(c), [(start: ms(3250), end: ms(3750))]);
      expectMasked(c);
      await c.flush();
      expect(errors, isEmpty);
    });

    test(
      'Group, Ungroup and Add to group never change what it covers',
      () async {
        final c = controller();
        await c.open(first);
        final beep = placeBeep(c, ms(2250), ms(2750));
        expect(
          c.addTime(
            timing: const TimeEdit(kind: TimeKind.replay),
            start: ms(2000),
            end: ms(3000),
          ),
          isTrue,
        );
        final replay = c.selected!;
        c.add(start: ms(3000), end: ms(4000), text: 'AGAIN', outputTime: true);
        final title = c.selected!;
        final covered = beeps(c);
        expect(covered, hasLength(2));
        void same(String step) {
          expect(c.layers.where((l) => l.isCensor), hasLength(1), reason: step);
          final now = find(c, beep);
          expect(
            (now.start, now.end, now.outputTime),
            (beep.start, beep.end, false),
            reason: step,
          );
          expect(beeps(c), covered, reason: step);
          expectMasked(c, as: step);
        }

        expect(c.groupingSplits({replay.id, beep.id}), 0);
        expect(c.groupLayers({replay.id, beep.id}, 'Bleep'), isTrue);
        same('group');
        c.ungroup();
        same('ungroup');
        expect(c.groupLayers({replay.id, title.id}, 'Again'), isTrue);
        final group = find(c, replay).groupId!;
        expect(c.groupingSplits({beep.id}, group: group), 0);
        expect(c.addToGroup({beep.id}, group), isTrue);
        expect(find(c, beep).groupId, group);
        same('add to group');
        expect(c.removeFromGroup(beep.id), isTrue);
        same('remove from group');
        await c.flush();
        expect(errors, isEmpty);
      },
    );

    test('moving a group with a Replay after adding Slow Motion keeps the '
        'beep on every play', () async {
      final c = controller();
      await c.open(first);
      final beep = placeBeep(c, ms(2250), ms(2750));
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      final replay = c.selected!;
      expect(c.groupLayers({replay.id, beep.id}, 'Bleep'), isTrue);
      // Slow Motion before the group adds one second to the video.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: Duration.zero,
          end: ms(1000),
        ),
        isTrue,
      );
      expectMasked(c);
      c.selectGroup(replay.id);
      expect(c.timelineGroupBounds?.start, ms(3000));
      expect(c.moveGroup(ms(5000), timeline: true), isTrue);
      // The reaction moved to 4-5 s of the recording, which plays twice from
      // 5 s on the video, and the beep with it.
      final moved = find(c, beep);
      expect(moved.outputTime, isFalse);
      expect(range(moved), (start: ms(4250), end: ms(4750)));
      expect(beeps(c), [
        (start: ms(5250), end: ms(5750)),
        (start: ms(6250), end: ms(6750)),
      ]);
      expectMasked(c, spoken: moved);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('moving a group without time edits keeps the beep on the '
        'recording', () async {
      final c = controller();
      await c.open(first);
      // Slow Motion over the first second adds one second to the video.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: Duration.zero,
          end: ms(1000),
        ),
        isTrue,
      );
      // The recording at 4 s plays at 5 s.
      final beep = placeBeep(c, ms(5000), ms(5500));
      expect(range(beep), (start: ms(4000), end: ms(4500)));
      c.add(start: ms(5000), end: ms(6000), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      expect(c.timelineGroupBounds?.start, ms(5000));
      expect(c.moveGroup(ms(7000), timeline: true), isTrue);
      final moved = find(c, beep);
      expect(moved.outputTime, isFalse);
      // The video at 7 s shows the recording at 6 s.
      expect(range(moved), (start: ms(6000), end: ms(6500)));
      expect(range(find(c, title)), (start: ms(7000), end: ms(8000)));
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(6000),
          end: ms(7000),
        ),
        isTrue,
      );
      expectMasked(c, spoken: moved);
      expect(beeps(c), hasLength(2));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a group stops where its beep would run out of footage', () async {
      final c = controller();
      await c.open(first);
      // Slow Motion over the last second makes the video 11 s long.
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: ms(9000),
          end: ms(10000),
        ),
        isTrue,
      );
      final beep = placeBeep(c, ms(4000), ms(5000));
      c.add(start: ms(4000), end: ms(5000), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      final before = c.layers;
      // At 10 s the video shows the recording at 9.5 s, and the beep needs
      // one second of it.
      expect(c.moveGroup(ms(10000), timeline: true), isFalse);
      expect(c.layers, before);
      expect(c.moveGroup(ms(9000), timeline: true), isTrue);
      expect(range(find(c, beep)), (start: ms(9000), end: ms(10000)));
      expect(find(c, beep).outputTime, isFalse);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a beep within a millisecond of its title starts exactly under it '
        'once the group moves', () async {
      final c = controller();
      await c.open(first);
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(2000) + const Duration(microseconds: 500),
        end: ms(2500) + const Duration(microseconds: 500),
        duration: ms(500),
        outputTime: true,
      );
      final beep = c.selected!;
      c.add(start: ms(2000), end: ms(2500), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      expect(
        c.moveGroup(
          stepTimelineFrame(c.timelineGroupBounds!.start, c.frameRate, 1),
          timeline: true,
        ),
        isTrue,
      );
      final moved = find(c, title);
      expect(moved.start, greaterThan(ms(2000)));
      expect(c.timeMap.timelineSpans(find(c, beep)).single.start, moved.start);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a duplicated group puts the copied beep under the copied '
        'title', () async {
      const slack = Duration(microseconds: 10);
      // The copied beep plays from where its bar lands, not on the footage
      // the length of the group later.
      bool under(CaptionController c, Caption beep, Duration at) => c.timeMap
          .timelineSpans(beep)
          .any((bar) => (bar.start - at).abs() <= slack);
      for (final (name, timing, start, end) in [
        ('Pause', const TimeEdit(kind: TimeKind.pause), 2000, 2000),
        ('Slow Motion', TimeEdit.defaults(TimeKind.slowMotion), 2000, 2300),
        ('Stutter', TimeEdit.defaults(TimeKind.stutter), 2000, 2300),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        // The editor's beep under a title at 1.53 s, before the edit.
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: ms(1530),
          end: ms(2030),
          duration: ms(500),
          outputTime: true,
        );
        final beep = c.selected!;
        c.add(start: ms(1530), end: ms(2030), text: 'BLEEP', outputTime: true);
        final title = c.selected!;
        expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
        expect(
          c.addTime(
            timing: timing,
            start: ms(start),
            end: start == end
                ? ms(start) + const Duration(microseconds: 1)
                : ms(end),
          ),
          isTrue,
          reason: name,
        );
        c.selectGroup(title.id);
        final original = c.selectedGroup;
        final groupEnd = c.timelineGroupBounds!.end;
        expect(c.duplicateGroup(), isTrue, reason: name);
        for (final layer in original) {
          expect(find(c, layer), layer, reason: name);
        }
        final copy = c.selectedGroup;
        final copiedTitle = copy.singleWhere((l) => !l.isCensor);
        final copiedBeep = copy.singleWhere((l) => l.isCensor);
        expect(copiedTitle.start, greaterThanOrEqualTo(groupEnd), reason: name);
        expect(copiedBeep.outputTime, isFalse, reason: name);
        expect(copiedBeep.end - copiedBeep.start, ms(500), reason: name);
        expect(under(c, copiedBeep, copiedTitle.start), isTrue, reason: name);
        await c.flush();
      }

      // A Replay over 3-3.3 s plays its footage at 3-3.3 s and again at
      // 3.3-3.6 s. The copy of a title with a beep 250 ms into it lands at
      // 3.316667 s, where the copied beep also shows 50 ms before the
      // title, in the first play. Moved, it keeps the place it was copied
      // to, 250 ms into the title.
      final c = controller();
      await c.open(await video('Replay.mp4'));
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(3000),
          end: ms(3300),
        ),
        isTrue,
      );
      const at = Duration(microseconds: 2266667);
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: at + ms(250),
        end: at + ms(750),
        duration: ms(500),
        outputTime: true,
      );
      final beep = c.selected!;
      c.add(start: at, end: at + ms(500), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({beep.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      expect(c.duplicateGroup(), isTrue);
      Caption copied(bool censored) =>
          c.selectedGroup.singleWhere((l) => l.isCensor == censored);
      expect(copied(false).start, const Duration(microseconds: 3316667));
      expect(under(c, copied(true), copied(false).start - ms(50)), isTrue);
      expect(under(c, copied(true), copied(false).start + ms(250)), isTrue);
      expect(
        c.moveGroup(
          stepTimelineFrame(c.timelineGroupBounds!.start, c.frameRate, 1),
          timeline: true,
        ),
        isTrue,
      );
      expect(under(c, copied(true), copied(false).start + ms(250)), isTrue);
      // Back where it was copied to, it keeps that place also when another
      // group moves first.
      final copy = c.selected!.groupId;
      c.undo();
      c.selectGroup(c.layers.firstWhere((l) => l.groupId == copy).id);
      expect(copied(false).start, const Duration(microseconds: 3316667));
      expect(under(c, copied(true), copied(false).start - ms(50)), isTrue);
      c.selectGroup(title.id);
      expect(
        c.moveGroup(
          stepTimelineFrame(c.timelineGroupBounds!.start, c.frameRate, -1),
          timeline: true,
        ),
        isTrue,
      );
      c.selectGroup(c.layers.firstWhere((l) => l.groupId == copy).id);
      expect(
        c.moveGroup(
          stepTimelineFrame(c.timelineGroupBounds!.start, c.frameRate, 1),
          timeline: true,
        ),
        isTrue,
      );
      expect(under(c, copied(true), copied(false).start + ms(250)), isTrue);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('copied beeps under a copied title never play on top of each '
        'other', () async {
      List<({Duration start, Duration end})> played(CaptionController c) =>
          beeps(c)..sort((a, b) => a.start.compareTo(b.start));
      bool stacked(List<({Duration start, Duration end})> parts) => [
        for (var i = 1; i < parts.length; i++)
          parts[i].start < parts[i - 1].end,
      ].any((overlap) => overlap);
      Caption beepAt(CaptionController c, int start, int length) {
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: ms(start),
          end: ms(start + length),
          duration: ms(length),
          outputTime: true,
        );
        return c.selected!;
      }

      // Speed Up over 4-4.5 s of the recording plays it at 4-4.25 s of the
      // video. Beeps at 3.8 and 4.05 s cover 3.8-4.1 s and 4.1-4.4 s of the
      // recording, so the first plays at 3.8-4.05 s and the second right
      // after it. Copied under a title 0.5 s later, outside the Speed Up,
      // both would play 0.3 s, and the first copy would still play when
      // the second starts.
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.speedUp),
          start: ms(4000),
          end: ms(4500),
        ),
        isTrue,
      );
      final one = beepAt(c, 3800, 300);
      final two = beepAt(c, 4050, 300);
      c.add(start: ms(3800), end: ms(4300), text: 'BLEEP', outputTime: true);
      final title = c.selected!;
      expect(c.groupLayers({one.id, two.id, title.id}, 'Bleep'), isTrue);
      c.selectGroup(title.id);
      expect(stacked(played(c)), isFalse);
      final before = c.layers;
      expect(c.canDuplicateGroup, isFalse);
      expect(c.duplicateGroup(), isFalse);
      expect(c.layers, same(before));

      // Beeps that already play together in the group copy as they are.
      final d = controller();
      await d.open(second);
      final low = beepAt(d, 2000, 300);
      final high = beepAt(d, 2200, 300);
      d.add(start: ms(2000), end: ms(2500), text: 'BLEEP', outputTime: true);
      final label = d.selected!;
      expect(d.groupLayers({low.id, high.id, label.id}, 'Bleep'), isTrue);
      d.selectGroup(label.id);
      expect(d.canDuplicateGroup, isTrue);
      expect(d.duplicateGroup(), isTrue);
      expect(played(d), [
        (start: ms(2000), end: ms(2300)),
        (start: ms(2200), end: ms(2500)),
        (start: ms(2500), end: ms(2800)),
        (start: ms(2700), end: ms(3000)),
      ]);

      // Beeps that play together for 50 ms never get copies that play
      // together much longer. Slow Motion over 4-4.5 s of the recording
      // would stretch copies placed under a title right after the group.
      final e = c;
      while (e.canUndo) {
        e.undo();
      }
      expect(e.layers, isEmpty);
      expect(
        e.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: ms(4000),
          end: ms(4500),
        ),
        isTrue,
      );
      final lower = beepAt(e, 3440, 300);
      final upper = beepAt(e, 3690, 300);
      e.add(start: ms(3440), end: ms(3940), text: 'BLEEP', outputTime: true);
      final caption = e.selected!;
      expect(e.groupLayers({lower.id, upper.id, caption.id}, 'Bleep'), isTrue);
      e.selectGroup(caption.id);
      Duration together(List<Caption> pair) {
        final [a, b] = [
          for (final layer in pair) e.timeMap.project([layer]).single,
        ];
        final start = a.start > b.start ? a.start : b.start;
        final end = a.end < b.end ? a.end : b.end;
        return start < end ? end - start : Duration.zero;
      }

      final originals = e.layers.where((l) => l.isCensor).toList();
      final overlap = together(originals);
      expect(overlap, ms(50));
      final allowed = e.canDuplicateGroup;
      expect(e.duplicateGroup(), allowed);
      if (allowed) {
        final copies = e.layers
            .where((l) => l.isCensor && !originals.contains(l))
            .toList();
        expect(copies, hasLength(2));
        expect(together(copies), lessThanOrEqualTo(overlap + e.sourceFrame));
      }
      await c.flush();
      await d.flush();
      expect(errors, isEmpty);
    });

    test('a preset saved with a beep next to a Replay plays it once per '
        'word', () async {
      final library = FunLibrary(directory: folder);
      await library.open({});
      final c = controller();
      await c.open(first);
      placeBeep(c, ms(2250), ms(2750));
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      final seen = played(c);
      final preset = await library.save('Bleep', c.layers, timeline: c.timeMap);
      final saved = preset.layers.where((l) => l.isCensor).toList();
      expect(saved, hasLength(1));
      expect(saved.single.outputTime, isFalse);
      while (c.canUndo) {
        c.undo();
      }
      expect(c.layers, isEmpty);
      final clock = c.timeMap;
      final placement = preset.place(timeline: clock, position: ms(2000));
      expect(c.addPreset(preset.name, placement.layers), isTrue);
      expect(c.layers.where((l) => l.isCensor), hasLength(1));
      expect(played(c), seen);
      expectMasked(c);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a preset without time edits puts its beep on the footage', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: const TimeEdit(kind: TimeKind.replay),
          start: ms(2000),
          end: ms(3000),
        ),
        isTrue,
      );
      // A recipe of a title and a beep, inserted on the second play.
      final recipe = FunPreset(
        id: 'custom-bleep',
        name: 'Bleep',
        layers: [
          const Caption(
            id: 1,
            text: 'OOPS',
            start: Duration.zero,
            end: Duration(milliseconds: 500),
          ),
          Caption(
            id: 2,
            text: censor.label,
            start: Duration.zero,
            end: ms(500),
            soundId: censor.id,
            soundDuration: ms(500),
            duck: 1,
          ),
        ],
      );
      final clock = c.timeMap;
      final placement = recipe.place(timeline: clock, position: ms(3250));
      expect(
        c.addPreset(recipe.name, placement.layers, outputTime: true),
        isTrue,
      );
      final beep = c.layers.singleWhere((l) => l.isCensor);
      expect(beep.outputTime, isFalse);
      expect(range(beep), range(word));
      expect(c.layers.singleWhere((l) => l.isText).outputTime, isTrue);
      expectMasked(c);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a beep saved on the video clock by an earlier build is copied onto '
        'its footage', () async {
      await store.writeProject(
        await store.identify(first),
        CaptionProject(
          layers: [
            Caption(
              id: 1,
              text: censor.label,
              start: ms(2250),
              end: ms(2750),
              outputTime: true,
              soundId: censor.id,
              soundDuration: ms(500),
              duck: 1,
            ),
          ],
        ),
      );
      final c = controller();
      await c.open(first);
      expect(c.loadState, ProjectLoadState.loaded);
      final beep = c.layers.single;
      c.select(beep.id);
      final copy = c.duplicate()!;
      expect(copy.outputTime, isFalse);
      expect(range(copy), (start: ms(2750), end: ms(3250)));
      expect(find(c, beep), beep);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a beep saved on the video clock by an earlier build is copied onto '
        'its footage with its group', () async {
      await store.writeProject(
        await store.identify(first),
        CaptionProject(
          layers: [
            Caption(
              id: 1,
              text: censor.label,
              start: ms(2250),
              end: ms(2750),
              outputTime: true,
              soundId: censor.id,
              soundDuration: ms(500),
              duck: 1,
              groupId: 1,
              groupName: 'Bleep',
            ),
            Caption(
              id: 2,
              text: 'BLEEP',
              start: ms(2000),
              end: ms(3000),
              outputTime: true,
              groupId: 1,
              groupName: 'Bleep',
            ),
          ],
        ),
      );
      final c = controller();
      await c.open(first);
      expect(c.loadState, ProjectLoadState.loaded);
      final layers = c.layers;
      c.selectGroup(1);
      expect(c.canDuplicateGroup, isTrue);
      expect(c.duplicateGroup(), isTrue);
      final copies = c.layers.where((l) => !layers.contains(l)).toList();
      expect(copies, hasLength(2));
      final copy = copies.singleWhere((l) => l.isCensor);
      expect(copy.outputTime, isFalse);
      expect(range(copy), (start: ms(3250), end: ms(3750)));
      expect(copy.validSound, isTrue);
      expect(range(copies.singleWhere((l) => l.isText)), (
        start: ms(3000),
        end: ms(4000),
      ));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('at the playhead the frame on screen decides a beep, before it '
        'moves back from the end of the video', () async {
      const frame = Duration(microseconds: 33333);
      // Like the editor: a one-second beep at the playhead [at].
      bool beepAt(CaptionController c, Duration at) => c
          .addSoundAt(
            id: censor.id,
            label: censor.label,
            duration: ms(1000),
            at: at,
          )
          .added;

      // Freeze & Skip with a 500 ms hold over 9.5-10 s of the recording
      // ends the video, or a cut at 8 s ends it on a hold over 7.5-8 s.
      // Nothing plays after the hold, also on its last frames and after
      // playback, so no beep is added.
      for (final (name, edit, cut) in [
        ('recording', 9500, 10000),
        ('cut', 7500, 8000),
      ]) {
        final c = controller();
        await c.open(await video('freeze-$name.mp4'));
        expect(
          c.addTime(
            timing: TimeEdit(kind: TimeKind.freezeFrame, hold: ms(500)),
            start: ms(edit),
            end: ms(edit + 500),
          ),
          isTrue,
        );
        c.setFraming(start: Duration.zero, end: ms(cut), crop: null);
        final end = c.timeMap.timelineEnd;
        expect(end, ms(cut), reason: name);
        final before = c.layers;
        for (final at in [
          end - ms(300),
          end - frame * 2,
          end - ms(50),
          end - frame,
          end,
        ]) {
          expect(beepAt(c, at), isFalse, reason: '$name at $at');
          expect(c.layers, same(before), reason: '$name at $at');
        }
        // Another sound there still moves back to the last second.
        expect(c.timeMap.insertionRange(end - ms(50), ms(1000)), (
          start: end - ms(1000),
          end: end,
        ));
        await c.flush();
      }

      // On a plain clip, a beep on the last frame or after playback still
      // moves back to the last second.
      final plain = controller();
      await plain.open(await video('plain.mp4'));
      for (final at in [ms(10000) - frame, ms(10000)]) {
        expect(beepAt(plain, at), isTrue, reason: '$at');
        expect(range(plain.selected!), (start: ms(9000), end: ms(10000)));
        plain.undo();
      }

      // A Pause on the last frame leaves one frame of footage after its
      // hold, and Slow Motion that ends the video shows little footage in
      // its last frames. The beep moves back the same way and keeps its
      // length, so it ends with the video instead of shrinking to a sliver.
      final paused = controller();
      await paused.open(await video('pause.mp4'));
      final hold = paused.timeInsertionRange(TimeKind.pause, ms(10000));
      expect(
        paused.addTime(
          timing: TimeEdit.defaults(TimeKind.pause),
          start: hold.start,
          end: hold.end,
        ),
        isTrue,
      );
      final slow = controller();
      await slow.open(await video('slow.mp4'));
      expect(
        slow.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: ms(9000),
          end: ms(10000),
        ),
        isTrue,
      );
      for (final (name, c, at) in [
        ('on the hold', paused, ms(10500)),
        ('after the Pause', paused, paused.timeMap.timelineEnd),
        ('Slow Motion', slow, slow.timeMap.timelineEnd - frame),
        ('after Slow Motion', slow, slow.timeMap.timelineEnd),
      ]) {
        expect(beepAt(c, at), isTrue, reason: name);
        final beep = c.selected!;
        expect(range(beep), (start: ms(9000), end: ms(10000)), reason: name);
        expect(beep.soundDuration, ms(1000), reason: name);
        c.undo();
      }

      // On the first frame of a Reverse that ends the video, the beep plays
      // backward from there.
      final reversed = controller();
      await reversed.open(await video('reverse.mp4'));
      expect(
        reversed.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: ms(9000),
          end: ms(10000),
        ),
        isTrue,
      );
      expect(beepAt(reversed, ms(9000)), isTrue);
      final backward = reversed.selected!;
      expect(range(backward), (start: ms(9000), end: ms(10000)));
      expect(reversed.timeMap.timelineSpans(backward).single.start, ms(9000));
      for (final c in [plain, paused, slow, reversed]) {
        await c.flush();
      }
      expect(errors, isEmpty);
    });

    test(
      'a beep in the leading margin seeks to the start of the cut',
      () async {
        final c = controller();
        await c.open(first);
        c.setFraming(start: ms(2000), end: ms(9000), crop: null);
        final added = c.addSoundAt(
          id: censor.id,
          label: censor.label,
          duration: ms(1000),
          at: ms(1500),
        );
        expect(added, (start: ms(2000), added: true));
        expect(range(c.selected!), (start: ms(2000), end: ms(3000)));
        await c.flush();
      },
    );

    test('a beep moved back into Reverse masks the word after it', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(timing: reverse, start: ms(8000), end: ms(9500)),
        isTrue,
      );
      final added = c.addSoundAt(
        id: censor.id,
        label: censor.label,
        duration: ms(1000),
        at: ms(9750),
      );
      // The last second of the recording plays in two pieces. The
      // reversed half starts at 8 s. The other half covers the cursor.
      expect(added, (start: ms(8000), added: true));
      expect(range(c.selected!), (start: ms(9000), end: ms(10000)));
      expect(beeps(c), [
        (start: ms(8000), end: ms(8500)),
        (start: ms(9500), end: ms(10000)),
      ]);
      final mix = soundTrack(c.timeMap.project(c.layers), {censor.id: censor});
      expect(mix.background(9.75 * 48000), 0);
      expect(mix.background(8.9 * 48000), 1);
      await c.flush();
    });

    test('a beep on the last frames of a fully reversed recording needs '
        'enough earlier footage for the whole tone', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: Duration.zero,
          end: first.duration,
        ),
        isTrue,
      );
      final before = c.layers;
      for (final at in [ms(9900), ms(9950), ms(9999), first.duration]) {
        final beep = c.addSoundAt(
          id: censor.id,
          label: censor.label,
          duration: ms(1000),
          at: at,
        );
        expect(beep.added, isFalse, reason: 'At $at');
        expect(c.layers, same(before));
      }
      await c.flush();
    });

    test('a beep near the end keeps its length and ends with the cut, also '
        'where the video plays the footage faster', () async {
      const frame = Duration(microseconds: 33333);
      final cases = [
        // With 0.1 to 1 s of footage after the playhead.
        ('plain, 0.5 s left', <(TimeEdit, int, int)>[], null, 9500, 9000),
        ('plain, 0.97 s left', <(TimeEdit, int, int)>[], null, 9033, 9000),
        // 0.5x over 9-10 s: the playhead at 9.5 s shows 9.25 s.
        (
          'Slow Motion',
          [(TimeEdit.defaults(TimeKind.slowMotion), 9000, 10000)],
          null,
          9500,
          9000,
        ),
        // The second play of a Replay over 9.5-10 s shows 9.533 s.
        (
          'Replay',
          [(TimeEdit.defaults(TimeKind.replay), 9500, 10000)],
          null,
          10033,
          9000,
        ),
        // A cut at 9.8 s that ends on a Pause.
        ('cut on a Pause', <(TimeEdit, int, int)>[], 9800, 9300, 8800),
        // 2x over 8-10 s ends the video at 9 s. At 8.5 s one second of
        // footage still plays, so the beep starts at the playhead.
        (
          'Speed Up, 1 s left',
          [(TimeEdit.defaults(TimeKind.speedUp), 8000, 10000)],
          null,
          8500,
          9000,
        ),
        (
          'Speed Up, 1.2 s left',
          [(TimeEdit.defaults(TimeKind.speedUp), 8000, 10000)],
          null,
          8400,
          8800,
        ),
      ];
      for (final (name, edits, cut, at, from) in cases) {
        final c = controller();
        await c.open(await video('${name.replaceAll(RegExp(r'\W'), '')}.mp4'));
        for (final (edit, start, end) in edits) {
          expect(
            c.addTime(timing: edit, start: ms(start), end: ms(end)),
            isTrue,
          );
        }
        if (cut != null) {
          c.setFraming(start: Duration.zero, end: ms(cut), crop: null);
          final hold = c.timeInsertionRange(
            TimeKind.pause,
            c.timeMap.timelineEnd,
          );
          expect(
            c.addTime(
              timing: TimeEdit.defaults(TimeKind.pause),
              start: hold.start,
              end: hold.end,
            ),
            isTrue,
          );
        }
        final added = c.addSoundAt(
          id: censor.id,
          label: censor.label,
          duration: ms(1000),
          at: ms(at),
        );
        expect(added.added, isTrue, reason: name);
        final beep = c.selected!;
        expect(range(beep), (
          start: ms(from),
          end: ms(from + 1000),
        ), reason: name);
        expect(beep.soundDuration, ms(1000), reason: name);
        expect(
          added.start,
          c.timeMap.timelineSpans(beep).first.start,
          reason: name,
        );
        await c.flush();
      }

      // A video that ends on footage played 2x, 4x or on a Speed Ramp. On
      // its last frame or after playback the full one-second beep moves
      // back, and its last bar ends with the video.
      for (final (name, edit) in [
        ('2x', TimeEdit.defaults(TimeKind.speedUp)),
        ('4x', TimeEdit(kind: TimeKind.speedUp, speed: 4)),
        ('ramp', TimeEdit.defaults(TimeKind.speedRamp)),
      ]) {
        final c = controller();
        await c.open(await video('fast-$name.mp4'));
        expect(
          c.addTime(timing: edit, start: ms(8000), end: ms(10000)),
          isTrue,
        );
        final end = c.timeMap.timelineEnd;
        for (final at in [end - frame, end]) {
          expect(
            c
                .addSoundAt(
                  id: censor.id,
                  label: censor.label,
                  duration: ms(1000),
                  at: at,
                )
                .added,
            isTrue,
            reason: '$name at $at',
          );
          final beep = c.selected!;
          expect(range(beep), (start: ms(9000), end: ms(10000)), reason: name);
          expect(beep.soundDuration, ms(1000), reason: name);
          expect(c.timeMap.timelineSpans(beep).last.end, end, reason: name);
          c.undo();
        }
        await c.flush();
      }
      expect(errors, isEmpty);
    });

    test('a duplicated group with a time edit stays inside a trimmed '
        'video', () async {
      // The video ends at 5.4 s of the recording. A Pause at 4 s and a
      // member that plays on from there are grouped. After the group, the
      // copied member would play past the end of the video, so the copy
      // goes before the group.
      for (final kind in ['sound', 'title', 'beep']) {
        final c = controller();
        await c.open(await video('$kind.mp4'));
        c.setFraming(start: Duration.zero, end: ms(5400), crop: null);
        final at = c.timeInsertionRange(TimeKind.pause, ms(4000));
        expect(
          c.addTime(
            timing: TimeEdit.defaults(TimeKind.pause),
            start: at.start,
            end: at.end,
          ),
          isTrue,
        );
        final pause = c.selected!;
        switch (kind) {
          case 'sound':
            c.addSound(
              id: 'bass',
              label: 'Bass',
              start: ms(4000),
              end: ms(6000),
              duration: ms(2000),
              outputTime: true,
            );
          case 'title':
            c.add(start: ms(4000), end: ms(6000), text: 'Hi', outputTime: true);
          default:
            c.addSound(
              id: censor.id,
              label: censor.label,
              start: ms(4000),
              end: ms(5000),
              duration: ms(1000),
              outputTime: true,
            );
        }
        final member = c.selected!;
        expect(c.groupLayers({pause.id, member.id}, 'Intro'), isTrue);
        c.selectGroup(pause.id);
        expect(c.canDuplicateGroup, isTrue, reason: kind);
        expect(c.duplicateGroup(), isTrue, reason: kind);
        final end = c.timeMap.timelineEnd;
        for (final layer in c.layers) {
          expect(
            layer.end,
            lessThanOrEqualTo(layer.outputTime ? end : c.framing.end),
            reason: '$kind: ${range(layer)} in a video ending at $end',
          );
        }
        final copied = c.selectedGroup.singleWhere((l) => l.isTime);
        expect(copied.start, lessThan(find(c, pause).start), reason: kind);
        await c.flush();
      }

      // Speed Up over 0.5-1.5 s of a video cut at 4 s, grouped with a bass
      // at 0.5-2 s. A copy after the group speeds up more footage, so the
      // video it makes ends earlier, and every copied member must still end
      // inside that video.
      final fast = controller();
      await fast.open(await video('fast.mp4'));
      fast.setFraming(start: Duration.zero, end: ms(4000), crop: null);
      expect(
        fast.addTime(
          timing: TimeEdit.defaults(TimeKind.speedUp),
          start: ms(500),
          end: ms(1500),
        ),
        isTrue,
      );
      final speed = fast.selected!;
      expect(
        fast.addSound(
          id: 'bass',
          label: 'Bass',
          start: ms(500),
          end: ms(2000),
          duration: ms(1500),
          outputTime: true,
        ),
        isTrue,
      );
      expect(fast.groupLayers({speed.id, fast.selected!.id}, 'Rush'), isTrue);
      fast.selectGroup(speed.id);
      final copies = fast.canDuplicateGroup;
      expect(fast.duplicateGroup(), copies);
      final fastEnd = fast.timeMap.timelineEnd;
      for (final layer in fast.layers) {
        expect(
          layer.end,
          lessThanOrEqualTo(layer.outputTime ? fastEnd : fast.framing.end),
          reason: 'Speed Up: ${range(layer)} in a video ending at $fastEnd',
        );
      }
      await fast.flush();

      // A video cut at 1.2 s with a Pause at its start and a two-second
      // sound. A copy after the group would play past the end, and before
      // it the copy would start before the video.
      final c = controller();
      await c.open(await video('short.mp4'));
      c.setFraming(start: Duration.zero, end: ms(1200), crop: null);
      final at = c.timeInsertionRange(TimeKind.pause, Duration.zero);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.pause),
          start: at.start,
          end: at.end,
        ),
        isTrue,
      );
      final pause = c.selected!;
      expect(
        c.addSound(
          id: 'bass',
          label: 'Bass',
          start: Duration.zero,
          end: ms(2000),
          duration: ms(2000),
          outputTime: true,
        ),
        isTrue,
      );
      expect(c.groupLayers({pause.id, c.selected!.id}, 'Intro'), isTrue);
      c.selectGroup(pause.id);
      final before = c.layers;
      expect(c.canDuplicateGroup, isFalse);
      expect(c.duplicateGroup(), isFalse);
      expect(c.layers, same(before));

      // Without the cut, the copy goes after the group.
      final d = controller();
      await d.open(await video('whole.mp4'));
      final whole = d.timeInsertionRange(TimeKind.pause, ms(4000));
      expect(
        d.addTime(
          timing: TimeEdit.defaults(TimeKind.pause),
          start: whole.start,
          end: whole.end,
        ),
        isTrue,
      );
      final original = d.selected!;
      d.addSound(
        id: 'bass',
        label: 'Bass',
        start: ms(4000),
        end: ms(6000),
        duration: ms(2000),
        outputTime: true,
      );
      expect(d.groupLayers({original.id, d.selected!.id}, 'Intro'), isTrue);
      d.selectGroup(original.id);
      expect(d.duplicateGroup(), isTrue);
      final copy = d.selectedGroup.singleWhere((l) => l.isTime);
      expect(copy.start, greaterThan(original.start));
      expect(range(find(d, original)), range(original));
      for (final layer in d.layers.where((l) => l.outputTime)) {
        expect(layer.end, lessThanOrEqualTo(d.timeMap.timelineEnd));
      }
      await c.flush();
      await d.flush();
      expect(errors, isEmpty);
    });

    test('a title and beep saved as a preset without time edits play '
        'together where it is inserted', () async {
      // Like the editor: save the layers, read the library back and insert
      // the preset at [at] on the video.
      Future<List<Caption>> saveAndInsert(
        CaptionController c,
        List<Caption> layers,
        Duration at,
      ) async {
        final saving = FunLibrary(directory: folder);
        await saving.open({});
        final saved = await c.savePreset(saving, 'Bleep', layers);
        final library = FunLibrary(directory: folder);
        await library.open({});
        final preset = library.presets.singleWhere((p) => p.id == saved.id);
        final clock = c.timeMap;
        final placement = preset.place(timeline: clock, position: at);
        expect(
          c.addPreset(preset.name, placement.layers, outputTime: true),
          isTrue,
        );
        return c.selectedGroup;
      }

      // Each inserted beep's first bar starts with its title.
      void expectUnder(CaptionController c, List<Caption> inserted, String as) {
        final titles = [
          for (final layer in inserted)
            if (layer.isText) layer.start,
        ]..sort();
        final bars = [
          for (final layer in inserted)
            if (layer.isCensor) c.timeMap.timelineSpans(layer).first.start,
        ]..sort();
        expect(bars, hasLength(titles.length), reason: as);
        for (final (i, title) in titles.indexed) {
          expect(
            (bars[i] - title).abs(),
            lessThanOrEqualTo(ms(1)),
            reason: '$as: beep at ${bars[i]}, title at $title',
          );
        }
      }

      Caption beepAt(CaptionController c, int start, int length) {
        expect(
          c.addSound(
            id: censor.id,
            label: censor.label,
            start: ms(start),
            end: ms(start + length),
            duration: ms(length),
            outputTime: true,
          ),
          isTrue,
        );
        return c.selected!;
      }

      Caption titleAt(CaptionController c, int start, int length) {
        c.add(
          start: ms(start),
          end: ms(start + length),
          text: 'Word',
          outputTime: true,
        );
        return c.selected!;
      }

      // A Reverse over 2-4 s plays a one-second beep at 2.2 s from the end
      // of its footage, and a Replay over 2-3 s plays a beep on its second
      // play a second after its footage.
      for (final (name, edit, end, at, length) in [
        ('Reverse', TimeKind.reverse, 4000, 2200, 1000),
        ('Replay', TimeKind.replay, 3000, 3200, 300),
      ]) {
        final c = controller();
        await c.open(await video('$name.mp4'));
        expect(
          c.addTime(
            timing: TimeEdit.defaults(edit),
            start: ms(2000),
            end: ms(end),
          ),
          isTrue,
        );
        final title = titleAt(c, at, length);
        final beep = beepAt(c, at, length);
        expect(beep.outputTime, isFalse);
        expectUnder(c, await saveAndInsert(c, [title, beep], ms(6000)), name);
        // Saved from their group, they play together too.
        c.undo();
        expect(c.groupLayers({title.id, beep.id}, 'Bleep'), isTrue);
        c.selectGroup(title.id);
        expectUnder(
          c,
          await saveAndInsert(c, c.selectedGroup, ms(6000)),
          '$name group',
        );
        await c.flush();
      }

      // Two pairs with a Pause between them, not saved with them.
      final c = controller();
      await c.open(first);
      final hold = c.timeInsertionRange(TimeKind.pause, ms(3000));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.pause),
          start: hold.start,
          end: hold.end,
        ),
        isTrue,
      );
      final pairs = [
        titleAt(c, 1000, 300),
        beepAt(c, 1000, 300),
        titleAt(c, 5000, 300),
        beepAt(c, 5000, 300),
      ];
      final inserted = await saveAndInsert(c, pairs, ms(6000));
      expect(
        [
          for (final layer in inserted)
            if (layer.isText) layer.start,
        ]..sort(),
        [ms(6000), ms(10000)],
      );
      expectUnder(c, inserted, 'across a Pause');

      // Beeps alone keep their spacing on the recording, and with a time
      // edit they stay on the recording with it.
      final beeps = [pairs[1], pairs[3]];
      expect(c.presetLayers(beeps, map: c.timeMap), same(beeps));
      final timed = [c.layers.singleWhere((l) => l.isTime), ...pairs];
      expect(c.presetLayers(timed, map: c.timeMap), same(timed));

      // Without time edits, the beep keeps its place under the title.
      final d = controller();
      await d.open(second);
      final title = titleAt(d, 2000, 500);
      final beep = beepAt(d, 2250, 250);
      final plain = await saveAndInsert(d, [title, beep], ms(6000));
      final copy = plain.singleWhere((l) => l.isCensor);
      expect(range(copy), (start: ms(6250), end: ms(6500)));

      // A Replay over 5-6 s plays at 5-6 and 6-7 s of the video. Titles at
      // 4.2 and 5.2 s and a beep under the second one, at 5.2 and 6.2 s, are
      // grouped. A move there and back makes the group remember the beep's
      // play, one second after the first title. Saved with the second title
      // alone, the beep stays under that title.
      final e = controller();
      await e.open(await video('partial.mp4'));
      expect(
        e.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: ms(5000),
          end: ms(6000),
        ),
        isTrue,
      );
      final early = titleAt(e, 4200, 300);
      final late = titleAt(e, 5200, 300);
      final under = beepAt(e, 5200, 300);
      expect(
        [for (final span in e.timeMap.timelineSpans(under)) span.start],
        [ms(5200), ms(6200)],
      );
      expect(e.groupLayers({early.id, late.id, under.id}, 'Words'), isTrue);
      e.selectGroup(early.id);
      final start = e.timelineGroupBounds!.start;
      const step = Duration(microseconds: 33333);
      expect(
        e.moveGroup(start + step, timeline: true, stopAtEdits: true),
        isTrue,
      );
      expect(e.moveGroup(start, timeline: true, stopAtEdits: true), isTrue);
      final part = [
        for (final layer in e.layers)
          if (layer.id == late.id || layer.id == under.id) layer,
      ];
      expectUnder(e, await saveAndInsert(e, part, ms(8000)), 'part of a group');
      await c.flush();
      await d.flush();
      await e.flush();
      expect(errors, isEmpty);
    });

    test('in a group with a time edit, a beep follows its title across a '
        'speed change or a Pause', () async {
      // Slow Motion at half speed over the first second of the recording
      // makes the video a second longer. A title at 3-4.2 s, a beep under
      // its last 200 ms and a Pause at 5 s are grouped. Group start at 1 s
      // and a drag there move the title two seconds on the video, but the
      // footage only one and a half.
      for (final drag in [false, true]) {
        final c = controller();
        await c.open(await video('slow-$drag.mp4'));
        expect(
          c.addTime(
            timing: TimeEdit.defaults(TimeKind.slowMotion),
            start: Duration.zero,
            end: ms(1000),
          ),
          isTrue,
        );
        final at = c.timeInsertionRange(TimeKind.pause, ms(5000));
        expect(
          c.addTime(
            timing: TimeEdit.defaults(TimeKind.pause),
            start: at.start,
            end: at.end,
          ),
          isTrue,
        );
        final pause = c.selected!;
        c.add(start: ms(3000), end: ms(4200), text: 'word', outputTime: true);
        final title = c.selected!;
        c.addSound(
          id: censor.id,
          label: censor.label,
          start: ms(4000),
          end: ms(4200),
          duration: ms(200),
          outputTime: true,
        );
        final beep = c.selected!;
        expect(
          c.groupLayers({pause.id, title.id, beep.id}, 'Title and time'),
          isTrue,
        );
        c.selectGroup(pause.id);
        expect(
          c.moveGroup(ms(1000), timeline: true, stopAtEdits: drag),
          isTrue,
        );
        final moved = find(c, title);
        expect(moved.start, ms(1000));
        // The beep still covers the last 200 ms of the title, and the Pause
        // stays two seconds after it.
        final bar = c.timeMap.timelineSpans(find(c, beep)).first;
        expect((bar.start - ms(2000)).abs(), lessThanOrEqualTo(ms(1)));
        expect(bar.end - bar.start, ms(200));
        expect(
          c.timeMap.timelineSpans(find(c, pause)).first.start,
          ms(3000),
          reason: 'drag: $drag',
        );
        await c.flush();
      }

      // A Pause outside the group at 2 s of the recording holds the video
      // at 2-3 s. A title at 4-5.2 s, a beep under its last 200 ms and a
      // Pause at 6.5 s are grouped. Where the beep would start on that
      // hold, the group stays where it is. Elsewhere it moves, and the beep
      // and the Pause keep their places from the title.
      final c = controller();
      await c.open(await video('pause.mp4'));
      final outside = c.timeInsertionRange(TimeKind.pause, ms(2000));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.pause),
          start: outside.start,
          end: outside.end,
        ),
        isTrue,
      );
      c.add(start: ms(4000), end: ms(5200), text: 'word', outputTime: true);
      final title = c.selected!;
      c.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(5000),
        end: ms(5200),
        duration: ms(200),
        outputTime: true,
      );
      final beep = c.selected!;
      final inside = c.timeInsertionRange(TimeKind.pause, ms(6500));
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.pause),
          start: inside.start,
          end: inside.end,
        ),
        isTrue,
      );
      final pause = c.selected!;
      expect(c.groupLayers({pause.id, title.id, beep.id}, 'Hold'), isTrue);
      c.selectGroup(title.id);
      final before = c.layers;
      expect(c.moveGroup(ms(1500), timeline: true), isFalse);
      expect(c.layers, same(before));
      for (final start in [ms(2500), ms(500)]) {
        expect(c.moveGroup(start, timeline: true), isTrue, reason: '$start');
        expect(find(c, title).start, start);
        final bar = c.timeMap.timelineSpans(find(c, beep)).first.start;
        expect((bar - start - ms(1000)).abs(), lessThanOrEqualTo(ms(1)));
        final hold = c.timeMap.timelineSpans(find(c, pause)).first.start;
        expect((hold - start - ms(2500)).abs(), lessThanOrEqualTo(ms(1)));
      }

      // A beep on the second play of the group's own Replay keeps covering
      // the same words in both plays when the group moves past Slow Motion.
      final d = controller();
      await d.open(await video('replay.mp4'));
      expect(
        d.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: ms(6000),
          end: ms(7000),
        ),
        isTrue,
      );
      expect(
        d.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: ms(4000),
          end: ms(5000),
        ),
        isTrue,
      );
      final replay = d.selected!;
      d.add(start: ms(5250), end: ms(5750), text: 'word', outputTime: true);
      final said = d.selected!;
      d.addSound(
        id: censor.id,
        label: censor.label,
        start: ms(5250),
        end: ms(5750),
        duration: ms(500),
        outputTime: true,
      );
      final bleep = d.selected!;
      expect(range(bleep), (start: ms(4250), end: ms(4750)));
      expect(d.groupLayers({replay.id, said.id, bleep.id}, 'Again'), isTrue);
      d.selectGroup(replay.id);
      expect(d.moveGroup(ms(9000), timeline: true), isTrue);
      final shift = find(d, replay).start - replay.start;
      expect(shift, greaterThan(Duration.zero));
      expect(range(find(d, bleep)), (
        start: ms(4250) + shift,
        end: ms(4750) + shift,
      ));
      expect(d.timeMap.timelineSpans(find(d, bleep)), hasLength(2));
      expect(
        d.timeMap.timelineSpans(find(d, bleep)).last.start,
        find(d, said).start,
      );

      // The group's own Pause at 3 s holds the video before its title at
      // 4.5-5 s, with a beep under the title. The beep lands on the video
      // that the moved Pause makes, so it stays under its title.
      for (final drag in [false, true]) {
        final e = controller();
        await e.open(await video('before-$drag.mp4'));
        final hold = e.timeInsertionRange(TimeKind.pause, ms(3000));
        expect(
          e.addTime(
            timing: TimeEdit.defaults(TimeKind.pause),
            start: hold.start,
            end: hold.end,
          ),
          isTrue,
        );
        final own = e.selected!;
        e.add(start: ms(4500), end: ms(5000), text: 'word', outputTime: true);
        final word = e.selected!;
        e.addSound(
          id: censor.id,
          label: censor.label,
          start: ms(4500),
          end: ms(5000),
          duration: ms(500),
          outputTime: true,
        );
        final hidden = e.selected!;
        expect(range(hidden), (start: ms(3500), end: ms(4000)));
        expect(
          e.groupLayers({own.id, word.id, hidden.id}, 'Late word'),
          isTrue,
        );
        e.selectGroup(own.id);
        for (final start in [ms(1000), ms(5000), ms(2000)]) {
          expect(
            e.moveGroup(start, timeline: true, stopAtEdits: drag),
            isTrue,
            reason: 'drag: $drag, $start',
          );
          final title = find(e, word).start;
          expect(title, start + ms(1500));
          final bar = e.timeMap.timelineSpans(find(e, hidden)).first;
          expect(
            (bar.start - title).abs(),
            lessThanOrEqualTo(ms(1)),
            reason: 'drag: $drag, $start',
          );
          expect(bar.end - bar.start, ms(500));
        }
        await e.flush();
      }
      await c.flush();
      await d.flush();
      expect(errors, isEmpty);
    });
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

  test('trim keeps the selected play and visible bar in sync', () async {
    final c = controller();
    await c.open(first);
    c.add(start: seconds(3), end: seconds(4), text: 'Replay');
    final title = c.selected!;
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.replay),
        start: seconds(2),
        end: seconds(5),
      ),
      isTrue,
    );
    c.select(title.id, spanIndex: 1);
    expect(c.timelineSpan(title).start, seconds(6));
    c.setFraming(start: seconds(5), end: seconds(10), crop: null);
    expect(c.timelineSpan(title).start, seconds(3));
    expect(c.selection.span, 0);
    c.undo();
    expect(c.selection.span, 1);
    expect(c.timelineSpan(title).start, seconds(6));
    c.redo();
    expect(c.selection.span, 0);
    await c.flush();
  });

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
      expect(c.selection.span, 1);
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
      expect(c.selection.span, 1);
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

  test(
    'a group covers all plays even when a single replay pass is selected',
    () async {
      final c = controller();
      await c.open(first);
      c.add(text: 'First', start: seconds(1), end: seconds(2));
      c.add(text: 'Again', start: seconds(3), end: seconds(4));
      final last = c.selected!;
      expect(c.groupLayers({c.layers.first.id, last.id}, 'Together'), isTrue);
      c.addTime(
        timing: const TimeEdit(kind: TimeKind.replay),
        start: seconds(2),
        end: seconds(5),
      );
      c.select(last.id, spanIndex: 1);
      expect(c.selectionBounds(), (start: seconds(6), end: seconds(7)));
      expect(c.groupBounds, (start: seconds(1), end: seconds(4)));
      expect(c.timelineGroupBounds, (start: seconds(1), end: seconds(7)));
      expect(c.selectionBounds(group: true), (
        start: seconds(1),
        end: seconds(7),
      ));
      c.selectGroup(last.id);
      expect(c.selectionBounds(), (start: seconds(1), end: seconds(7)));
      await c.flush();
    },
  );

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
    expect(c.timelineGroupBounds, (start: seconds(10), end: seconds(13)));
    expect(c.selectedGroup.every((layer) => layer.outputTime), isTrue);
    expect(c.moveGroup(seconds(11), timeline: true), isTrue);
    expect(c.timelineGroupBounds, (start: seconds(11), end: seconds(14)));
    c.undo();
    expect(c.timelineGroupBounds?.start, seconds(10));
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
      expect(c.groupSelected, isTrue, reason: 'Undo selects the original');
      expect(c.selected!.id, replay.id);
      c.redo();
      expect(c.groupSelected, isTrue, reason: 'Redo selects the copy');
      expect(c.selectedGroup, copy);
      await c.flush();
    },
  );

  test('undo before the next paint does not recheck grouped layers', () async {
    final c = controller();
    await c.open(first);
    insert(c);
    final firstId = c.selected!.id;
    insert(c);
    final secondId = c.selected!.id;
    c.toggleChecked(firstId);
    expect(c.groupLayers({firstId, secondId}, 'Pair'), isTrue);
    c.undo();
    expect(c.layers.every((l) => l.groupId == null), isTrue);
    expect(c.checked, isEmpty);
    await c.flush();
  });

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
    expect(c.timelineGroupBounds, (start: seconds(5), end: seconds(9)));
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
        final start = c.timelineGroupBounds!.start;
        expect(c.moveGroup(start + ms * 200, timeline: true), isTrue);
        expect(c.selectedGroup, hasLength(2));
        expect(c.layers.map((l) => l.id).toSet(), ids);
        expect(c.selectedGroup.every((l) => !l.outputTime), isTrue);
        expect(c.timelineGroupBounds?.start, start + ms * 200);
        expect(appearances('BRUH'), plays);

        // Moved after the repeat, the reaction plays once.
        final after = c.timeMap.timelineSpans(repeat).single.end;
        expect(c.moveGroup(after + seconds(1), timeline: true), isTrue);
        expect(c.timelineGroupBounds?.start, after + seconds(1));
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
    expect(c.timelineGroupBounds?.start, seconds(4));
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
    // An effect as long as the cut has no free place beside it. A copy on
    // top of it would make it twice as strong, so there is no copy.
    trimmed.add(
      start: seconds(2),
      end: seconds(7),
      effect: EffectKind.blackAndWhite,
      outputTime: true,
    );
    final mono = trimmed.selected!;
    final count = trimmed.layers.length;
    expect(trimmed.canDuplicate, isFalse);
    expect(trimmed.duplicate(), isNull);
    expect(trimmed.layers, hasLength(count));
    expect(trimmed.selected, mono);
    await c.flush();
    await trimmed.flush();
  });

  test('a sound or an effect without room beside it has no copy', () async {
    final c = controller();
    await c.open(first);
    // An imported sound, placed at the playhead like the editor does.
    c.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(2),
      end: seconds(8),
      duration: seconds(6),
      outputTime: true,
    );
    final bass = c.selected!;
    c.add(
      start: seconds(2),
      end: seconds(8),
      effect: EffectKind.shake,
      outputTime: true,
    );
    final shake = c.selected!;
    for (final layer in [bass, shake]) {
      c.select(layer.id);
      expect(c.canDuplicate, isFalse, reason: layer.text);
      expect(c.duplicate(), isNull, reason: layer.text);
      expect(c.layers, unorderedEquals([bass, shake]));
      expect(c.selected, layer);
    }
    await c.flush();

    // The footage the trim leaves out is no place for a copy either.
    final recording = await video('long.mp4');
    final trimmed = controller();
    await trimmed.open(
      VideoInfo(
        path: recording.path,
        duration: const Duration(seconds: 30),
        hasAudio: true,
      ),
    );
    trimmed.setFraming(start: Duration.zero, end: seconds(10), crop: null);
    trimmed.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(2),
      end: seconds(8),
      duration: seconds(6),
      outputTime: true,
    );
    expect(trimmed.canDuplicate, isFalse);
    expect(trimmed.duplicate(), isNull);
    expect(trimmed.layers, hasLength(1));
    await trimmed.flush();
  });

  test('a second copy never plays on top of the first', () async {
    final c = controller();
    await c.open(first);
    c.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(2),
      end: seconds(3),
      duration: seconds(1),
      outputTime: true,
    );
    final bass = c.selected!;
    final after = c.duplicate()!;
    expect((after.start, after.end), (seconds(3), seconds(4)));
    // Copying the original again puts the copy on its other side.
    c.select(bass.id);
    final before = c.duplicate()!;
    expect((before.start, before.end), (seconds(1), seconds(2)));
    // Both sides now play the same sound, so there is no third copy.
    c.select(bass.id);
    expect(c.canDuplicate, isFalse);
    expect(c.duplicate(), isNull);
    expect(c.layers, hasLength(3));
    // Another sound or effect may share the moment.
    c.addSound(
      id: 'pop',
      label: 'Pop',
      start: seconds(5),
      end: seconds(6),
      duration: seconds(1),
      outputTime: true,
    );
    c.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(6),
      end: seconds(7),
      duration: seconds(1),
      outputTime: true,
    );
    final late = c.selected!;
    c.select(c.layers.singleWhere((l) => l.soundId == 'pop').id);
    expect(c.duplicate()!.start, seconds(6));
    c.select(late.id);
    expect(c.duplicate()!.start, seconds(7));

    // The same holds for a group: its second copy goes before it.
    final group = controller();
    await group.open(first);
    group.add(start: seconds(4), end: seconds(5), text: 'GG', outputTime: true);
    final title = group.selected!;
    group.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(4),
      end: seconds(5),
      duration: seconds(1),
      outputTime: true,
    );
    expect(group.groupLayers({title.id, group.selected!.id}, 'Hit'), isTrue);
    for (final at in [seconds(5), seconds(3)]) {
      group.selectGroup(title.id);
      expect(group.duplicateGroup(), isTrue);
      expect(group.timelineGroupBounds?.start, at);
    }
    group.selectGroup(title.id);
    expect(group.canDuplicateGroup, isFalse);
    final heard = [
      for (final layer in group.timeMap.project(group.layers))
        if (layer.isSound) (layer.start, layer.end),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    expect(heard, [
      (seconds(3), seconds(4)),
      (seconds(4), seconds(5)),
      (seconds(5), seconds(6)),
    ]);
    await c.flush();
    await group.flush();
  });

  test('a duplicated recording sound never plays over the original', () async {
    final c = controller();
    await c.open(first);
    // A 1.7.0 project stores sounds on the recording clock. Under Speed Up
    // the next second of footage starts before the sound has finished.
    c.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(2),
      end: seconds(3),
      duration: seconds(1),
    );
    final bass = c.selected!;
    expect(
      c.addTime(
        timing: TimeEdit.defaults(TimeKind.speedUp),
        start: seconds(2),
        end: seconds(4),
      ),
      isTrue,
    );
    c.select(bass.id);
    final copy = c.duplicate()!;
    expect((copy.start, copy.end), (seconds(1), seconds(2)));
    final heard = [
      for (final layer in c.timeMap.project(c.layers))
        if (layer.isSound) (layer.start, layer.end),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    expect(heard.first.$2, lessThanOrEqualTo(heard.last.$1));
    await c.flush();
  });

  test('the history revision moves with every edit, also when the layers '
      'stay the same', () async {
    final c = controller();
    await c.open(first);
    c.add(start: seconds(1), end: seconds(2), text: 'GG', outputTime: true);
    final text = c.selected!;
    var revision = c.historyRevision;
    void expectMoved(bool moved, String reason) {
      expect(c.historyRevision != revision, moved, reason: reason);
      revision = c.historyRevision;
    }

    c.select(null);
    expectMoved(false, 'selection');
    final layers = c.layers;
    c.setSourceMuted(true);
    expect(c.layers, same(layers));
    expectMoved(true, 'mute');
    c.setFraming(
      start: Duration.zero,
      end: seconds(10),
      crop: VideoCrop.square,
    );
    expect(c.layers, same(layers));
    expectMoved(true, 'crop');
    c.undo();
    expectMoved(true, 'undo');
    c.redo();
    expectMoved(true, 'redo');
    for (final end in [9000, 8900]) {
      c.setFraming(
        start: Duration.zero,
        end: Duration(milliseconds: end),
        crop: VideoCrop.square,
        coalesceKey: #end,
      );
      expectMoved(true, 'trim step ending at $end ms');
    }
    c.select(text.id);
    revision = c.historyRevision;
    c.beginGesture();
    c.update(text.copyWith(start: const Duration(milliseconds: 1500)));
    expectMoved(false, 'during a gesture');
    c.cancelGesture();
    expectMoved(true, 'a cancelled gesture puts the layer back');
    c.beginGesture();
    c.cancelGesture();
    expectMoved(false, 'a cancelled gesture without a change');
    await c.open(null);
    expectMoved(true, 'closing the clip');
    await c.flush();
  });

  test('Undo and Redo bring back the group selection', () async {
    final c = controller();
    await c.open(first);
    c.add(start: seconds(1), end: seconds(2), text: 'First');
    final one = c.selected!;
    c.add(start: seconds(2), end: seconds(3), text: 'Second');
    expect(c.groupLayers({one.id, c.selected!.id}, 'Combo'), isTrue);
    c.selectGroup(one.id);
    c.ungroup();
    expect(c.groupSelected, isFalse);
    c.undo();
    expect(c.groupSelected, isTrue, reason: 'Undo of Ungroup');
    expect(c.selected!.id, one.id);
    c.redo();
    expect(c.groupSelected, isFalse);
    c.undo();
    // Renaming keeps the group selected, and so does undoing it.
    expect(c.renameGroup('Duo'), isTrue);
    expect(c.groupSelected, isTrue);
    c.undo();
    expect(c.groupSelected, isTrue, reason: 'Undo of Rename group');
    // A header click is not an edit. Undoing an earlier member edit brings
    // back the member selection made for that edit.
    c.select(one.id);
    c.update(c.selected!.copyWith(text: 'Edited'));
    c.selectGroup(one.id);
    expect(c.groupSelected, isTrue);
    c.undo();
    expect(c.selected!.text, 'First');
    expect(c.groupSelected, isFalse, reason: 'Undo of a member edit');
    await c.flush();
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

  test('an edit that the reader would refuse is never saved', () async {
    final c = controller();
    await c.open(first);
    c.add(start: seconds(1), end: seconds(2), text: 'Kept');
    final readable = c.layers;
    // Nothing in the editor types this much, so it stands in for a bug.
    c.add(
      start: seconds(3),
      end: seconds(4),
      text: 'x' * (Caption.maxLength + 1),
    );
    expect(c.layers, hasLength(2));
    expect(errors.single, isA<UnreadableEditFailure>());
    // Leaving the clip asks first. Only the readable version is pending.
    expect(c.unreadableChanges, isTrue);
    c.add(start: seconds(5), end: seconds(6), text: 'Later');
    expect(errors, hasLength(2));
    expect(errors, everyElement(isA<UnreadableEditFailure>()));
    expect(c.unreadableChanges, isTrue);
    // The last readable version waits in memory, then on disk.
    await c.open(null);
    expect(c.unreadableChanges, isFalse);
    await c.open(first);
    expect(c.loadState, ProjectLoadState.loaded);
    expect(c.layers, readable);
    await c.flush();
    await c.open(null);
    await c.open(first);
    expect(c.loadState, ProjectLoadState.loaded);
    expect(c.layers, readable);
    expect(errors, hasLength(2));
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
      final placement = preset.place(timeline: clock, position: seconds(2));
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
      final placement = preset.place(timeline: clock, position: seconds(2));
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

  test('a typed end inside Instant Replay keeps its title and zoom', () async {
    final c = controller();
    await c.open(first);
    final preset = FunPreset.builtIns(const {})
        .singleWhere((p) => p.id == 'instant-replay');
    final clock = c.timeMap;
    final placement = preset.place(timeline: clock, position: seconds(4));
    expect(c.addPreset(preset.name, placement.layers), isTrue);
    // End in recording, typed in Precise trim: half of each play is left.
    c.setFraming(
      start: Duration.zero,
      end: const Duration(milliseconds: 4500),
      crop: null,
    );
    final shown = c.timeMap.project(c.layers);
    // Both stay on what is left of the second play.
    const second = (Duration(milliseconds: 4500), Duration(seconds: 5));
    expect([for (final l in shown) (l.start, l.end)], [second, second]);
    expect(shown.where((l) => l.isText), hasLength(1));
    expect(shown.where((l) => l.isEffect), hasLength(1));
    // Nothing of the preset counts as outside the cut.
    expect(c.layers.every(c.timeMap.includes), isTrue);
    await c.flush();
    expect(errors, isEmpty);
  });

  test('a legacy sound on the first frame of a final Reverse still '
      'plays', () async {
    final c = controller();
    await c.open(first);
    // An older project's sound on the recording clock, 9-9.5 s of 10 s.
    c.addSound(
      id: 'bass',
      label: 'Bass',
      start: seconds(9),
      end: const Duration(milliseconds: 9500),
      duration: const Duration(milliseconds: 500),
    );
    final bass = c.selected!;
    expect(bass.outputTime, isFalse);
    // Reverse added with the playhead on the sound's first frame.
    final range = c.timeInsertionRange(TimeKind.reverse, seconds(9));
    expect(range, (start: seconds(9), end: seconds(10)));
    expect(
      c.addTime(timing: reverse, start: range.start, end: range.end),
      isTrue,
    );
    // It plays on the last frame of the Reverse, where the frame shows.
    final cue = c.timeMap.project(c.layers).singleWhere((l) => l.isSound);
    expect(cue.start, greaterThanOrEqualTo(seconds(10) - c.sourceFrame));
    expect(cue.start, lessThan(seconds(10)));
    expect(c.timeMap.includes(bass), isTrue);
    await c.flush();
    expect(errors, isEmpty);
  });

  test('grouping other layers keeps a legacy cue in a Reverse on the '
      'recording', () async {
    final c = controller();
    await c.open(first);
    c.addSound(
      id: 'pop',
      label: 'Pop',
      start: seconds(5),
      end: const Duration(milliseconds: 5400),
      duration: const Duration(milliseconds: 400),
    );
    final pop = c.selected!;
    c.addTime(
      timing: reverse,
      start: const Duration(milliseconds: 4500),
      end: const Duration(milliseconds: 5700),
    );
    c.add(start: seconds(1), end: seconds(2), text: 'One');
    final one = c.selected!;
    c.add(start: seconds(1), end: seconds(2), text: 'Two');
    final two = c.selected!;
    final plays = played(c);
    // The maps before and after the change place the cue the same way, so
    // the sound does not move onto the video clock.
    expect(c.groupLayers({one.id, two.id}, 'Pair'), isTrue);
    expect(c.layers.singleWhere((l) => l.id == pop.id), pop);
    expect(played(c), plays);
    await c.flush();
    expect(errors, isEmpty);
  });

  test(
    'layers join and leave a group in one undo step and keep playing',
    () async {
      Duration ms(int value) => Duration(milliseconds: value);
      final c = controller();
      await c.open(first);
      final preset = FunPreset.builtIns(const {})
          .singleWhere((p) => p.id == 'instant-replay');
      final clock = c.timeMap;
      final placement = preset.place(timeline: clock, position: seconds(2));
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
        final placement = replay.place(timeline: clock, position: ms(2500));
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
      final placement = preset.place(timeline: clock, position: ms(2500));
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
      expect(c.groupBounds, (start: seconds(1), end: seconds(7)));
      c.moveGroup(const Duration(seconds: 9));
      expect(c.groupBounds, (start: seconds(4), end: c.duration));
      final movedSound = c.layers.singleWhere((l) => l.isSound);
      expect(movedSound.start, const Duration(seconds: 5));
      expect(movedSound.soundOffset, sound.soundOffset);
      expect(c.layers, contains(original));
      c.moveGroup(const Duration(seconds: -1));
      expect(c.groupBounds?.start, Duration.zero);
      c.undo();
      c.undo();
      expect(c.layers, saved);
      c.ungroup();
      expect(
        c.layers.every((l) => l.groupId == null && l.groupName == null),
        isTrue,
      );
      expect(c.groupBounds, isNull);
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
      expect(c.groupBounds?.start, seconds(2));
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

    test(
      'Duplicate group never stacks a sound when there is no room',
      () async {
        final c = controller();
        await c.open(first);
        c.add(
          start: seconds(1),
          end: seconds(9),
          text: 'Long',
          outputTime: true,
        );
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
        c.add(
          start: seconds(1),
          end: seconds(9),
          text: 'Two',
          outputTime: true,
        );
        final two = c.selected!;
        final long = c.layers.singleWhere((l) => l.text == 'Long');
        expect(c.groupLayers({long.id, two.id}, 'Texts'), isTrue);
        c.selectGroup(two.id);
        expect(c.duplicateGroup(), isTrue);
        expect(c.selectedGroup.first.start, seconds(1));
        await c.flush();
      },
    );

    // A project saved with [layers], with group 1 selected.
    Future<CaptionController> grouped(String name, List<Caption> layers) async {
      final clip = await video(name);
      await store.writeProject(
        await store.identify(clip),
        CaptionProject(layers: layers),
      );
      final c = controller();
      await c.open(clip);
      expect(c.loadState, ProjectLoadState.loaded);
      c.selectGroup(1);
      return c;
    }

    Caption member(Caption layer) =>
        layer.copyWith(groupId: 1, groupName: 'Group');
    Caption edit(int id, TimeEdit timing, int start, int end) => Caption(
      id: id,
      text: timing.kind.label,
      start: ms(start),
      end: ms(end),
      timing: timing,
    );
    Caption sound(
      int id,
      String soundId,
      int start,
      int end, {
      bool outputTime = false,
    }) => Caption(
      id: id,
      text: soundId,
      start: ms(start),
      end: ms(end),
      outputTime: outputTime,
      soundId: soundId,
      soundDuration: soundId == SoundSource.censorId
          ? ms(end - start)
          : seconds(3),
      duck: SoundSource.defaultDuck(soundId),
    );

    test('Duplicate group with a time edit never stacks a sound on another '
        'layer of it', () async {
      // The slot after the group would play the copied bass over the
      // ungrouped one at 2.6-3 s of the recording.
      final c = await grouped('stack.mp4', [
        member(edit(1, const TimeEdit(kind: TimeKind.replay), 2000, 2500)),
        member(sound(2, 'bass', 2000, 3000, outputTime: true)),
        sound(3, 'bass', 2600, 3000),
      ]);
      final before = c.layers.map((l) => l.id).toSet();
      expect(c.canDuplicateGroup, isTrue);
      expect(c.duplicateGroup(), isTrue);
      final copies = c.layers.where((l) => !before.contains(l.id)).toList();
      expect(copies, hasLength(2));
      // So the copy goes before the group.
      expect(copies.singleWhere((l) => l.isTime).end, ms(2000));
      final basses = c.timeMap
          .project(c.layers)
          .where((l) => l.soundId == 'bass')
          .toList();
      expect(basses, hasLength(3));
      for (final (i, a) in basses.indexed) {
        for (final b in basses.skip(i + 1)) {
          expect(a.start < b.end && b.start < a.end, isFalse);
        }
      }
      await c.flush();
      expect(errors, isEmpty);
    });

    test('Duplicate group with a time edit puts a beep saved on the video '
        'clock onto its footage', () async {
      final c = await grouped('legacy.mp4', [
        member(edit(1, const TimeEdit(kind: TimeKind.replay), 3000, 4000)),
        member(sound(2, SoundSource.censorId, 4250, 4750, outputTime: true)),
        member(
          Caption(
            id: 3,
            text: 'AGAIN',
            start: ms(4000),
            end: ms(5000),
            outputTime: true,
          ),
        ),
      ]);
      final before = c.layers.map((l) => l.id).toSet();
      expect(c.duplicateGroup(), isTrue);
      final copies = c.layers.where((l) => !before.contains(l.id)).toList();
      expect(copies, hasLength(3));
      final replay = copies.singleWhere((l) => l.isTime);
      expect((replay.start, replay.end), (ms(4000), ms(5000)));
      // The beep covers the footage that the copy shows where the copied
      // beep lands, on the recording clock and with its whole length.
      final beep = copies.singleWhere((l) => l.isCensor);
      expect(beep.outputTime, isFalse);
      expect((beep.start, beep.end), (ms(4250), ms(4750)));
      expect(beep.validSound, isTrue);
      // It covers that footage in both plays of the copy.
      final heard = c.timeMap.project([beep]);
      expect(heard.map((l) => (l.start, l.end)), [
        (ms(5250), ms(5750)),
        (ms(6250), ms(6750)),
      ]);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('Duplicate group never shortens a beep saved on the video '
        'clock', () async {
      for (final (name, layers) in [
        // Untimed: after the group the beep would run past the end of the
        // recording, and before it the copied pop would play over the
        // other one.
        (
          'untimed.mp4',
          [
            member(
              sound(1, SoundSource.censorId, 8500, 9500, outputTime: true),
            ),
            member(sound(2, 'pop', 8500, 9000)),
            sound(3, 'pop', 7500, 8000),
          ],
        ),
        // Timed: Slow Motion blocks the slot after the group, and before it
        // the beep would start before the video.
        (
          'timed.mp4',
          [
            member(edit(1, const TimeEdit(kind: TimeKind.replay), 1000, 1500)),
            member(sound(2, SoundSource.censorId, 600, 1100, outputTime: true)),
            edit(3, TimeEdit.defaults(TimeKind.slowMotion), 1500, 3000),
          ],
        ),
        (
          'longer.mp4',
          [
            member(edit(1, const TimeEdit(kind: TimeKind.replay), 1500, 2000)),
            member(sound(2, SoundSource.censorId, 700, 1700, outputTime: true)),
            edit(3, TimeEdit.defaults(TimeKind.slowMotion), 2000, 4000),
          ],
        ),
      ]) {
        final c = await grouped(name, layers);
        final before = c.layers;
        expect(c.canDuplicateGroup, isFalse, reason: name);
        expect(c.duplicateGroup(), isFalse, reason: name);
        expect(c.layers, before, reason: name);
      }
      expect(errors, isEmpty);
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
      // The copy starts where the group ends on the video.
      expect(start, ms(7500));
      expect(title.start - start, seconds(1));
      expect(title.end - title.start, ms(1500));
      await c.flush();
    });

    // Mirrors adding a time edit at the playhead in the editor.
    void addAt(CaptionController c, TimeKind kind, Duration playhead) {
      final range = c.timeInsertionRange(kind, playhead);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(kind),
          start: range.start,
          end: range.end,
        ),
        isTrue,
      );
    }

    // No sound or effect of the selected copy plays on top of its original.
    void expectApart(CaptionController c, List<Caption> originals) {
      List<(Duration, Duration)> plays(Caption layer) => [
        for (final part in c.timeMap.project([layer])) (part.start, part.end),
      ];
      final copy = c.selectedGroup;
      for (final original in originals) {
        if (!original.isSound && !original.isEffect) continue;
        final now = c.layers.singleWhere((l) => l.id == original.id);
        final twin = copy.singleWhere((l) => l.text == original.text);
        for (final a in plays(now)) {
          for (final b in plays(twin)) {
            expect(
              a.$1 < b.$2 && b.$1 < a.$2,
              isFalse,
              reason: '${original.text} plays at $a and its copy at $b',
            );
          }
        }
      }
    }

    test(
      'Duplicate group places a Pause group after all that it plays',
      () async {
        final c = controller();
        await c.open(first);
        addAt(c, TimeKind.pause, seconds(2));
        final pause = c.selected!;
        // An imported sound, an effect and a title last longer than the hold.
        c.addSound(
          id: 'bass',
          label: 'Bass',
          start: seconds(2),
          end: ms(5200),
          duration: ms(3200),
          outputTime: true,
        );
        final bass = c.selected!;
        c.add(
          start: seconds(2),
          end: seconds(4),
          effect: EffectKind.shake,
          outputTime: true,
        );
        final shake = c.selected!;
        c.add(
          start: seconds(2),
          end: seconds(5),
          text: 'BRUH',
          outputTime: true,
        );
        final title = c.selected!;
        expect(
          c.groupLayers({pause.id, bass.id, shake.id, title.id}, 'Timed'),
          isTrue,
        );
        c.selectGroup(pause.id);
        final before = c.layers;
        expect(c.canDuplicateGroup, isTrue);
        expect(c.duplicateGroup(), isTrue);
        // The copied pause is not inserted inside the original group, so the
        // original keeps its timing.
        for (final layer in before) {
          final now = c.layers.singleWhere((l) => l.id == layer.id);
          expect((now.start, now.end), (layer.start, layer.end));
        }
        final edit = c.selectedGroup.singleWhere((l) => l.isTime);
        expect(c.timelineSpan(edit).start, greaterThanOrEqualTo(ms(5200)));
        expectApart(c, before);
        await c.flush();
      },
    );

    test(
      'Duplicate group before a Pause group keeps its sound clear',
      () async {
        final c = controller();
        await c.open(first);
        // A Slow Motion leaves no room for a copy after the group.
        expect(
          c.addTime(
            timing: TimeEdit.defaults(TimeKind.slowMotion),
            start: seconds(7),
            end: ms(7500),
          ),
          isTrue,
        );
        addAt(c, TimeKind.pause, seconds(5));
        final pause = c.selected!;
        c.addSound(
          id: 'bass',
          label: 'Bass',
          start: seconds(5),
          end: ms(8200),
          duration: ms(3200),
          outputTime: true,
        );
        final bass = c.selected!;
        expect(c.groupLayers({pause.id, bass.id}, 'Timed'), isTrue);
        c.selectGroup(pause.id);
        expect(c.duplicateGroup(), isTrue);
        final edit = c.selectedGroup.singleWhere((l) => l.isTime);
        expect(edit.end, lessThanOrEqualTo(pause.start));
        // The copy pushes the whole group later by its hold, without
        // stretching it over the copy.
        final hold = TimeEdit.defaults(TimeKind.pause).hold;
        final sound = c.layers.singleWhere((l) => l.id == bass.id);
        expect((sound.start, sound.end), (bass.start + hold, bass.end + hold));
        final edited = c.layers.singleWhere((l) => l.id == pause.id);
        expect((edited.start, edited.end), (pause.start, pause.end));
        expectApart(c, [bass]);
        await c.flush();
      },
    );

    test('Duplicate group keeps a long effect clear of a Replay', () async {
      final c = controller();
      await c.open(first);
      expect(
        c.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: seconds(2),
          end: ms(2900),
        ),
        isTrue,
      );
      final replay = c.selected!;
      c.add(
        start: seconds(2),
        end: seconds(6),
        effect: EffectKind.blackAndWhite,
        outputTime: true,
      );
      final mono = c.selected!;
      expect(c.groupLayers({replay.id, mono.id}, 'Replay'), isTrue);
      c.selectGroup(replay.id);
      expect(c.duplicateGroup(), isTrue);
      final effect = c.layers.singleWhere((l) => l.id == mono.id);
      expect((effect.start, effect.end), (mono.start, mono.end));
      expectApart(c, [mono]);
      // Without room on either side, there is no copy.
      c.undo();
      c.setFraming(start: Duration.zero, end: seconds(5), crop: null);
      c.selectGroup(replay.id);
      expect(c.canDuplicateGroup, isFalse);
      expect(c.duplicateGroup(), isFalse);
      await c.flush();
    });

    test('Duplicate group keeps the copy inside the trimmed video', () async {
      final c = controller();
      await c.open(first);
      c.setFraming(start: seconds(2), end: seconds(7), crop: null);
      c.add(
        start: seconds(5),
        end: seconds(7),
        text: 'Outro',
        outputTime: true,
      );
      final text = c.selected!;
      c.add(
        start: seconds(5),
        end: seconds(7),
        effect: EffectKind.shake,
        outputTime: true,
      );
      expect(c.groupLayers({text.id, c.selected!.id}, 'Outro'), isTrue);
      c.selectGroup(text.id);
      expect(c.duplicateGroup(), isTrue);
      expect(c.selectedGroup.map((l) => (l.start, l.end)).toSet(), {
        (seconds(3), seconds(5)),
      });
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
