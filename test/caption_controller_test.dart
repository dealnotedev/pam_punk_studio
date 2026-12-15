import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  late Directory folder;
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
    store = CaptionStore(
      directory: Directory.fromUri(folder.uri.resolve('text/')),
    );
    first = await video('A%20clip.mp4');
    second = await video('other.mp4');
  });

  void insert(CaptionController c) => c.add(
    start: const Duration(microseconds: 1256789),
    end: const Duration(seconds: 7),
    text: 'My caption',
  );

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
      final file = (await store.directory!.list().single) as File;
      Future<int> version() async =>
          jsonDecode(await file.readAsString())['version'];
      expect(await version(), 3);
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
      expect(await version(), 2);
      c.select(heart.id);
      c.remove();
      await c.flush();
      expect(await version(), 1);
      expect(errors, isEmpty);
    },
  );

  test(
    'mixed layers keep their order, flips and source through undo and reopen',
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
      expect(await store.directory!.list().toList(), isEmpty);
      expect(await File(first.path).readAsBytes(), [1, 2, 3]);
      expect(errors, isEmpty);
    },
  );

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

  test(
    'a newer project or damaged layer never gets replaced by an empty one',
    () async {
      final c = controller();
      await c.open(first);
      insert(c);
      final layer = c.selected!.toJson();
      final effect = c.selected!.copyWith(effect: EffectKind.shake).toJson();
      await c.open(null);
      final file = await store.directory!
          .list()
          .where((e) => e is File)
          .cast<File>()
          .single;
      for (final data in [
        {'version': 4, 'layers': []},
        {
          'version': 2,
          'layers': [effect],
        },
        {
          'version': 3,
          'layers': [
            {...effect, 'intensity': -1},
          ],
        },
        {
          'version': 1,
          'layers': [layer, layer],
        },
        {
          'version': 1,
          'layers': [
            {...layer, 'endUs': 999999999},
          ],
        },
      ]) {
        final json = jsonEncode(data);
        await file.writeAsString(json);
        await c.open(first);
        expect(c.ready, isFalse);
        expect(c.loading, isFalse);
        insert(c);
        await c.flush();
        expect(await file.readAsString(), json);
      }
      expect(errors, hasLength(5));
      expect(errors, everyElement(isA<CaptionReadFailure>()));
    },
  );

  test(
    'a slow read cannot replace another clip, and write failures retry',
    () async {
      final delayed = _DelayedStore(store.directory!);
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

  test('an in-flight save and a later edit finish in source order', () async {
    final delayed = _DelayedWriteStore(store.directory!);
    final c = controller(delayed);
    await c.open(first);
    insert(c);
    final writing = c.flush();
    await delayed.entered.future;
    c.update(c.selected!.copyWith(text: 'Later edit'));
    final opening = c.open(second);
    expect(c.loading, isTrue);
    expect(c.layers, isEmpty);
    delayed.resume.complete();
    await Future.wait([writing, opening]);
    await c.open(first);
    expect(c.layers.single.text, 'Later edit');
    expect(await store.directory!.list().toList(), hasLength(1));
    expect(errors, isEmpty);
  });
}

class _DelayedWriteStore extends CaptionStore {
  _DelayedWriteStore(Directory folder) : super(directory: folder);

  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<void> write(ClipFileKey key, List<Caption> layers) async {
    if (!entered.isCompleted) {
      entered.complete();
      await resume.future;
    }
    return super.write(key, layers);
  }
}

class _DelayedStore extends CaptionStore {
  _DelayedStore(Directory folder) : super(directory: folder);

  bool writable = false;
  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<List<Caption>> read(ClipFileKey key) async {
    if (!entered.isCompleted) {
      entered.complete();
      await resume.future;
    }
    return super.read(key);
  }

  @override
  Future<void> write(ClipFileKey key, List<Caption> layers) {
    if (!writable) throw const FileSystemException('Store unavailable');
    return super.write(key, layers);
  }
}
