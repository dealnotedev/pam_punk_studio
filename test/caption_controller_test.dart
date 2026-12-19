import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/project_export.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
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
    final before = c.timeInsertionRange(TimeKind.slowMotion, resume - tick);
    expect(c.timeConflict(before.start, before.end), c.selected);
    final range = c.timeInsertionRange(TimeKind.slowMotion, resume);
    expect(range.end, c.duration);
    final later = c.timeInsertionRange(
      TimeKind.slowMotion,
      resume + const Duration(milliseconds: 15),
    );
    expect(later.start, const Duration(milliseconds: 9965));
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
    'moving one repeated caption keeps the other passes independently editable',
    () async {
      final c = controller();
      await c.open(first);
      c.add(start: seconds(3), end: seconds(4), text: 'Replay');
      final title = c.selected!;
      c.addTime(
        timing: const TimeEdit(kind: TimeKind.replay, repeats: 3),
        start: seconds(2),
        end: seconds(5),
      );
      c.select(title.id, spanIndex: 1);
      c.select(title.id);
      expect(c.selectedSpanIndex, 1);
      c.update(
        title.copyWith(start: seconds(7), end: seconds(8), outputTime: true),
        spanIndex: 1,
      );
      final copies = c.layers.where((l) => l.isText).toList();
      expect(copies.map((l) => l.id).toSet(), hasLength(3));
      expect(copies.map((l) => l.start.inSeconds), [3, 7, 9]);
      expect(copies.every((l) => l.outputTime), isTrue);
      expect(c.selected, copies[1]);
      expect(c.selectedSpanIndex, 0);
      c.undo();
      expect(c.layers.where((l) => l.isText), [title]);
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
      expect(copy, adjusted.copyWith(id: copy.id));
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
    c.addTime(timing: reverse, start: seconds(2), end: seconds(4));
    final time = c.selected!;
    c.select(text.id);
    final before = c.layers;
    expect(c.groupLayers({pop.id, time.id, text.id}, '  Reveal  '), isTrue);
    final group = c.selected!.groupId!;
    expect(c.selected!.id, text.id);
    Caption member(Caption layer) =>
        layer.copyWith(groupId: group, groupName: 'Reveal');
    final grouped = [member(time), member(pop), member(text), sticker];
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
      expect(copy, zoom.copyWith(id: copy.id));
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
      expect(c.selected, zoom);
      c.undo();
      expect(c.selected, copy);
      c.redo();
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
      expect(next.selected, copy);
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
