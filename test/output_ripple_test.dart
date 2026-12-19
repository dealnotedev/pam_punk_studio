import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

/// Layers placed on the edited video keep their place when a time edit
/// changes, is bypassed, is trimmed away or is added underneath them.
void main() {
  late Directory folder;
  late ClipRatingStore catalog;
  late CaptionStore store;
  late VideoInfo clip;
  final errors = <Object>[];

  setUp(() async {
    errors.clear();
    folder = await Directory.systemTemp.createTemp('pam-ripple-');
    addTearDown(() => folder.delete(recursive: true));
    catalog = ClipRatingStore(
      databasePath: File.fromUri(folder.uri.resolve('catalog.sqlite')).path,
    );
    addTearDown(catalog.close);
    store = CaptionStore(database: catalog.database);
    final file = File.fromUri(folder.uri.resolve('clip.mp4'));
    await file.writeAsBytes([1, 2, 3]);
    clip = VideoInfo(
      path: file.path,
      duration: const Duration(seconds: 10),
      hasAudio: true,
    );
  });

  Duration ms(int value) => Duration(milliseconds: value);

  Future<CaptionController> open() async {
    final c = CaptionController(store: store, onFailure: errors.add);
    addTearDown(c.dispose);
    await c.open(clip);
    return c;
  }

  // Closing and opening the clip forgets everything but the saved project.
  Future<void> reopen(CaptionController c) async {
    await c.open(null);
    await c.open(clip);
  }

  Caption text(CaptionController c) => c.layers.singleWhere((l) => l.isText);
  Caption sound(CaptionController c) => c.layers.singleWhere((l) => l.isSound);
  ({Duration start, Duration end}) range(Caption layer) =>
      (start: layer.start, end: layer.end);

  void addTime(
    CaptionController c,
    TimeEdit timing,
    Duration start, [
    Duration? end,
  ]) {
    expect(
      c.addTime(
        timing: timing,
        start: start,
        end: end ?? start + TimeKind.pause.duration,
      ),
      isTrue,
    );
  }

  // Mirrors adding a time edit at the playhead in the editor.
  void addAt(CaptionController c, TimeKind kind, Duration playhead) {
    final range = c.timeInsertionRange(kind, playhead);
    addTime(c, TimeEdit.defaults(kind), range.start, range.end);
  }

  void retime(CaptionController c, int id, TimeEdit Function(TimeEdit) edit) {
    c.select(id);
    final layer = c.selected!;
    c.update(layer.copyWith(timing: edit(layer.timing!)));
  }

  void bypass(CaptionController c, int id, bool value) {
    c.select(id);
    c.update(c.selected!.copyWith(bypassed: value));
  }

  // Adds, removes, turns off, moves and trims layers and edits at random.
  // Every step must leave a project that the reader opens again.
  Future<void> randomEdits(
    CaptionController c,
    Random random,
    String name,
  ) async {
    Duration any(int max) => ms(random.nextInt(max));
    const kinds = [
      TimeKind.slowMotion,
      TimeKind.speedUp,
      TimeKind.pause,
      TimeKind.reverse,
      TimeKind.replay,
      TimeKind.boomerang,
      TimeKind.freezeFrame,
    ];
    List<Caption> edits() => c.layers.where((l) => l.isTime).toList();
    for (var step = 0; step < 150; step++) {
      switch (random.nextInt(8)) {
        case 0 || 1:
          final at = any(c.timelineDuration.inMilliseconds);
          c.add(
            start: at,
            end: at + any(3000),
            text: 'T$step',
            outputTime: true,
          );
        case 2:
          final at = any(c.timelineDuration.inMilliseconds);
          c.addSound(
            id: random.nextBool() ? 'boom' : SoundSource.censorId,
            label: 'S$step',
            start: at,
            end: at + ms(1000),
            duration: ms(1000),
            outputTime: true,
          );
        case 3:
          final kind = kinds[random.nextInt(kinds.length)];
          final range = c.timeInsertionRange(
            kind,
            any(c.timelineDuration.inMilliseconds),
          );
          c.addTime(
            timing: TimeEdit.defaults(kind),
            start: range.start,
            end: range.end,
          );
        case 4 when edits().isNotEmpty:
          final edit = edits()[random.nextInt(edits().length)];
          bypass(c, edit.id, !edit.bypassed);
        case 5:
          final start = any(3000);
          c.setFraming(
            start: start,
            end: random.nextBool() ? ms(10000) : start + ms(1000) + any(6000),
            crop: null,
          );
        case 6 when edits().isNotEmpty:
          final edit = edits()[random.nextInt(edits().length)];
          final by = ms(random.nextInt(2000) - 1000);
          c.select(edit.id);
          c.update(edit.copyWith(start: edit.start + by, end: edit.end + by));
        case 7 when c.layers.isNotEmpty:
          c.select(c.layers[random.nextInt(c.layers.length)].id);
          c.remove();
      }
      expect(errors, isEmpty, reason: '$name, step $step');
    }
    final layers = c.layers;
    await c.flush();
    await reopen(c);
    expect(c.loadState, ProjectLoadState.loaded, reason: name);
    expect(c.layers, layers, reason: name);
  }

  group('bypass and trim', () {
    test('a caption that starts in a pause hold and runs past it comes back '
        'unchanged after bypass, even across reopening', () async {
      final c = await open();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(5000));
      final pause = c.selected!;
      c.add(start: ms(5500), end: ms(8000), text: 'Wait', outputTime: true);
      final original = text(c);

      bypass(c, pause.id, true);
      bypass(c, pause.id, false);
      expect(text(c), original);

      bypass(c, pause.id, true);
      expect(text(c).suspendedAnchor, (
        editId: pause.id,
        offset: ms(500),
        endOffset: null,
      ));
      await reopen(c);
      bypass(c, pause.id, false);
      expect(text(c), original);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a caption inside Slow Motion keeps both ends across bypass and '
        'reopening', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(2000), ms(3000));
      final slow = c.selected!;
      expect(c.timelineSpan(slow).end, ms(4000));
      c.add(start: ms(3000), end: ms(3500), text: 'NO WAY', outputTime: true);
      final original = text(c);
      bypass(c, slow.id, true);
      expect(text(c).suspendedAnchor, (
        editId: slow.id,
        offset: ms(1000),
        endOffset: ms(1500),
      ));
      await reopen(c);
      bypass(c, slow.id, false);
      expect(text(c), original);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('trimming past a Slow Motion edit and back restores the caption '
        'inside it', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(2000), ms(3000));
      c.add(start: ms(3000), end: ms(3500), text: 'NO WAY', outputTime: true);
      final original = text(c);
      c.setFraming(start: ms(3500), end: ms(10000), crop: null);
      c.setFraming(start: Duration.zero, end: ms(10000), crop: null);
      expect(text(c), original);
      await c.flush();
    });

    test('a title on the first resumed frame of a pause returns there after '
        'bypass and reopening', () async {
      final c = await open();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(3000)), ms(2000));
      final pause = c.selected!;
      c.add(start: ms(5000), end: ms(6000), text: 'Go', outputTime: true);
      final original = text(c);
      bypass(c, pause.id, true);
      expect(range(text(c)), (start: ms(2000), end: ms(3000)));
      await reopen(c);
      bypass(c, pause.id, false);
      expect(text(c), original);
      await c.flush();
    });

    test('a caption that starts before a pause and ends in its hold keeps its '
        'end across bypass and other edits', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.pause), ms(5000));
      final pause = c.selected!;
      c.add(start: ms(4500), end: ms(5500), text: 'Wait', outputTime: true);
      Caption wait() => c.layers.singleWhere((l) => l.text == 'Wait');
      final original = wait();
      c.add(start: ms(1000), end: ms(2000), text: 'Other', outputTime: true);
      final other = c.selected!;
      bypass(c, pause.id, true);
      expect(wait().suspendedAnchor, (
        editId: pause.id,
        offset: ms(-500),
        endOffset: ms(500),
      ));
      // Something else changes in between.
      c.select(other.id);
      c.update(other.copyWith(text: 'Changed'));
      await reopen(c);
      bypass(c, pause.id, false);
      expect(range(wait()), range(original));
      await c.flush();
      expect(errors, isEmpty);
    });

    group('a layer that starts before a hidden edit and ends inside it', () {
      // Closing and opening the clip must give the same layers back.
      Future<void> expectReopens(
        CaptionController c,
        Caption Function() layer,
        ({Duration start, Duration end}) expected,
      ) async {
        expect(range(layer()), expected);
        await c.flush();
        await reopen(c);
        expect(c.loadState, ProjectLoadState.loaded, reason: '$errors');
        expect(range(layer()), expected);
        expect(errors, isEmpty);
      }

      // A one-second Pause at 5 s and a caption from 1 s to half a second
      // into its hold.
      Future<(CaptionController, Caption)> pauseCaption() async {
        final c = await open();
        addAt(c, TimeKind.pause, ms(5000));
        final pause = c.selected!;
        c.add(start: ms(1000), end: ms(5500), text: 'Title', outputTime: true);
        return (c, pause);
      }

      test('keeps its start when an earlier edit is added while the pause is '
          'off', () async {
        final (c, pause) = await pauseCaption();
        bypass(c, pause.id, true);
        addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(0), ms(4000));
        bypass(c, pause.id, false);
        // The recording at 1 s plays at 0.5 s, and the pause now starts at 3 s.
        await expectReopens(c, () => text(c), (start: ms(500), end: ms(3500)));
      });

      test('keeps its start when the pause is trimmed away and back', () async {
        final (c, _) = await pauseCaption();
        c.setFraming(start: Duration.zero, end: ms(4500), crop: null);
        addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(0), ms(4000));
        c.setFraming(start: Duration.zero, end: ms(10000), crop: null);
        await expectReopens(c, () => text(c), (start: ms(500), end: ms(3500)));
      });

      test('keeps its start when an earlier edit is removed while the pause '
          'is off', () async {
        final c = await open();
        addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(0), ms(2000));
        final slow = c.selected!;
        // The recording at 5 s plays at 7 s.
        addAt(c, TimeKind.pause, ms(7000));
        final pause = c.selected!;
        expect(pause.start, ms(5000));
        c.add(start: ms(1000), end: ms(7500), text: 'Title', outputTime: true);
        bypass(c, pause.id, true);
        c.select(slow.id);
        c.remove();
        bypass(c, pause.id, false);
        await expectReopens(c, () => text(c), (start: ms(500), end: ms(5500)));
      });

      test('keeps its start when it ends inside a Slow Motion that is turned '
          'off and on', () async {
        final c = await open();
        addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(5000), ms(6000));
        final slow = c.selected!;
        c.add(start: ms(1000), end: ms(6000), text: 'Title', outputTime: true);
        bypass(c, slow.id, true);
        addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(0), ms(4000));
        bypass(c, slow.id, false);
        // Slow Motion now starts at 3 s and the caption still ends 1 s in.
        await expectReopens(c, () => text(c), (start: ms(500), end: ms(4000)));
      });

      test('ends in the hold again after the pause moved while it was '
          'off', () async {
        final (c, pause) = await pauseCaption();
        c.add(start: ms(8000), end: ms(9000), text: 'Other', outputTime: true);
        final other = c.selected!;
        bypass(c, pause.id, true);
        c.select(pause.id);
        c.update(
          c.selected!.copyWith(
            start: ms(2000),
            end: ms(2000) + (pause.end - pause.start),
          ),
        );
        // Something else changes in between.
        c.select(other.id);
        c.update(other.copyWith(text: 'Changed'));
        bypass(c, pause.id, false);
        await expectReopens(
          c,
          () => c.layers.singleWhere((l) => l.text == 'Title'),
          (start: ms(1000), end: ms(2500)),
        );
      });

      test('a sound keeps its length and the start of its footage', () async {
        final c = await open();
        addAt(c, TimeKind.pause, ms(5000));
        final pause = c.selected!;
        c.addSound(
          id: 'boom',
          label: 'Big boom',
          start: ms(1500),
          end: ms(5500),
          duration: ms(4000),
          outputTime: true,
        );
        bypass(c, pause.id, true);
        addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(0), ms(4000));
        bypass(c, pause.id, false);
        await expectReopens(c, () => sound(c), (start: ms(750), end: ms(4750)));
        expect(sound(c).validSound, isTrue);
      });

      test('a censor beep saved on the video clock keeps its start and its '
          'end in the hold', () async {
        // Earlier builds of this editor saved beeps on the video clock.
        final pause = Caption(
          id: 1,
          text: 'Pause',
          start: ms(5000),
          end: ms(5000) + TimeKind.pause.duration,
          timing: TimeEdit.defaults(TimeKind.pause),
        );
        await store.writeProject(
          await store.identify(clip),
          CaptionProject(
            layers: [
              pause,
              Caption(
                id: 2,
                text: 'Beep',
                start: ms(1500),
                end: ms(5500),
                outputTime: true,
                soundId: SoundSource.censorId,
                soundDuration: ms(4000),
                duck: 1,
              ),
            ],
          ),
        );
        final c = await open();
        expect(c.loadState, ProjectLoadState.loaded);
        bypass(c, pause.id, true);
        addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(0), ms(4000));
        bypass(c, pause.id, false);
        await expectReopens(c, () => sound(c), (start: ms(750), end: ms(3500)));
        expect(sound(c).outputTime, isTrue);
        expect(sound(c).soundDuration, ms(2750));
        expect(sound(c).validSound, isTrue);
      });

      test('stays on its frame when the hidden edit moves later', () async {
        final (c, pause) = await pauseCaption();
        bypass(c, pause.id, true);
        addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(2000), ms(4000));
        bypass(c, pause.id, false);
        // Slow Motion adds 2 s before the pause, which now starts at 7 s.
        await expectReopens(c, () => text(c), (start: ms(1000), end: ms(7500)));
      });
    });

    // Seeds 6, 26 and 34 once restored a caption to a negative start.
    test('random edits always leave a project that opens again', () async {
      for (var seed = 1; seed <= 40; seed++) {
        final file = File.fromUri(folder.uri.resolve('random-$seed.mp4'));
        await file.writeAsBytes([1, 2, 3]);
        clip = VideoInfo(
          path: file.path,
          duration: const Duration(seconds: 10),
          hasAudio: true,
        );
        await randomEdits(await open(), Random(seed), 'seed $seed');
      }
    });

    test('a saved anchor keeps the end of a layer inside the hidden pass', () {
      final layer = Caption(
        id: 4,
        text: 'Inside',
        start: ms(1000),
        end: ms(2000),
        outputTime: true,
        suspendedAnchor: (editId: 2, offset: ms(300), endOffset: ms(900)),
      );
      final json = layer.toJson();
      expect(json['suspendedAnchor'], {
        'id': 2,
        'offsetUs': 300000,
        'endOffsetUs': 900000,
      });
      expect(Caption.fromJson(json), layer);
      final open = layer.copyWith(
        suspendedAnchor: (editId: 2, offset: ms(300), endOffset: null),
      );
      expect(open.toJson()['suspendedAnchor'], {'id': 2, 'offsetUs': 300000});
      expect(Caption.fromJson(open.toJson()), open);
      for (final end in [300000, 100, 'late', null]) {
        expect(
          () => Caption.fromJson({
            ...json,
            'suspendedAnchor': {
              'id': 2,
              'offsetUs': 300000,
              'endOffsetUs': end,
            },
          }),
          throwsFormatException,
          reason: 'endOffsetUs: $end',
        );
      }
    });
  });

  group('changing the footage of an edit', () {
    // Slow Motion over 3.000-4.250 s plays on the result from 3.0 to 5.5 s.
    // The caption sits on the 3.5 s frame of the recording.
    Future<(CaptionController, Caption)> slowCaption() async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(3000), ms(4250));
      final slow = c.selected!;
      expect(c.timelineSpan(slow).end, ms(5500));
      c.add(start: ms(4000), end: ms(4500), text: 'NO WAY', outputTime: true);
      expect(c.timeMap.timelineSource(text(c).start), ms(3500));
      return (c, slow);
    }

    test('dragging the right edge of Slow Motion keeps a caption on its '
        'frame', () async {
      final (c, slow) = await slowCaption();
      c.select(slow.id);
      c.beginGesture();
      c.update(slow.copyWith(end: ms(5500)));
      c.endGesture();
      expect(c.timelineSpan(c.selected!).end, ms(8000));
      expect(range(text(c)), (start: ms(4000), end: ms(4500)));
      await c.flush();
    });

    test('dragging the left edge of Slow Motion keeps a caption on its '
        'frame', () async {
      final (c, slow) = await slowCaption();
      c.select(slow.id);
      c.beginGesture();
      c.update(slow.copyWith(start: ms(2500)));
      c.endGesture();
      // The recording from 2.5 s now plays at half speed.
      expect(range(text(c)), (start: ms(4500), end: ms(5000)));
      expect(c.timeMap.timelineSource(text(c).start), ms(3500));
      await c.flush();
    });

    test('typing a new source end keeps a caption on its frame', () async {
      final (c, slow) = await slowCaption();
      c.select(slow.id);
      c.update(slow.copyWith(end: ms(5000)));
      expect(range(text(c)), (start: ms(4000), end: ms(4500)));
      await c.flush();
    });

    test('trimming the clip end into Slow Motion leaves an earlier caption '
        'alone', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(2000), ms(4000));
      c.add(start: ms(3000), end: ms(3500), text: 'Kill', outputTime: true);
      c.setFraming(start: Duration.zero, end: ms(3500), crop: null);
      expect(range(text(c)), (start: ms(3000), end: ms(3500)));
      await c.flush();
    });

    void drag(CaptionController c, Caption edit, Duration start, Duration end) {
      c.select(edit.id);
      c.beginGesture();
      c.update(c.selected!.copyWith(start: start, end: end));
      c.endGesture();
    }

    test('moving Slow Motion away leaves a caption on its frame', () async {
      final (c, slow) = await slowCaption();
      drag(c, slow, ms(6000), ms(7250));
      expect(c.timelineSpan(c.selected!).start, ms(6000));
      // The 3.5-3.75 s frames now play once, at normal speed.
      expect(range(text(c)), (start: ms(3500), end: ms(3750)));
      await c.flush();
    });

    test('dragging the left edge of Slow Motion past a caption leaves it on '
        'its frame', () async {
      final (c, slow) = await slowCaption();
      drag(c, slow, ms(4000), ms(4250));
      expect(range(text(c)), (start: ms(3500), end: ms(3750)));
      await c.flush();
    });

    test('a caption that starts with Slow Motion keeps its frames when the '
        'edit moves', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.slowMotion), ms(3000), ms(4250));
      final slow = c.selected!;
      c.add(start: ms(3000), end: ms(6000), text: 'LONG', outputTime: true);
      drag(c, slow, ms(6000), ms(7250));
      // 3.0-4.75 s of the recording, which played from 3.0 to 6.0 s.
      expect(range(text(c)), (start: ms(3000), end: ms(4750)));
      await c.flush();
    });

    test('moving Reverse leaves a caption inside it in place', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.reverse), ms(2000), ms(3200));
      final reverse = c.selected!;
      c.add(start: ms(2500), end: ms(2800), text: 'Uno', outputTime: true);
      drag(c, reverse, ms(5000), ms(6200));
      expect(range(text(c)), (start: ms(2500), end: ms(2800)));
      await c.flush();
    });

    test('moving a Replay leaves a caption on its second play on its '
        'frames', () async {
      final c = await open();
      addTime(c, const TimeEdit(kind: TimeKind.replay), ms(4000), ms(5000));
      final replay = c.selected!;
      c.add(start: ms(5200), end: ms(5600), text: 'Again', outputTime: true);
      drag(c, replay, ms(7000), ms(8000));
      expect(range(text(c)), (start: ms(4200), end: ms(4600)));
      await c.flush();
    });

    test('moving a Pause away from a caption that starts on its hold keeps '
        'the caption on its footage', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.pause), ms(5000));
      final pause = c.selected!;
      c.add(start: ms(5000), end: ms(8000), text: 'Wait', outputTime: true);
      drag(c, pause, ms(9000), ms(9000) + (pause.end - pause.start));
      // The held frame at 5.0 s and the footage up to 7.0 s play once.
      expect(range(text(c)), (start: ms(5000), end: ms(7000)));
      await c.flush();
    });

    test('moving Speed Up under a sound keeps its length', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(3000), ms(5000));
      final fast = c.selected!;
      expect(c.timelineSpan(fast).end, ms(4000));
      c.addSound(
        id: 'boom',
        label: 'Big boom',
        start: ms(3000),
        end: ms(4400),
        duration: ms(1400),
        outputTime: true,
      );
      final original = sound(c);
      drag(c, fast, ms(2500), ms(4500));
      // The sound stays on the 3.0 s frame, which now plays at 2.75 s.
      expect(range(sound(c)), (start: ms(2750), end: ms(4150)));
      expect(sound(c).validSound, isTrue);
      // Dragging only the left edge earlier keeps it whole too.
      c.undo();
      expect(sound(c), original);
      drag(c, fast, ms(2000), ms(5000));
      expect(sound(c).end - sound(c).start, ms(1400));
      expect(sound(c).validSound, isTrue);
      await reopen(c);
      expect(c.layers.where((l) => l.isSound), hasLength(1));
      await c.flush();
      expect(errors, isEmpty);
    });

    test('widening a Replay keeps a caption on the second play', () async {
      final c = await open();
      addTime(c, const TimeEdit(kind: TimeKind.replay), ms(4000), ms(5000));
      final replay = c.selected!;
      // The second play shows 4.2-4.6 s of the recording at 5.2-5.6 s.
      c.add(start: ms(5200), end: ms(5600), text: 'Again', outputTime: true);
      c.select(replay.id);
      c.beginGesture();
      c.update(replay.copyWith(end: ms(5500)));
      c.endGesture();
      // The second play now starts at 5.5 s.
      expect(range(text(c)), (start: ms(5700), end: ms(6100)));
      await c.flush();
    });
  });

  group('adding edits under existing layers', () {
    test('Reverse and Boomerang leave result-time captions in place', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(8000), ms(10000));
      c.add(start: ms(2200), end: ms(2600), text: 'Uno', outputTime: true);
      c.add(start: ms(1800), end: ms(2400), text: 'Card', outputTime: true);
      List<({Duration start, Duration end})> captions() =>
          c.layers.where((l) => l.isText).map(range).toList();
      final original = captions();

      addAt(c, TimeKind.reverse, ms(2000));
      expect(c.timelineSpan(c.selected!).end, ms(3200));
      expect(captions(), original);
      c.remove();
      expect(captions(), original);

      addAt(c, TimeKind.boomerang, ms(2000));
      // Both captions stay on the first, forward play.
      expect(captions(), original);
      await c.flush();
    });

    test('a new Pause at the first frame of a caption shows it during the '
        'hold', () async {
      final c = await open();
      addAt(c, TimeKind.slowMotion, ms(1000));
      c.add(start: ms(6000), end: ms(7000), text: 'WAIT', outputTime: true);
      c.addSound(
        id: 'pop',
        label: 'Pop',
        start: ms(6000),
        end: ms(6500),
        duration: ms(500),
        outputTime: true,
      );
      addAt(c, TimeKind.pause, ms(6000));
      expect(range(text(c)), (start: ms(6000), end: ms(8000)));
      expect(sound(c).start, ms(6000));
      final visible = c.timeMap
          .project(c.layers)
          .where((l) => l.isText && l.visibleAt(ms(6500) - c.framing.start));
      expect(visible, hasLength(1));
      await c.flush();
    });

    test('dragging a pause under the first frame of a caption shows it during '
        'the hold', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.pause), ms(2000));
      final pause = c.selected!;
      // The recording at 5.0 s plays at 6.0 s after the one-second hold.
      c.add(start: ms(6000), end: ms(7000), text: 'WAIT', outputTime: true);
      c.select(pause.id);
      c.beginGesture();
      c.update(
        pause.copyWith(
          start: ms(5000),
          end: ms(5000) + TimeKind.pause.duration,
        ),
      );
      c.endGesture();
      expect(c.timelineSpan(c.selected!).start, ms(5000));
      expect(range(text(c)), (start: ms(5000), end: ms(7000)));
      await c.flush();
    });
  });

  group('longer and shorter edits', () {
    test('a caption that ends with a hold keeps covering it when the hold '
        'grows', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.pause), ms(5000));
      final pause = c.selected!;
      final insert = c.timeMap.visualInsertionRange(ms(5500), ms(2000));
      expect(insert.end, ms(6000));
      c.add(start: insert.start, end: insert.end, text: 'A', outputTime: true);
      c.add(start: ms(5200), end: ms(5800), text: 'B', outputTime: true);
      Caption caption(String label) =>
          c.layers.singleWhere((l) => l.isText && l.text == label);

      retime(c, pause.id, (t) => t.copyWith(hold: ms(2000)));
      expect(range(caption('A')), (start: ms(5500), end: ms(7000)));
      expect(range(caption('B')), (start: ms(5200), end: ms(5800)));

      // Shrinking and growing again still ends with the hold.
      retime(c, pause.id, (t) => t.copyWith(hold: ms(500)));
      retime(c, pause.id, (t) => t.copyWith(hold: ms(3000)));
      expect(range(caption('A')), (start: ms(5500), end: ms(8000)));
      expect(range(caption('B')), (start: ms(5200), end: ms(5800)));

      addTime(
        c,
        TimeEdit(kind: TimeKind.freezeFrame, hold: ms(1000)),
        ms(8000),
        ms(8500),
      );
      final freeze = c.selected!;
      final hold = c.timelineSpan(freeze);
      c.add(start: hold.start, end: hold.end, text: 'C', outputTime: true);
      retime(c, freeze.id, (t) => t.copyWith(hold: ms(2500)));
      expect(caption('C').end, c.timelineSpan(c.selected!).end);
      await c.flush();
    });

    test('a caption over a whole Replay covers every added play', () async {
      final c = await open();
      addTime(c, const TimeEdit(kind: TimeKind.replay), ms(5000), ms(6000));
      final replay = c.selected!;
      c.add(start: ms(5000), end: ms(7000), text: 'AGAIN', outputTime: true);
      // A caption on the second play only stays on that play.
      c.add(start: ms(6000), end: ms(7000), text: 'TWO', outputTime: true);
      retime(c, replay.id, (t) => t.copyWith(repeats: 3));
      expect(c.timelineSpan(c.selected!).end, ms(8000));
      final captions = c.layers.where((l) => l.isText).map(range).toList();
      expect(captions, [
        (start: ms(5000), end: ms(8000)),
        (start: ms(6000), end: ms(7000)),
      ]);
      await c.flush();
    });

    test('a sound before a shorter ending keeps its first frame and loses '
        'only its tail', () async {
      final c = await open();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(9500));
      final pause = c.selected!;
      expect(c.timelineDuration, ms(12000));
      c.addSound(
        id: 'boom',
        label: 'Boom',
        start: ms(9000),
        end: ms(11000),
        duration: ms(2000),
        outputTime: true,
      );
      final original = sound(c);
      c.add(start: ms(9000), end: ms(11000), text: 'BRUH', outputTime: true);

      // One drag that shrinks and grows the hold restores the full sound.
      c.select(pause.id);
      c.beginGesture();
      retime(c, pause.id, (t) => t.copyWith(hold: ms(500)));
      expect(range(sound(c)), (start: ms(9000), end: ms(10500)));
      retime(c, pause.id, (t) => t.copyWith(hold: ms(2000)));
      c.endGesture();
      expect(sound(c), original);

      // Separate choices keep the sound on its frame and trim the tail.
      c.select(text(c).id);
      c.update(text(c).copyWith(text: 'BRUH!'));
      retime(c, pause.id, (t) => t.copyWith(hold: ms(500)));
      expect(c.timelineDuration, ms(10500));
      expect(range(text(c)), (start: ms(9000), end: ms(10000)));
      expect(range(sound(c)), (start: ms(9000), end: ms(10500)));
      expect(sound(c).soundOffset, original.soundOffset);
      expect(sound(c).validSound, isTrue);

      c.undo();
      bypass(c, pause.id, true);
      expect(c.timelineDuration, ms(10000));
      expect(range(sound(c)), (start: ms(9000), end: ms(10000)));
      bypass(c, pause.id, false);
      expect(sound(c), original);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a censor beep saved on the video clock at the end is cut at the new '
        'end', () async {
      // Earlier builds of this editor saved beeps on the video clock.
      final pause = Caption(
        id: 1,
        text: 'Pause',
        start: ms(9500),
        end: ms(9500) + TimeKind.pause.duration,
        timing: TimeEdit(kind: TimeKind.pause, hold: ms(2000)),
      );
      await store.writeProject(
        await store.identify(clip),
        CaptionProject(
          layers: [
            pause,
            Caption(
              id: 2,
              text: 'Beep',
              start: ms(10000),
              end: ms(12000),
              outputTime: true,
              soundId: SoundSource.censorId,
              soundDuration: ms(2000),
              duck: 1,
            ),
          ],
        ),
      );
      final c = await open();
      retime(c, pause.id, (t) => t.copyWith(hold: ms(500)));
      final beep = sound(c);
      expect(range(beep), (start: ms(10000), end: ms(10500)));
      expect(beep.soundDuration, ms(500));
      expect(beep.validSound, isTrue);
      await c.flush();
      expect(errors, isEmpty);
    });

    test('a censor beep placed on a hold masks the words after it', () async {
      final c = await open();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(9500));
      final pause = c.selected!;
      c.addSound(
        id: SoundSource.censorId,
        label: 'Beep',
        start: ms(10000),
        end: ms(12000),
        duration: ms(2000),
        outputTime: true,
      );
      // The hold is silent. The beep goes on the footage that plays after
      // it, up to the end of the recording.
      final beep = sound(c);
      expect(beep.outputTime, isFalse);
      expect(range(beep), (start: pause.end, end: ms(10000)));
      expect(c.timelineSpan(beep).end, ms(12000));
      retime(c, pause.id, (t) => t.copyWith(hold: ms(500)));
      expect(sound(c), beep);
      expect(c.timelineSpan(beep).end, ms(10500));
      expect(beep.validSound, isTrue);
      await c.flush();
      expect(errors, isEmpty);
    });
  });

  group('trying values', () {
    test('Hold choices go back to the original placement', () async {
      final c = await open();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(4000));
      final pause = c.selected!;
      c.add(start: ms(5500), end: ms(6000), text: 'Wait', outputTime: true);
      final original = text(c);
      retime(c, pause.id, (t) => t.copyWith(hold: ms(250)));
      final shortened = text(c);
      expect(range(shortened), (start: ms(4250), end: ms(4750)));
      retime(c, pause.id, (t) => t.copyWith(hold: ms(2000)));
      expect(text(c), original);

      // Each choice is still its own undo step.
      c.undo();
      expect(text(c), shortened);
      c.undo();
      expect(text(c), original);
      c.redo();
      c.redo();
      expect(text(c), original);
      await c.flush();
    });

    test('Repeat choices keep a caption on the third play', () async {
      final c = await open();
      addTime(
        c,
        const TimeEdit(kind: TimeKind.replay, repeats: 3),
        ms(2000),
        ms(3000),
      );
      final replay = c.selected!;
      c.add(start: ms(4500), end: ms(5000), text: 'Again', outputTime: true);
      final original = text(c);
      retime(c, replay.id, (t) => t.copyWith(repeats: 2));
      retime(c, replay.id, (t) => t.copyWith(repeats: 3));
      expect(text(c), original);
      await c.flush();
    });

    test(
      'Speed choices give an end-of-clip sound its full length back',
      () async {
        final c = await open();
        addTime(c, TimeEdit.defaults(TimeKind.speedUp), ms(8000), ms(10000));
        final fast = c.selected!;
        expect(c.timelineDuration, ms(9000));
        c.addSound(
          id: 'boom',
          label: 'Boom',
          start: ms(7000),
          end: ms(9000),
          duration: ms(2000),
          outputTime: true,
        );
        final original = sound(c);
        retime(c, fast.id, (t) => t.copyWith(speed: 8, endSpeed: 8));
        expect(range(sound(c)), (start: ms(7000), end: ms(8250)));
        retime(c, fast.id, (t) => t.copyWith(speed: 2, endSpeed: 2));
        expect(sound(c), original);
        await c.flush();
      },
    );

    test('a change to a layer between two choices is kept', () async {
      final c = await open();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(4000));
      final pause = c.selected!;
      c.add(start: ms(5500), end: ms(6000), text: 'Wait', outputTime: true);
      retime(c, pause.id, (t) => t.copyWith(hold: ms(250)));
      c.select(text(c).id);
      c.update(text(c).copyWith(start: ms(8000), end: ms(8500)));
      retime(c, pause.id, (t) => t.copyWith(hold: ms(2000)));
      // The recording at 7.75 s now plays at 9.75 s.
      expect(range(text(c)), (start: ms(9750), end: ms(10250)));
      await c.flush();
    });
  });
}
