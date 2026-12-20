import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_library.dart';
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

  // A project with a caption that has nothing to do with the layers under
  // test. Changing it in between makes sure that no remembered choice puts
  // them back.
  Future<CaptionController> withOther() async {
    final c = await open();
    c.add(start: ms(1000), end: ms(2000), text: 'Other', outputTime: true);
    return c;
  }

  void touch(CaptionController c) {
    final other = c.layers.singleWhere(
      (l) => l.isText && l.text.startsWith('Other'),
    );
    c.select(other.id);
    c.update(other.copyWith(text: '${other.text}!'));
  }

  Caption placeSound(
    CaptionController c,
    Duration start,
    Duration end, {
    Duration fadeIn = Duration.zero,
    Duration fadeOut = Duration.zero,
  }) {
    expect(
      c.addSound(
        id: 'boom',
        label: 'Boom',
        start: start,
        end: end,
        duration: end - start,
        outputTime: true,
      ),
      isTrue,
    );
    c.select(sound(c).id);
    c.update(sound(c).copyWith(fadeIn: fadeIn, fadeOut: fadeOut));
    return sound(c);
  }

  List<Map<String, dynamic>> json(List<Caption> layers) => [
    for (final layer in layers) layer.toJson(),
  ];

  // The whole sound, also when the end of the video cuts it for now.
  Record whole(Caption sound) => (
    sound.uncut?.length ?? sound.end - sound.start,
    sound.uncut?.fadeIn ?? sound.fadeIn,
    sound.uncut?.fadeOut ?? sound.fadeOut,
    sound.soundOffset,
  );

  // Turning every edit off, trimming every edit away or shortening every
  // hold, then reopening the clip and going back gives each layer on the
  // video both of its ends back. A sound also gets its length and fades
  // back when the shorter video cut them.
  Future<void> roundTrips(
    CaptionController c,
    Random random,
    String name,
  ) async {
    Future<void> reopened(String step) async {
      await c.flush();
      await reopen(c);
      expect(c.loadState, ProjectLoadState.loaded, reason: '$name, $step');
    }

    // A sound with fades that ends with the video. A shorter video cuts it.
    final last = c.timelineDuration;
    if (c.addSound(
      id: 'boom',
      label: 'End',
      start: last - ms(1500),
      end: last,
      duration: ms(1500),
      outputTime: true,
    )) {
      c.update(
        c.selected!.copyWith(
          fadeIn: ms(random.nextInt(1500)),
          fadeOut: ms(random.nextInt(1500)),
        ),
      );
    }
    final placed = c.layers;
    final active = [
      for (final layer in Caption.timeTrack(placed))
        if (!layer.bypassed) layer,
    ];

    for (final edit in active) {
      bypass(c, edit.id, true);
    }
    await reopened('off');
    for (final edit in [...active]..shuffle(random)) {
      bypass(c, edit.id, false);
    }
    expect(errors, isEmpty, reason: '$name, off and on');
    expect(json(c.layers), json(placed), reason: '$name, off and on');
    expect(c.layers, placed, reason: '$name, off and on');

    // The longest stretch of the recording without an edit.
    final framing = c.framing;
    var gap = (start: Duration.zero, end: Duration.zero);
    var from = Duration.zero;
    for (final edit in [...active, null]) {
      final to = edit?.start ?? clip.duration;
      if (to - from > gap.end - gap.start) gap = (start: from, end: to);
      if (edit != null && edit.end > from) from = edit.end;
    }
    if (gap.end - gap.start >= ms(100)) {
      c.setFraming(start: gap.start, end: gap.end, crop: framing.crop);
      await reopened('trim');
      c.setFraming(start: framing.start, end: framing.end, crop: framing.crop);
      expect(errors, isEmpty, reason: '$name, trim and back');
      expect(json(c.layers), json(placed), reason: '$name, trim and back');
      expect(c.layers, placed, reason: '$name, trim and back');
    }

    final holds = [
      for (final edit in active)
        if (edit.timing!.kind case TimeKind.pause || TimeKind.freezeFrame)
          if (c.timeMap.includes(edit)) edit,
    ];
    // A layer edge in the part of a hold that gets cut stays at the end of
    // the shorter hold. A sound still plays its whole length from there.
    final cut = [
      for (final edit in holds)
        for (final span in c.timeMap.timelineSpans(edit))
          (start: span.start + TimeEdit.minHold, end: span.end),
    ];
    bool moves(Duration position) =>
        cut.any((part) => position >= part.start && position < part.end);
    for (final edit in holds) {
      retime(c, edit.id, (t) => t.copyWith(hold: TimeEdit.minHold));
    }
    await reopened('holds');
    for (final edit in [...holds]..shuffle(random)) {
      retime(c, edit.id, (t) => t.copyWith(hold: edit.timing!.hold));
    }
    expect(errors, isEmpty, reason: '$name, holds');
    final now = {for (final layer in c.layers) layer.id: layer};
    for (final layer in placed) {
      if (!layer.outputTime) continue;
      final after = now[layer.id]!;
      if (layer.isSound && !layer.isCensor) {
        expect(
          whole(after),
          whole(layer),
          reason: '$name, holds, layer ${layer.id}',
        );
        // Back at its first frame, a sound is back whole, not still cut.
        if (after.start == layer.start) {
          expect(after, layer, reason: '$name, holds, layer ${layer.id}');
        }
      }
      if (!moves(layer.start) && !moves(layer.end)) {
        expect(
          range(after),
          range(layer),
          reason: '$name, holds, layer ${layer.id}',
        );
      }
    }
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
    await roundTrips(c, random, name);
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
      expect(wait().suspendedAnchor, isNull);
      expect(wait().suspendedEnd, (
        editId: pause.id,
        offset: ms(500),
        nested: false,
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

    test('a saved end anchor keeps the end of a layer that starts '
        'elsewhere', () {
      final layer = Caption(
        id: 4,
        text: 'Across',
        start: ms(1000),
        end: ms(2000),
        outputTime: true,
        suspendedAnchor: (editId: 2, offset: ms(300), endOffset: null),
        suspendedEnd: (editId: 3, offset: ms(500), nested: false),
      );
      final json = layer.toJson();
      expect(json['suspendedEnd'], {'id': 3, 'offsetUs': 500000});
      expect(Caption.fromJson(json), layer);
      expect(
        Caption.fromJson({...json}..remove('suspendedEnd')).suspendedEnd,
        isNull,
      );

      // Earlier builds saved a layer that only ends inside the pass with a
      // negative start offset.
      final legacy = Caption.fromJson(
        {
          ...json,
          'suspendedAnchor': {
            'id': 3,
            'offsetUs': -400000,
            'endOffsetUs': 500000,
          },
        }..remove('suspendedEnd'),
      );
      expect(legacy.suspendedAnchor, isNull);
      expect(legacy.suspendedEnd, (editId: 3, offset: ms(500), nested: false));
      expect(Caption.fromJson(legacy.toJson()), legacy);

      for (final (reason, value) in [
        ('no length into the pass', {'id': 3, 'offsetUs': 0}),
        ('a negative offset', {'id': 3, 'offsetUs': -1}),
        ('no edit', {'id': 0, 'offsetUs': 500000}),
        ('a missing offset', {'id': 3}),
        ('text', 'late'),
      ]) {
        expect(
          () => Caption.fromJson({...json, 'suspendedEnd': value}),
          throwsFormatException,
          reason: reason,
        );
      }
      // Only one end anchor, and only on the video clock.
      expect(
        () => Caption.fromJson({
          ...json,
          'suspendedAnchor': {
            'id': 3,
            'offsetUs': -400000,
            'endOffsetUs': 500000,
          },
        }),
        throwsFormatException,
      );
      expect(
        () => Caption.fromJson(
          {...json}
            ..remove('outputTime')
            ..remove('suspendedAnchor'),
        ),
        throwsFormatException,
      );

      // An end anchor alone is saved the way earlier builds saved it, a
      // start anchor before the pass, so they still bring the end back.
      // Those builds only look at the sign of that start.
      final alone = Caption(
        id: 4,
        text: 'Across',
        start: ms(1000),
        end: ms(2000),
        outputTime: true,
        suspendedEnd: (editId: 3, offset: ms(500), nested: false),
      );
      final saved = alone.toJson();
      expect(saved.containsKey('suspendedEnd'), isFalse);
      expect(saved['suspendedAnchor'], {
        'id': 3,
        'offsetUs': -1,
        'endOffsetUs': 500000,
      });
      expect(Caption.fromJson(saved), alone);

      // Moving or copying the layer detaches it from the hidden passes.
      expect(layer.copyWith(text: 'Changed').suspendedEnd, layer.suspendedEnd);
      for (final moved in [
        layer.copyWith(id: 9),
        layer.copyWith(start: ms(900)),
        layer.copyWith(end: ms(2100)),
        layer.copyWith(outputTime: false),
      ]) {
        expect(moved.suspendedEnd, isNull);
        expect(moved.suspendedAnchor, isNull);
      }
    });

    test('a cut sound saves its whole length and fades', () {
      final cut = Caption(
        id: 3,
        text: 'Boom',
        start: ms(9000),
        end: ms(10000),
        outputTime: true,
        soundId: 'boom',
        soundDuration: ms(2500),
        soundOffset: ms(500),
        fadeIn: ms(1000),
        fadeOut: ms(1000),
        uncut: (length: ms(2000), fadeIn: ms(1500), fadeOut: ms(1800)),
      );
      expect(cut.validSound, isTrue);
      final json = cut.toJson();
      expect(json['uncut'], {
        'lengthUs': 2000000,
        'fadeInUs': 1500000,
        'fadeOutUs': 1800000,
      });
      expect(Caption.fromJson(json), cut);
      // A sound saved before the cut was remembered opens as it was.
      final plain = Caption.fromJson({...json}..remove('uncut'));
      expect(plain.uncut, isNull);
      expect(plain.validSound, isTrue);

      for (final (reason, value) in [
        (
          'not longer than the sound',
          {'lengthUs': 1000000, 'fadeInUs': 0, 'fadeOutUs': 0},
        ),
        (
          'longer than the rest of the sound file',
          {'lengthUs': 2000001, 'fadeInUs': 0, 'fadeOutUs': 0},
        ),
        (
          'a fade longer than the sound',
          {'lengthUs': 2000000, 'fadeInUs': 2000001, 'fadeOutUs': 0},
        ),
        (
          'a negative fade',
          {'lengthUs': 2000000, 'fadeInUs': 0, 'fadeOutUs': -1},
        ),
        ('a missing fade', {'lengthUs': 2000000, 'fadeInUs': 0}),
        ('text', 'late'),
      ]) {
        expect(
          () => Caption.fromJson({...json, 'uncut': value}),
          throwsFormatException,
          reason: reason,
        );
      }
      // Only a sound on the video clock. A censor beep follows its footage.
      expect(
        () => Caption.fromJson({...json}..remove('outputTime')),
        throwsFormatException,
      );
      expect(
        () => Caption.fromJson({...json, 'soundId': SoundSource.censorId}),
        throwsFormatException,
      );
      final title = Caption(
        id: 4,
        text: 'Title',
        start: ms(9000),
        end: ms(10000),
        outputTime: true,
      ).toJson();
      expect(
        () => Caption.fromJson({...title, 'uncut': json['uncut']}),
        throwsFormatException,
      );

      // Volume and mute keep it. Moving, copying or editing the sound itself
      // keeps the sound as it is now.
      expect(cut.copyWith(gain: .5, muted: true).uncut, cut.uncut);
      for (final changed in [
        cut.copyWith(id: 9),
        cut.copyWith(start: ms(8900)),
        cut.copyWith(end: ms(9900)),
        cut.copyWith(fadeIn: ms(10)),
        cut.copyWith(fadeOut: ms(10)),
        cut.copyWith(soundOffset: ms(400)),
        cut.copyWith(outputTime: false),
        cut.trimTo(ms(9000), ms(9500)),
      ]) {
        expect(changed.uncut, isNull);
      }
    });

    group('a sound cut by the end of the video', () {
      test('keeps its length and fades when the pause it starts on is turned '
          'off and on, with other changes and a reopen in between', () async {
        final c = await withOther();
        addAt(c, TimeKind.pause, ms(9500));
        final pause = c.selected!;
        expect(c.timelineDuration, ms(11000));
        final original = placeSound(
          c,
          ms(9500),
          ms(10500),
          fadeIn: ms(800),
          fadeOut: ms(900),
        );

        bypass(c, pause.id, true);
        final cut = sound(c);
        expect(range(cut), (start: ms(9500), end: ms(10000)));
        expect((cut.fadeIn, cut.fadeOut), (ms(500), ms(500)));
        expect(cut.uncut, (
          length: ms(1000),
          fadeIn: ms(800),
          fadeOut: ms(900),
        ));
        expect(cut.validSound, isTrue);
        touch(c);
        bypass(c, pause.id, false);
        expect(sound(c), original);

        bypass(c, pause.id, true);
        touch(c);
        await c.flush();
        await reopen(c);
        expect(sound(c), cut);
        bypass(c, pause.id, false);
        expect(sound(c), original);
        await c.flush();
        expect(errors, isEmpty);
      });

      test('keeps its length when it starts before a longer pause that is '
          'turned off, also after reopening', () async {
        final c = await withOther();
        addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(9500));
        final pause = c.selected!;
        final original = placeSound(
          c,
          ms(9000),
          ms(11000),
          fadeIn: ms(1500),
          fadeOut: ms(1800),
        );
        bypass(c, pause.id, true);
        expect(range(sound(c)), (start: ms(9000), end: ms(10000)));
        expect(sound(c).suspendedAnchor, isNull);
        touch(c);
        await c.flush();
        await reopen(c);
        bypass(c, pause.id, false);
        expect(sound(c), original);
        await c.flush();
        expect(errors, isEmpty);
      });

      test('keeps its length when the end of the video is trimmed before it '
          'and back in two steps', () async {
        final c = await withOther();
        addAt(c, TimeKind.pause, ms(9500));
        final original = placeSound(
          c,
          ms(9500),
          ms(10500),
          fadeIn: ms(800),
          fadeOut: ms(900),
        );
        for (final reopening in [false, true]) {
          c.setFraming(start: Duration.zero, end: ms(9400), crop: null);
          expect(range(sound(c)), (start: ms(9500), end: ms(10000)));
          if (reopening) {
            await c.flush();
            await reopen(c);
          }
          c.setFraming(start: Duration.zero, end: ms(10000), crop: null);
          expect(sound(c), original, reason: 'reopened: $reopening');
        }
        await c.flush();
        expect(errors, isEmpty);
      });

      // Each edit ends the video at 11 s and the sound plays to its end.
      for (final (name, timing, edit, start, end) in [
        (
          'Slow Motion',
          TimeEdit.defaults(TimeKind.slowMotion),
          (start: ms(9000), end: ms(10000)),
          ms(9500),
          ms(11000),
        ),
        (
          'Freeze & Skip',
          TimeEdit(kind: TimeKind.freezeFrame, hold: ms(1500)),
          (start: ms(9000), end: ms(9500)),
          ms(9000),
          ms(10500),
        ),
      ]) {
        test('keeps its length on $name at the end when the edit is turned '
            'off or trimmed away and back', () async {
          final c = await withOther();
          addTime(c, timing, edit.start, edit.end);
          final id = c.selected!.id;
          expect(c.timelineDuration, ms(11000));
          final original = placeSound(
            c,
            start,
            end,
            fadeIn: ms(1200),
            fadeOut: ms(1400),
          );

          bypass(c, id, true);
          expect(sound(c).end, ms(10000));
          expect(sound(c).uncut, isNotNull);
          touch(c);
          await c.flush();
          await reopen(c);
          bypass(c, id, false);
          expect(sound(c), original);

          c.setFraming(start: Duration.zero, end: ms(8500), crop: null);
          expect(sound(c).end, ms(10000));
          touch(c);
          await c.flush();
          await reopen(c);
          c.setFraming(start: Duration.zero, end: ms(10000), crop: null);
          expect(sound(c), original);
          await c.flush();
          expect(errors, isEmpty);
        });
      }

      // Pauses at 8 s and 9 s of the recording, and a sound from half a second
      // into the first hold to the end of the video.
      for (final secondFirst in [false, true]) {
        test('gets its length back when the two pauses that cut it are turned '
            'on again, ${secondFirst ? 'the second' : 'the first'} '
            'first', () async {
          final c = await withOther();
          addTime(c, TimeEdit.defaults(TimeKind.pause), ms(8000));
          final a = c.selected!;
          addTime(c, TimeEdit.defaults(TimeKind.pause), ms(9000));
          final b = c.selected!;
          expect(c.timelineDuration, ms(12000));
          final original = placeSound(
            c,
            ms(8500),
            ms(11500),
            fadeIn: ms(1000),
            fadeOut: ms(2500),
          );
          bypass(c, a.id, true);
          expect(range(sound(c)), (start: ms(8000), end: ms(11000)));
          bypass(c, b.id, true);
          expect(range(sound(c)), (start: ms(8000), end: ms(10000)));
          expect(sound(c).fadeOut, ms(2000));
          touch(c);
          await c.flush();
          await reopen(c);
          for (final edit in secondFirst ? [b, a] : [a, b]) {
            bypass(c, edit.id, false);
          }
          expect(sound(c), original);
          await c.flush();
          expect(errors, isEmpty);
        });
      }

      test('grows back when a shorter hold gets longer again, also after '
          'other changes and a reopen', () async {
        final c = await withOther();
        addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(9500));
        final pause = c.selected!;
        final original = placeSound(
          c,
          ms(9000),
          ms(11000),
          fadeIn: ms(1500),
          fadeOut: ms(1800),
        );
        retime(c, pause.id, (t) => t.copyWith(hold: ms(500)));
        expect(range(sound(c)), (start: ms(9000), end: ms(10500)));
        expect((sound(c).fadeIn, sound(c).fadeOut), (ms(1500), ms(1500)));
        touch(c);
        await c.flush();
        await reopen(c);
        retime(c, pause.id, (t) => t.copyWith(hold: ms(2000)));
        expect(sound(c), original);
        await c.flush();
        expect(errors, isEmpty);
      });

      test('keeps a fade that is changed while it is cut', () async {
        final c = await withOther();
        addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(9500));
        final pause = c.selected!;
        placeSound(c, ms(9000), ms(11000), fadeIn: ms(1500), fadeOut: ms(1800));
        bypass(c, pause.id, true);
        c.select(sound(c).id);
        c.update(sound(c).copyWith(fadeOut: ms(300)));
        expect(sound(c).uncut, isNull);
        bypass(c, pause.id, false);
        expect(range(sound(c)), (start: ms(9000), end: ms(10000)));
        expect((sound(c).fadeIn, sound(c).fadeOut), (ms(1000), ms(300)));
        await c.flush();
        expect(errors, isEmpty);
      });
    });

    group('a layer from one hidden edit to another', () {
      final kinds =
          <String, void Function(CaptionController, Duration, Duration)>{
            'a caption': (c, start, end) =>
                c.add(start: start, end: end, text: 'Title', outputTime: true),
            'a sticker': (c, start, end) => c.add(
              start: start,
              end: end,
              stickerId: 'gg',
              outputTime: true,
            ),
            'an effect': (c, start, end) => c.add(
              start: start,
              end: end,
              effect: EffectKind.vhs,
              outputTime: true,
            ),
          };

      // Turns [off] off in that order, changes something else, maybe
      // reopens the clip, then turns [on] on in that order. The selected
      // layer, which was added last, must be exactly where it was.
      Future<void> expectBoth(
        CaptionController c,
        List<Caption> off,
        List<Caption> on, {
        required bool reopening,
      }) async {
        final id = c.selected!.id;
        Caption layer() => c.layers.singleWhere((l) => l.id == id);
        final original = layer();
        for (final edit in off) {
          bypass(c, edit.id, true);
        }
        touch(c);
        if (reopening) {
          await c.flush();
          await reopen(c);
        }
        for (final edit in on) {
          bypass(c, edit.id, false);
        }
        expect(layer().toJson(), original.toJson());
        expect(layer(), original);
        await c.flush();
        expect(errors, isEmpty);
      }

      // One-second pauses at 2 s and 6 s on the video. The layer starts half
      // a second into the first hold and ends half a second into the second.
      for (final MapEntry(key: kind, value: place) in kinds.entries) {
        for (final (off, on) in [
          ('AB', 'AB'),
          ('AB', 'BA'),
          ('BA', 'AB'),
          ('BA', 'BA'),
        ]) {
          for (final reopening in [false, true]) {
            test('$kind from one hold to another keeps both ends when the '
                'pauses are turned off in order $off and on in order $on'
                '${reopening ? ' after reopening' : ''}', () async {
              final c = await withOther();
              addAt(c, TimeKind.pause, ms(2000));
              final a = c.selected!;
              addAt(c, TimeKind.pause, ms(6000));
              final b = c.selected!;
              expect(c.timelineSpan(b).start, ms(6000));
              place(c, ms(2500), ms(6500));
              List<Caption> edits(String order) => [
                for (final name in order.split('')) name == 'A' ? a : b,
              ];
              await expectBoth(c, edits(off), edits(on), reopening: reopening);
            });
          }
        }
      }

      test('a caption from the second play of one Replay to the second play '
          'of another keeps both ends', () async {
        final c = await withOther();
        addTime(c, const TimeEdit(kind: TimeKind.replay), ms(2000), ms(3000));
        final a = c.selected!;
        addTime(c, const TimeEdit(kind: TimeKind.replay), ms(6000), ms(7000));
        final b = c.selected!;
        expect(c.timelineSpan(b).start, ms(7000));
        c.add(start: ms(3200), end: ms(8300), text: 'Title', outputTime: true);
        await expectBoth(c, [a, b], [a, b], reopening: true);
      });

      test('a caption from a Pause hold to a Freeze & Skip hold keeps both '
          'ends', () async {
        final c = await withOther();
        addAt(c, TimeKind.pause, ms(2000));
        final a = c.selected!;
        addTime(
          c,
          TimeEdit(kind: TimeKind.freezeFrame, hold: ms(1000)),
          ms(6000),
          ms(6500),
        );
        final b = c.selected!;
        expect(c.timelineSpan(b).start, ms(7000));
        c.add(start: ms(2500), end: ms(7500), text: 'Title', outputTime: true);
        await expectBoth(c, [a, b], [b, a], reopening: true);
      });

      for (final on in ['CAB', 'BCA', 'ABC']) {
        test('a caption from the first of three holds to the last keeps both '
            'ends when they are turned on in order $on', () async {
          final c = await withOther();
          final pauses = <String, Caption>{};
          for (final (name, at) in [('A', 2000), ('B', 4000), ('C', 6000)]) {
            addTime(c, TimeEdit.defaults(TimeKind.pause), ms(at));
            pauses[name] = c.selected!;
          }
          expect(c.timelineSpan(pauses['C']!).start, ms(8000));
          c.add(
            start: ms(2500),
            end: ms(8500),
            text: 'Title',
            outputTime: true,
          );
          await expectBoth(
            c,
            [pauses['A']!, pauses['B']!, pauses['C']!],
            [for (final name in on.split('')) pauses[name]!],
            reopening: true,
          );
        });
      }

      test(
        'a caption from one Slow Motion to another keeps both ends',
        () async {
          final c = await withOther();
          addTime(
            c,
            TimeEdit.defaults(TimeKind.slowMotion),
            ms(2000),
            ms(3000),
          );
          final a = c.selected!;
          addTime(
            c,
            TimeEdit.defaults(TimeKind.slowMotion),
            ms(6000),
            ms(7000),
          );
          final b = c.selected!;
          expect(c.timelineSpan(b).start, ms(7000));
          c.add(
            start: ms(3000),
            end: ms(8000),
            text: 'Title',
            outputTime: true,
          );
          await expectBoth(c, [a, b], [b, a], reopening: true);
        },
      );

      // A one-second Pause at 5 s and a Freeze & Skip right after it. A
      // caption in the hold has no footage of its own once the pause is off.
      // It keeps its length and so ends on the Freeze & Skip hold.
      for (final pauseFirst in [false, true]) {
        test('a caption inside a pause hold comes back when the pause and the '
            'edit its end moved onto are turned on again, '
            '${pauseFirst ? 'the pause' : 'the other edit'} first', () async {
          final c = await withOther();
          addTime(c, TimeEdit.defaults(TimeKind.pause), ms(5000));
          final pause = c.selected!;
          addTime(
            c,
            TimeEdit(kind: TimeKind.freezeFrame, hold: ms(1000)),
            ms(5001),
            ms(5501),
          );
          final freeze = c.selected!;
          c.add(
            start: ms(5200),
            end: ms(5800),
            text: 'Title',
            outputTime: true,
          );
          final id = c.selected!.id;
          Caption title() => c.layers.singleWhere((l) => l.id == id);
          final original = title();
          bypass(c, pause.id, true);
          expect(range(title()), (start: ms(5000), end: ms(5600)));
          bypass(c, freeze.id, true);
          expect(title().suspendedEnd?.nested, isTrue);
          touch(c);
          await c.flush();
          await reopen(c);
          if (!pauseFirst) {
            bypass(c, freeze.id, false);
            expect(range(title()), (start: ms(5000), end: ms(5600)));
          }
          bypass(c, pause.id, false);
          bypass(c, freeze.id, false);
          expect(title(), original);
          await c.flush();
          expect(errors, isEmpty);
        });
      }

      // Slow Motion over 4-5 s of the recording plays from 4 to 6 s, and a
      // one-second Pause follows it. The caption runs from the middle of the
      // Slow Motion into the hold. With the pause off, it ends where the
      // Slow Motion ends.
      for (final pauseFirst in [false, true]) {
        test('a caption from Slow Motion into the pause after it comes back '
            'when both are turned on again, '
            '${pauseFirst ? 'the pause' : 'Slow Motion'} first', () async {
          final c = await withOther();
          addTime(
            c,
            TimeEdit.defaults(TimeKind.slowMotion),
            ms(4000),
            ms(5000),
          );
          final slow = c.selected!;
          addTime(c, TimeEdit.defaults(TimeKind.pause), ms(5000));
          final pause = c.selected!;
          c.add(
            start: ms(5000),
            end: ms(6500),
            text: 'Title',
            outputTime: true,
          );
          final id = c.selected!.id;
          Caption title() => c.layers.singleWhere((l) => l.id == id);
          final original = title();
          bypass(c, pause.id, true);
          expect(range(title()), (start: ms(5000), end: ms(6000)));
          bypass(c, slow.id, true);
          expect(title().suspendedEnd?.nested, isFalse);
          expect(title().suspendedAnchor?.endOffset, ms(2000));
          touch(c);
          await c.flush();
          await reopen(c);
          if (!pauseFirst) {
            bypass(c, slow.id, false);
            expect(range(title()), (start: ms(5000), end: ms(6000)));
          }
          bypass(c, pause.id, false);
          bypass(c, slow.id, false);
          expect(title(), original);
          await c.flush();
          expect(errors, isEmpty);
        });
      }

      test('an end anchor saved by an earlier build still brings the end '
          'back', () async {
        // Earlier builds saved it as a negative start offset.
        await store.writeProject(
          await store.identify(clip),
          CaptionProject(
            layers: [
              Caption(
                id: 1,
                text: 'Pause',
                start: ms(5000),
                end: ms(5000) + TimeKind.pause.duration,
                timing: TimeEdit.defaults(TimeKind.pause),
                bypassed: true,
              ),
              Caption.fromJson({
                ...Caption(
                  id: 2,
                  text: 'Title',
                  start: ms(1000),
                  end: ms(5000),
                  outputTime: true,
                ).toJson(),
                'suspendedAnchor': {
                  'id': 1,
                  'offsetUs': -4000000,
                  'endOffsetUs': 500000,
                },
              }),
            ],
          ),
        );
        final c = await open();
        expect(c.loadState, ProjectLoadState.loaded);
        expect(text(c).suspendedEnd, (
          editId: 1,
          offset: ms(500),
          nested: false,
        ));
        bypass(c, 1, false);
        expect(range(text(c)), (start: ms(1000), end: ms(5500)));
        expect(text(c).suspendedEnd, isNull);
        await c.flush();
        expect(errors, isEmpty);
      });
    });

    test('copies, presets and inserted presets leave the saved anchors and '
        'the cut behind', () async {
      final c = await withOther();
      addTime(c, TimeEdit(kind: TimeKind.pause, hold: ms(2000)), ms(9500));
      final pause = c.selected!;
      c.add(start: ms(8000), end: ms(10000), text: 'Title', outputTime: true);
      final titleId = c.selected!.id;
      Caption title() => c.layers.singleWhere((l) => l.id == titleId);
      placeSound(c, ms(9000), ms(11000), fadeIn: ms(1500), fadeOut: ms(1800));
      bypass(c, pause.id, true);
      expect(title().suspendedEnd, isNotNull);
      expect(sound(c).uncut, isNotNull);
      bool detached(Caption l) =>
          l.suspendedAnchor == null &&
          l.suspendedEnd == null &&
          l.uncut == null;

      c.select(titleId);
      final copy = c.duplicate();
      expect(copy, isNotNull);
      expect(detached(copy!), isTrue);
      expect(sound(c).copyWith(id: 99).uncut, isNull);

      final library = FunLibrary(directory: folder);
      await library.open({});
      final preset = await library.save('Mix', [
        title(),
        sound(c),
      ], timeline: c.timeMap);
      expect(preset.layers.every(detached), isTrue);
      for (final file in folder.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.json')) continue;
        final saved = await file.readAsString();
        expect(saved, isNot(contains('uncut')), reason: file.path);
        expect(saved, isNot(contains('suspended')), reason: file.path);
      }

      final before = {for (final l in c.layers) l.id};
      expect(
        c.addPreset('Again', [title(), sound(c)], outputTime: true),
        isTrue,
      );
      final inserted = c.layers.where((l) => !before.contains(l.id)).toList();
      expect(inserted, hasLength(2));
      expect(inserted.every(detached), isTrue);
      await c.flush();
      expect(errors, isEmpty);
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

    test('a title touching either end of a backward play stays on that '
        'play when the opposite side is trimmed', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.boomerang), ms(4000), ms(5000));
      c.add(start: ms(5000), end: ms(5500), text: 'Back', outputTime: true);
      c.setFraming(start: ms(4100), end: c.duration, crop: null);
      expect(range(text(c)), (start: ms(5000), end: ms(5500)));
      c.undo();
      c.update(text(c).copyWith(start: ms(5500), end: ms(6000)));
      c.setFraming(start: Duration.zero, end: ms(4900), crop: null);
      expect(range(text(c)), (start: ms(5300), end: ms(5800)));
      await c.flush();
    });

    test('trimming both sides of Boomerang keeps the exact edges of a '
        'title on the backward play', () async {
      final c = await open();
      addTime(c, TimeEdit.defaults(TimeKind.boomerang), ms(4000), ms(5000));
      c.add(
        start: const Duration(microseconds: 5180001),
        end: const Duration(microseconds: 5630002),
        text: 'Back',
        outputTime: true,
      );
      final before = text(c);
      c.setFraming(start: ms(4100), end: ms(4950), crop: null);
      // The return trip starts 50 ms earlier and skips its first 50 ms.
      final after = (
        start: const Duration(microseconds: 5080001),
        end: const Duration(microseconds: 5530002),
      );
      expect(range(text(c)), after);
      c.undo();
      expect(text(c), before);
      c.redo();
      await reopen(c);
      expect(range(text(c)), after);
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
