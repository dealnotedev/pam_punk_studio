import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_library.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_pack.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_art.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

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

  test('each built-in combines real media with editable layers', () async {
    final sounds = {for (final s in buildSoundPack()) s.id: s};
    final stickers = {for (final s in stickerPack) s.id: s};
    final library = create();
    await library.open(sounds);
    expect(library.presets, hasLength(18));
    expect(library.presets.map((p) => p.id).toSet(), hasLength(18));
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
      ]),
    );
    for (final preset in library.presets) {
      final layers = preset.layers;
      expect(preset.custom, isFalse);
      expect(layers, Caption.ordered(layers));
      expect(layers.any((l) => l.start == Duration.zero), isTrue);
      expect(layers.any((l) => l.end == preset.duration), isTrue);
      expect(layers.any((l) => l.isEffect), isTrue);
      expect(layers.any((l) => l.hasContent), isTrue);
      expect(layers.any((l) => l.isSound), isTrue, reason: preset.name);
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
        '{"version":2,"presets":[]}',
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
