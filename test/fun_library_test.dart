import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_library.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/library_failure.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_pack.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_art.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'source_frame.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late File index;
  FunLibrary create() => FunLibrary(directory: folder);

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('studio-fun-');
    addTearDown(() => folder.delete(recursive: true));
    index = File.fromUri(folder.uri.resolve('library.json'));
  });

  const words = Caption(
    id: 23,
    text: 'A close call',
    start: Duration(milliseconds: 2250),
    end: Duration(seconds: 4),
    groupId: 7,
    groupName: 'Previous take',
    entrance: CaptionMotion.bounce,
    angle: -.2,
  );

  test(
    'near the out point the entire preset moves together or lists every cut',
    () {
      final recipe = FunPreset(
        id: 'cue',
        name: 'Cue',
        layers: [
          words.copyWith(id: 1, clearGroup: true, start: Duration.zero),
          words.copyWith(id: 2, clearGroup: true),
        ],
      );
      const start = Duration(seconds: 3);
      final shifted = recipe.place(
        position: const Duration(seconds: 9),
        timeline: TimeMap(
          layers: const [],
          start: start,
          end: const Duration(seconds: 10),
          sourceFrame: testSourceFrame,
        ),
      );
      expect(shifted.at, const Duration(seconds: 6));
      expect(shifted.shifted, isTrue);
      expect(shifted.layers.last.start, const Duration(milliseconds: 8250));
      expect(shifted.layers.last.end, const Duration(seconds: 10));
      expect(shifted.shortened, isEmpty);
      expect(shifted.omitted, isEmpty);
      final shortened = recipe.place(
        position: const Duration(seconds: 4),
        timeline: TimeMap(
          layers: const [],
          start: start,
          end: const Duration(seconds: 5),
          sourceFrame: testSourceFrame,
        ),
      );
      expect(shortened.at, start);
      expect(shortened.layers.single.end, const Duration(seconds: 5));
      expect(shortened.shortened.single.id, 1);
      expect(shortened.omitted.single.id, 2);
      expect(recipe.layers.last.end, const Duration(seconds: 4));
    },
  );

  test('a timed preset fits between time edits like a single edit', () {
    final preset = FunPreset.builtIns(const {})
        .singleWhere((preset) => preset.id == 'instant-replay');
    final member = preset.layers.singleWhere((l) => l.isTime);
    Duration ms(int value) => Duration(milliseconds: value);
    Caption edit(int id, TimeKind kind, int start, int end) => Caption(
      id: id,
      text: kind.label,
      start: ms(start),
      end: ms(end),
      timing: TimeEdit.defaults(kind),
    );
    final replay = edit(10, TimeKind.replay, 5000, 5900);
    PresetPlacement place(int at, List<Caption> edits) => preset.place(
      position: ms(at),
      timeline: TimeMap(
        layers: edits,
        start: Duration.zero,
        end: ms(10000),
        sourceFrame: testSourceFrame,
      ),
    );
    Caption timed(PresetPlacement placement) =>
        placement.layers.singleWhere((l) => l.isTime);

    // Only 0.4 s are free before the Replay: the 1.2 s preset moves earlier.
    final shifted = place(4600, [replay]);
    expect(shifted.shifted, isTrue);
    expect((timed(shifted).start, timed(shifted).end), (ms(3800), ms(5000)));
    expect(shifted.shortened, isEmpty);
    expect(shifted.omitted, isEmpty);

    // Between two edits with less room than the preset, it is shortened.
    final trimmed = place(4600, [
      edit(11, TimeKind.reverse, 4000, 4500),
      replay,
    ]);
    expect((timed(trimmed).start, timed(trimmed).end), (ms(4500), ms(5000)));
    expect(trimmed.shortened.map((l) => l.id), [member.id]);
    expect(trimmed.omitted, isNotEmpty);

    // Inside an existing edit nothing moves, so the editor reports it.
    final inside = place(5300, [replay]);
    expect(timed(inside).start, ms(5300));
    expect(inside.shifted, isFalse);

    // The disabled edit still reserves the footage after the hold.
    final pause = edit(12, TimeKind.pause, 2000, 2001).withPauseAnchor();
    final disabled = replay.copyWith(start: ms(2800), bypassed: true);
    final clock = TimeMap(
      layers: [disabled, pause],
      start: ms(500),
      end: ms(10000),
      sourceFrame: testSourceFrame,
    );
    final resumed = preset.place(timeline: clock, position: ms(2500));
    expect(resumed.at, const Duration(microseconds: 3000001));
    expect(timed(resumed).start, const Duration(microseconds: 2000001));
    expect(timed(resumed).end, ms(2800));
  });

  test('each built-in combines real media with editable layers', () async {
    final sounds = {for (final s in buildSoundPack()) s.id: s};
    final stickers = {for (final s in stickerPack) s.id: s};
    final library = create();
    await library.open(sounds);
    expect(library.presets, hasLength(34));
    expect(library.presets.map((p) => p.id).toSet(), hasLength(34));
    final timed = library.presets.where((p) => p.hasTime);
    expect(timed, hasLength(16));
    expect(
      timed.map((p) => p.layers.first.timing!.kind).toSet(),
      // Pause is available as a standalone edit and in custom presets.
      TimeKind.values.toSet()..remove(TimeKind.pause),
    );
    expect(
      library.presets.map((p) => p.name),
      containsAll([
        'Bruh',
        'Critical Hit',
        'WTF?!',
        'Mission Failed',
        'Sus',
        'Gigachad',
        'Emotional Damage',
        'Victory',
        'Directed by...',
        'Wait for it',
        'Instant Replay',
        'What just happened?',
        'To Be Continued',
      ]),
    );
    for (final preset in library.presets) {
      final layers = preset.layers;
      final placement = preset.place(
        position: Duration.zero,
        timeline: TimeMap(
          layers: const [],
          start: Duration.zero,
          end: preset.duration,
          sourceFrame: testSourceFrame,
        ),
      );
      expect(placement.layers, layers, reason: preset.name);
      expect(placement.shifted, isFalse);
      expect(preset.custom, isFalse);
      expect(layers, Caption.ordered(layers));
      expect(layers.any((l) => l.start == Duration.zero), isTrue);
      expect(layers.any((l) => l.end == preset.duration), isTrue);
      expect(layers.any((l) => l.isEffect), isTrue);
      expect(layers.any((l) => l.hasContent), isTrue);
      expect(layers.any((l) => l.isSound), isTrue, reason: preset.name);
      if (preset.hasTime) {
        expect(Caption.validTimeTrack(layers), isTrue);
        final edit = layers.singleWhere((l) => l.isTime);
        expect(edit.start, Duration.zero);
        expect(edit.end, preset.duration, reason: preset.name);
        // Insert off the origin to exercise both recording and output clocks.
        const at = Duration(seconds: 4);
        final inserted = [
          for (final l in layers)
            l.copyWith(
              start: at + l.start,
              end: at + l.end,
              groupId: 7,
              groupName: preset.name,
            ),
        ];
        final map = TimeMap(
          layers: inserted,
          start: at,
          end: at + preset.duration,
          sourceFrame: testSourceFrame,
        );
        expect(map.duration, preset.outputDuration, reason: preset.name);
        final projected = map.project(inserted);
        expect(projected, hasLength(layers.length - 1));
        for (final item in projected) {
          final source = layers.singleWhere((l) => l.id == item.id);
          expect(
            item.start,
            map.duration *
                (source.start.inMicroseconds / preset.duration.inMicroseconds),
            reason: '${preset.name} shifts ${source.text}',
          );
          if (item.isSound) {
            expect(item.end - item.start, item.soundDuration);
          }
          expect(
            item.end <= map.duration,
            isTrue,
            reason: '${preset.name} clips ${source.text}',
          );
        }
      }
      for (final (i, layer) in layers.indexed) {
        expect(layer.id, i + 1);
        expect(layer.groupId, isNull);
        expect(Caption.fromJson(layer.toJson()), layer);
        if (layer.isSticker) {
          expect(stickers[layer.stickerId]?.label, layer.text);
        }
        if (layer.isSound) {
          final sound = sounds[layer.soundId]!;
          expect(layer.text, sound.label);
          expect(layer.end - layer.start, sound.duration);
          expect(layer.validSound, isTrue);
        }
      }
    }
    expect(await index.exists(), isFalse);
  });

  test(
    'titles, zoom and punch lines land on their intended playback beats',
    () async {
      final library = create();
      await library.open({});
      final byId = {for (final p in library.presets) p.id: p};
      final credit = byId['directed-by']!;
      expect(credit.outputDuration, const Duration(milliseconds: 3100));
      expect(credit.layers.first.timing!.kind, TimeKind.freezeFrame);
      expect(
        credit.layers.any((l) => l.effect == EffectKind.blackAndWhite),
        isTrue,
      );
      expect(credit.layers.where((l) => l.isText), hasLength(2));
      final ramp = byId['wait-for-it']!.layers.first.timing!;
      expect(ramp.kind, TimeKind.speedRamp);
      expect(ramp.speedAt(0), greaterThan(1));
      expect(ramp.speedAt(1), lessThan(.5));
      for (final (name, count) in [
        ('instant-replay', 2),
        ('what-just-happened', 3),
      ]) {
        final preset = byId[name]!;
        expect(preset.layers.first.timing!.repeats, count);
        final punches = preset.layers.where(
          (l) => l.effect == EffectKind.punchZoom,
        );
        expect(punches.map((l) => l.start * count), [
          for (var i = 1; i < count; i++) preset.duration * i,
        ]);
      }
      expect(
        byId['to-be-continued']!.layers.first.timing!.kind,
        TimeKind.freezeFrame,
      );
    },
  );

  test(
    'a mixed preset keeps a title inside its own pause on another result',
    () async {
      final lib = create();
      await lib.open({});
      Duration ms(int n) => Duration(milliseconds: n);
      Caption pause(int id, int start, int hold) => Caption(
        id: id,
        text: 'Pause',
        start: ms(start),
        end: ms(start) + const Duration(microseconds: 1),
        timing: TimeEdit(kind: TimeKind.pause, hold: ms(hold)),
      );
      final selected = pause(2, 5000, 2000);
      final title = words.copyWith(
        outputTime: true,
        start: ms(9000),
        end: ms(9500),
      );
      final project = TimeMap(
        layers: [pause(1, 1000, 3000), selected, title],
        start: ms(500),
        end: ms(10000),
        sourceFrame: testSourceFrame,
      );
      await lib.save('Stop', [selected, title], timeline: project);
      final reopened = create();
      await reopened.open({});
      final saved = reopened.presets.singleWhere((p) => p.custom);
      expect(saved.duration, const Duration(microseconds: 1));
      expect(saved.outputDuration, const Duration(microseconds: 2000001));
      expect(saved.layers.last.start, ms(1000));
      final slow = Caption(
        id: 12,
        text: 'Slow Motion',
        start: ms(1000),
        end: ms(3000),
        timing: TimeEdit.defaults(TimeKind.slowMotion),
      );
      final target = TimeMap(
        layers: [slow],
        start: ms(500),
        end: ms(6500),
        sourceFrame: testSourceFrame,
      );
      final placed = saved.place(timeline: target, position: ms(8000));
      expect(placed.shifted, isFalse);
      expect(placed.omitted, isEmpty);
      expect(placed.shortened, isEmpty);
      expect(placed.layers.first.start, ms(6000));
      expect(placed.layers.last.start, ms(9000));
      expect(placed.layers.last.end, ms(9500));
      final result = TimeMap(
        layers: [slow, ...placed.layers],
        start: target.start,
        end: target.end,
        sourceFrame: testSourceFrame,
      );
      expect(result.timelineSource(placed.layers.last.start), ms(6000));
      expect(result.timelineSource(placed.layers.last.end), ms(6000));
    },
  );

  test(
    'a short selection trims mixed preset cues on the result clock',
    () async {
      final lib = create();
      await lib.open({});
      Duration ms(int n) => Duration(milliseconds: n);
      final fast = words.copyWith(
        timing: TimeEdit.defaults(TimeKind.speedUp),
        start: ms(1000),
        end: ms(3000),
      );
      final replay = words.copyWith(
        timing: TimeEdit.defaults(TimeKind.replay),
        start: ms(5000),
        end: ms(7000),
      );
      final project = TimeMap(
        layers: [fast, replay],
        start: ms(0),
        end: ms(10000),
        sourceFrame: testSourceFrame,
      );
      final preset = await lib.save('Twice', [
        replay,
        words.copyWith(outputTime: true, start: ms(6500), end: ms(7500)),
        words.copyWith(outputTime: true, start: ms(7500), end: ms(9500)),
        words.copyWith(outputTime: true, start: ms(8500), end: ms(9000)),
      ], timeline: project);
      expect(preset.duration, ms(3500));
      expect(preset.outputDuration, ms(5500));
      final placement = preset.place(
        position: ms(0),
        timeline: TimeMap(
          layers: const [],
          start: ms(0),
          end: ms(2000),
          sourceFrame: testSourceFrame,
        ),
      );
      expect(placement.shortened, [preset.layers[2]]);
      expect(placement.omitted, [preset.layers[3]]);
      expect(placement.layers[1].start, ms(2500));
      expect(placement.layers[2].end, ms(4000));
    },
  );

  test('timed recipes preserve old entries and reject overlapping or unversioned edits', () async {
    final library = create();
    await library.open({});
    final plain = await library.save('Plain', [words]);
    final timed = words.copyWith(timing: TimeEdit.defaults(TimeKind.replay));
    final saved = await library.save('Once more', [words, timed]);
    expect(saved.outputDuration, const Duration(milliseconds: 3500));
    final contents = await index.readAsString();
    final data = jsonDecode(contents);
    expect(data['version'], 2);
    final reopened = create();
    await reopened.open({});
    expect(
      reopened.presets.singleWhere((p) => p.id == saved.id).layers,
      saved.layers,
    );
    expect(
      reopened.presets.singleWhere((p) => p.id == plain.id).layers,
      plain.layers,
    );
    await expectLater(
      reopened.save('Conflict', [
        timed,
        timed.copyWith(id: 25, bypassed: true),
      ]),
      throwsFormatException,
    );
    expect(await index.readAsString(), contents);
    await index.writeAsString(jsonEncode({...data as Map, 'version': 1}));
    await expectLater(create().open({}), throwsFormatException);
    await index.writeAsString(contents);
    await reopened.delete(saved.id);
    expect(jsonDecode(await index.readAsString())['version'], 1);
  });

  test(
    'recipes with a Pause or video-timed members are refused by older versions',
    () async {
      Duration ms(int n) => Duration(milliseconds: n);
      final library = create();
      await library.open({});
      // Without a time edit both clocks place a member the same way.
      await library.save('Plain', [
        words.copyWith(outputTime: true, start: ms(500), end: ms(900)),
      ]);
      expect(jsonDecode(await index.readAsString())['version'], 1);
      // Release 1.7.0 would show a hidden title.
      final hidden = await library.save('Hidden', [
        words.copyWith(bypassed: true),
      ]);
      expect(jsonDecode(await index.readAsString())['version'], 3);
      await library.delete(hidden.id);
      expect(jsonDecode(await index.readAsString())['version'], 1);
      final pause = Caption(
        id: 2,
        text: 'Pause',
        start: ms(1000),
        end: ms(1000) + const Duration(microseconds: 1),
        timing: TimeEdit(kind: TimeKind.pause, hold: ms(2000)),
      );
      final paused = await library.save('Hold', [pause, words]);
      expect(jsonDecode(await index.readAsString())['version'], 3);
      await library.delete(paused.id);
      final replay = words.copyWith(timing: TimeEdit.defaults(TimeKind.replay));
      await library.save('Twice', [replay, words]);
      expect(jsonDecode(await index.readAsString())['version'], 2);
      final title = await library.save('Twice titled', [
        replay,
        words.copyWith(outputTime: true, start: ms(3000), end: ms(3500)),
      ]);
      final contents = await index.readAsString();
      expect(jsonDecode(contents)['version'], 3);
      final reopened = create();
      await reopened.open({});
      expect(
        reopened.presets.singleWhere((p) => p.id == title.id).layers,
        title.layers,
      );
      // A library from a newer version stays untouched.
      final newer = jsonEncode({...jsonDecode(contents) as Map, 'version': 4});
      await index.writeAsString(newer);
      await expectLater(
        create().open({}),
        throwsA(isA<NewerLibraryException>()),
      );
      expect(await index.readAsString(), newer);
    },
  );

  test(
    'preset labels and stickers stay on the canvas throughout their motion',
    () async {
      const fonts = 'packages/pam_punk_ui/assets/fonts/chakra_petch';
      await (FontLoader(Themes.fontFamily)
            ..addFont(rootBundle.load('$fonts/ChakraPetch-BoldItalic.ttf'))
            ..addFont(rootBundle.load('$fonts/ChakraPetch-Bold.ttf'))
            ..addFont(rootBundle.load('$fonts/ChakraPetch-Regular.ttf')))
          .load();
      final library = create();
      await library.open({});
      final stickers = {for (final s in stickerPack) s.id: s};
      final failures = <String>[];
      for (final size in const [
        Size(1920, 1080),
        Size(1080, 1080),
        Size(1080, 1920),
      ]) {
        final canvas = Offset.zero & size;
        for (final preset in library.presets) {
          for (final layer in preset.layers.where((l) => l.hasContent)) {
            final rect = CaptionArt.bounds(
              layer,
              size,
              source: stickers[layer.stickerId],
              includeMotion: true,
            );
            if (rect.intersect(canvas) != rect) {
              failures.add('${preset.name} $size $rect');
            }
          }
        }
      }
      expect(failures, isEmpty);
    },
  );

  test(
    'custom recipes shift all tracks together and preserve media edits',
    () async {
      final store = create();
      await store.open({});
      final effect = Caption(
        id: 8,
        text: EffectKind.fisheye.label,
        effect: EffectKind.fisheye,
        intensity: .62,
        x: .78,
        y: .3,
        start: const Duration(seconds: 3),
        end: const Duration(milliseconds: 3900),
      );
      final sticker = Caption(
        id: 24,
        text: 'My sticker',
        stickerId: 'file:${'a' * 64}',
        flipX: true,
        animateSticker: false,
        start: const Duration(milliseconds: 2770),
        end: const Duration(seconds: 3),
      );
      final sound = Caption(
        id: 29,
        text: 'My sound',
        soundId: 'file-${'b' * 64}',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 3),
        soundDuration: const Duration(seconds: 3),
        soundOffset: const Duration(milliseconds: 170),
        fadeIn: const Duration(milliseconds: 20),
        fadeOut: const Duration(milliseconds: 190),
        gain: 1.32,
        duck: .72,
        muted: true,
      );
      final layers = [effect, sound, words, sticker];
      final saving = store.save('  Take two  ', layers);
      layers.clear();
      final saved = await saving;
      expect(saved.custom, isTrue);
      expect(saved.name, 'Take two');
      expect(saved.duration, const Duration(seconds: 2));
      expect(saved.layers.map((l) => l.start.inMilliseconds), [
        1000,
        0,
        250,
        770,
      ]);
      expect(saved.layers.map((l) => l.id), [1, 2, 3, 4]);
      expect(
        saved.layers.every((l) => l.groupId == null && l.groupName == null),
        isTrue,
      );
      expect(saved.layers[1].soundOffset, sound.soundOffset);
      expect(saved.layers[1].muted, isTrue);
      expect(saved.layers[1].gain, sound.gain);
      expect(saved.layers[1].fadeIn, sound.fadeIn);
      expect(saved.layers[1].fadeOut, sound.fadeOut);
      expect(saved.layers[1].duck, sound.duck);
      expect(saved.layers.last.flipX, isTrue);
      expect(saved.layers.last.animateSticker, isFalse);
      expect(saved.layers.clear, throwsUnsupportedError);
      expect(store.presets.clear, throwsUnsupportedError);
      final restored = create();
      await restored.open({});
      final custom = restored.presets.singleWhere((p) => p.custom);
      expect(custom.id, saved.id);
      expect(custom.layers, saved.layers);
      expect(words.groupId, 7);
    },
  );

  test(
    'serializes simultaneous saves and deletes exactly one custom ID',
    () async {
      final lib = create();
      await lib.open({});
      final saved = await Future.wait([
        lib.save('Same name', [words]),
        lib.save('Same name', [words.copyWith(text: 'New')]),
      ]);
      expect(saved.first.id, isNot(saved.last.id));
      expect(
        lib.presets.where((p) => p.custom).map((p) => p.id),
        saved.reversed.map((p) => p.id),
      );
      await expectLater(lib.delete('bruh'), throwsArgumentError);
      await lib.delete(saved.first.id);
      await expectLater(lib.delete(saved.first.id), throwsArgumentError);
      final reopened = create();
      await reopened.open({});
      expect(reopened.presets.singleWhere((p) => p.custom).id, saved.last.id);
      expect(await folder.list().length, 1);
    },
  );

  test('rejects invalid entries before replacing the index', () async {
    final lib = create();
    await lib.open({});
    await lib.save('My first', [words]);
    final contents = await index.readAsString();
    for (final name in ['', '   ', 'x' * 41, 'two\nlines']) {
      await expectLater(lib.save(name, [words]), throwsFormatException);
    }
    for (final layers in <List<Caption>>[
      [],
      [words.copyWith(end: words.start)],
      [words.copyWith(x: double.nan)],
      [
        words.copyWith(
          soundId: 'boom',
          soundDuration: const Duration(seconds: 1),
        ),
      ],
    ]) {
      await expectLater(lib.save('Invalid', layers), throwsFormatException);
    }
    expect(await index.readAsString(), contents);
    expect(lib.presets.where((p) => p.custom), hasLength(1));
  });

  test(
    'a damaged or newer index cannot be overwritten by later edits',
    () async {
      final writer = create();
      await writer.open({});
      await writer.save('Working copy', [words]);
      final valid = await index.readAsString();
      final row = (jsonDecode(valid)['presets'] as List).single as Map;
      final layer = (row['layers'] as List).single as Map;
      final reader = create();
      for (final broken in [
        '{',
        '{"version":4,"presets":[]}',
        jsonEncode({
          'version': 1,
          'presets': [row, row],
        }),
        for (final bad in [
          {...row, 'id': 'bruh'},
          {...row, 'layers': []},
          {
            ...row,
            'layers': [layer, layer],
          },
          {
            ...row,
            'layers': [
              {...layer, 'startUs': 1},
            ],
          },
          {
            ...row,
            'layers': [
              {...layer, 'stickerId': '../bad'},
            ],
          },
        ])
          jsonEncode({
            'version': 1,
            'presets': [bad],
          }),
      ]) {
        await index.writeAsString(broken);
        await expectLater(reader.open({}), throwsFormatException);
        expect(reader.presets.map((p) => p.name), contains('Victory'));
        expect(reader.presets.any((p) => p.custom), isFalse);
        await expectLater(reader.save('Other', [words]), throwsStateError);
        expect(await index.readAsString(), broken);
      }
      await index.writeAsString(valid);
      await reader.open({});
      expect(reader.presets.last.name, 'Working copy');
    },
  );
}
