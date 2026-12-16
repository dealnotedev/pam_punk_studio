import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_library.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, folder;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('studio-stickers-');
    addTearDown(() => root.delete(recursive: true));
    folder = Directory.fromUri(root.uri.resolve('library/'));
  });

  StickerLibrary create({int budget = StickerLibrary.maxLoadedPixels}) {
    final library = StickerLibrary(
      directory: folder,
      builtIns: [_BuiltIn()],
      pixelBudget: budget,
    );
    addTearDown(library.dispose);
    return library;
  }

  Future<File> input(String name, List<int> bytes) =>
      File.fromUri(root.uri.resolve(name)).writeAsBytes(bytes);

  test(
    'imports are content-addressed, shared and independent of the source',
    () async {
      final lib = create();
      await lib.open();
      final data = base64Decode(_png);
      final file = await input('Sunset.PNG', data);
      final first = await lib.importFile(file);
      expect(first.id, 'file:${sha256.convert(data)}');
      expect(first.collection, StickerCollection.imported);
      expect(first.period, Duration.zero);
      expect(first.aspectRatio, 2);
      expect(first.frameAt(const Duration(minutes: 5)), 0);
      final duplicate = await lib.importFile(await input('other.png', data));
      expect(duplicate, same(first));
      expect(lib.imports, [first.id]);
      expect(lib.labelFor(first.id), 'Sunset');
      final preview = lib.thumbnailFor(first.id)!;
      expect(preview.take(4), [137, 80, 78, 71]);
      await file.delete();
      await Future.wait([
        lib.recordUse(first.id),
        lib.toggleFavorite(first.id),
        lib.recordUse('burst'),
        lib.toggleFavorite('burst'),
        lib.recordUse(first.id),
      ]);
      await lib.pendingWrite;
      final reopened = create();
      await reopened.open();
      expect(reopened.sources.keys, ['burst']);
      expect(reopened.imports, [first.id]);
      expect(reopened.favorites, ['burst', first.id]);
      expect(reopened.recent, [first.id, 'burst']);
      expect(reopened.thumbnailFor(first.id), preview);
      expect(reopened.labelFor(first.id), first.label);
      final pair = await Future.wait([
        reopened.load(first.id),
        reopened.load(first.id),
      ]);
      expect(pair.first, same(pair.last));
      expect(await _pixel(pair.first, 0), await _pixel(first, 0));
      await reopened.toggleFavorite('burst');
      expect(reopened.favorites, [first.id]);
      reopened.retain({});
      expect(reopened.sources.keys, ['burst']);
      expect(reopened.thumbnailFor(first.id), preview);
      expect(await reopened.load('burst'), same(reopened.sources['burst']));
    },
  );

  test(
    'larger files have stable content IDs across background hash checks',
    () async {
      final gif = _gif()..removeLast();
      final comment = List.filled(255, 65);
      final bytes = Uint8List.fromList([
        ...gif,
        0x21, 0xfe, // GIF comment extension.
        for (var i = 0; i < 1024; i++) ...[255, ...comment],
        0, 0x3b,
      ]);
      final source = await create().importFile(await input('large.gif', bytes));
      expect(source.id, 'file:${sha256.convert(bytes)}');
      expect((await create().load(source.id)).period, source.period);
    },
  );

  test(
    'GIF and WebP sampling follows variable delay, reverse seek and loops',
    () async {
      final lib = create();
      for (final (name, data) in [
        ('turn.gif', _gif()),
        ('turn.webp', base64Decode(_webp)),
      ]) {
        final source = await lib.importFile(await input(name, data));
        int at(int us) => source.frameAt(Duration(microseconds: us));
        expect(
          [
            at(400000),
            at(0),
            at(399999),
            at(500000),
            at(99999),
            at(100000),
            at(-5),
          ],
          [2, 0, 1, 3, 0, 1, 0],
        );
        expect(source.frameAt(source.period), 0);
        expect(at(source.period.inMicroseconds * 100 + 400000), 2);
        final red = await _pixel(source, 0);
        final blue = await _pixel(source, 100);
        expect(red[0], greaterThan(240));
        expect(blue[2], greaterThan(240));
        expect(await _pixel(source, 0), red);
      }
    },
  );

  test(
    'finite GIF and WebP files repeat for the entire sticker layer',
    () async {
      final webp = base64Decode(_webp);
      // Set the loop count in the ANIM chunk to one play.
      webp[42] = 1;
      final lib = create();
      for (final file in [
        await input('twice.gif', _gif(repeats: 1)),
        await input('once.webp', webp),
      ]) {
        final source = await lib.importFile(file);
        expect(source.frameAt(source.period), 0);
        expect(source.frameAt(source.period * 2), 0);
        expect(
          source.frameAt(
            source.period * 10 + const Duration(milliseconds: 450),
          ),
          2,
        );
      }
    },
  );

  test(
    'JPEG extensions share an asset and a missing managed copy can be repaired',
    () async {
      final bytes = base64Decode(_jpg);
      final lib = create();
      final first = await lib.importFile(await input('Camera.jpeg', bytes));
      final other = await input('Copy.JPG', bytes);
      expect((await lib.importFile(other)).id, first.id);
      final asset = File.fromUri(
        folder.uri.resolve('${first.id.substring(5)}.asset'),
      );
      expect(await asset.readAsBytes(), bytes);
      await asset.writeAsBytes([0]);
      final fresh = create();
      await expectLater(
        fresh.load(first.id),
        throwsA(StickerImportFailure.invalidData),
      );
      await asset.delete();
      await expectLater(
        fresh.load(first.id),
        throwsA(StickerImportFailure.missing),
      );
      expect((await fresh.importFile(other)).id, first.id);
      expect(await asset.readAsBytes(), bytes);
    },
  );

  test(
    'bad data, wrong types and large decodes leave the library unchanged',
    () async {
      final lib = create();
      await expectLater(
        lib.load('file:../another'),
        throwsA(StickerImportFailure.missing),
      );
      for (final (name, data, failure) in [
        ('wrong.gif', base64Decode(_png), StickerImportFailure.unsupported),
        ('bad.jpg', [1, 2, 3], StickerImportFailure.unsupported),
        (
          'broken.png',
          base64Decode(_png).take(9).toList(),
          StickerImportFailure.invalidData,
        ),
        ('large.gif', _gif(width: 8193), StickerImportFailure.imageTooLarge),
        (
          'tooMany.gif',
          _gif(frames: 181),
          StickerImportFailure.animationTooLarge,
        ),
        (
          'tooBig.gif',
          _gif(width: 2048, height: 2048, frames: 12),
          StickerImportFailure.animationTooLarge,
        ),
      ]) {
        final file = await input(name, data);
        await expectLater(lib.importFile(file), throwsA(failure), reason: name);
        expect(lib.imports, isEmpty);
      }
      final tooLarge = await input('huge.jpg', []);
      final sink = await tooLarge.open(mode: FileMode.write);
      await sink.truncate(StickerLibrary.maxFileBytes + 1);
      await sink.close();
      await expectLater(
        lib.importFile(tooLarge),
        throwsA(StickerImportFailure.fileTooLarge),
      );
      expect(await folder.exists(), isFalse);
      expect(lib.sources.keys, ['burst']);
    },
  );

  test(
    'removing an import drops all picker entries but keeps layer artwork',
    () async {
      final library = create();
      final original = await input('star.png', base64Decode(_png));
      final sticker = await library.importFile(original);
      await library.recordUse(sticker.id);
      await library.toggleFavorite(sticker.id);
      await library.removeImport(sticker.id);
      expect(library.sources[sticker.id], same(sticker));
      final next = create();
      await next.open();
      expect(next.imports, isEmpty);
      expect(next.recent, isEmpty);
      expect(next.favorites, isEmpty);
      expect((await next.load(sticker.id)).aspectRatio, 2);
      expect(await original.readAsBytes(), base64Decode(_png));
      await expectLater(next.removeImport('burst'), throwsArgumentError);
      await next.importFile(original);
      expect(next.imports, [sticker.id]);
    },
  );

  test('an unknown catalog version is preserved on a failed import', () async {
    await folder.create();
    final index = File.fromUri(folder.uri.resolve('library.json'));
    const newer = '{"version":3}';
    await index.writeAsString(newer);
    final lib = create();
    await expectLater(lib.open(), throwsFormatException);
    final file = await input('ok.png', base64Decode(_png));
    await expectLater(lib.importFile(file), throwsFormatException);
    expect(await index.readAsString(), newer);
    await index.writeAsString(
      '{"version":1,"imports":{},"favorites":["burst"],"recent":[]}',
    );
    await lib.open();
    expect(lib.favorites, ['burst']);
  });

  test(
    'recordings still load by verified hash if the library index is lost',
    () async {
      final file = await input('ok.png', base64Decode(_png));
      final id = (await create().importFile(file)).id;
      final index = File.fromUri(folder.uri.resolve('library.json'));
      await index.delete();
      final missing = create();
      expect((await missing.load(id)).id, id);
      await index.writeAsString('{broken');
      final damaged = create();
      await expectLater(damaged.open(), throwsFormatException);
      expect((await damaged.load(id)).id, id);
      expect(await damaged.load('burst'), same(damaged.sources['burst']));
      await expectLater(damaged.toggleFavorite(id), throwsFormatException);
      expect(await index.readAsString(), '{broken');
    },
  );

  test(
    'a recording switch releases pending imports but keeps requested assets',
    () async {
      final lib = create();
      final first = await input('first.png', base64Decode(_png));
      final second = await input('second.jpg', base64Decode(_jpg));
      final keep = await lib.importFile(first);
      final pending = lib.importFile(second);
      lib.retain({keep.id});
      final discarded = await pending;
      await lib.pendingWrite;
      expect(lib.sources.keys, ['burst', keep.id]);
      expect(lib.thumbnailFor(discarded.id), isNotNull);
      expect(lib.imports, [keep.id, discarded.id]);
    },
  );

  test(
    'a queued switch can reuse the same file within a one-image budget',
    () async {
      final lib = create(budget: 32);
      final source = await lib.importFile(
        await input('first.png', base64Decode(_png)),
      );
      final saving = lib.recordUse(source.id);
      lib.retain({});
      final reloaded = await lib.load(source.id);
      await saving;
      expect(lib.sources[source.id], same(reloaded));
      expect((await _pixel(reloaded, 0)).first, greaterThan(240));
    },
  );

  test(
    'concurrent decodes cannot exceed the total resident pixel budget',
    () async {
      final lib = create(budget: 63);
      final first = await input('first.png', base64Decode(_png));
      final second = await input('second.jpg', base64Decode(_jpg));
      final a = lib.importFile(first);
      final b = lib.importFile(second);
      await expectLater(b, throwsA(StickerImportFailure.memoryLimit));
      final source = await a;
      expect(lib.imports, [source.id]);
      expect(await lib.importFile(first), same(source));
    },
  );

  test(
    'camera stills fit the decode budget and produce bounded thumbnails',
    () async {
      final recorder = PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff55aa88), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(4608, 72);
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      final file = await input('wide.png', Uint8List.sublistView(bytes!));
      final lib = create(budget: 4096 * 64);
      final source = await lib.importFile(file);
      expect(source.aspectRatio, 64);
      final preview = ByteData.sublistView(lib.thumbnailFor(source.id)!);
      expect(preview.getUint32(16), 96);
      expect(preview.getUint32(20), 2);
    },
  );

  test(
    'duplicate and unavailable shelf entries never produce duplicate tile keys',
    () async {
      await folder.create();
      final index = File.fromUri(folder.uri.resolve('library.json'));
      await index.writeAsString(
        jsonEncode({
          'version': 1,
          'imports': {},
          'favorites': ['burst', 'burst', 'missing'],
          'recent': ['missing', 'burst', 'burst'],
        }),
      );
      final lib = create();
      await lib.open();
      expect(lib.favorites, ['burst']);
      expect(lib.recent, ['burst']);
    },
  );
}

Future<List<int>> _pixel(StickerSource source, int ms) async {
  final recorder = PictureRecorder();
  source.paint(Canvas(recorder), const Size(2, 2), Duration(milliseconds: ms));
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  try {
    final bytes = (await image.toByteData())!;
    return Uint8List.sublistView(bytes, 0, 4);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

class _BuiltIn implements StickerSource {
  @override
  final collection = StickerCollection.studio;
  @override
  final id = 'burst';
  @override
  final label = 'Burst';
  @override
  final aspectRatio = 1.0;
  @override
  final period = Duration.zero;
  @override
  int frameAt(Duration elapsed) => 0;
  @override
  void paint(Canvas canvas, Size size, Duration elapsed) {}
}

// Minimal GIF with one pixel per frame, four colors and 100/300/100/200 ms delays.
List<int> _gif({
  int width = 1,
  int height = 1,
  int frames = 4,
  int repeats = 0,
}) => [
  ...'GIF89a'.codeUnits,
  width & 255,
  width >> 8,
  height & 255,
  height >> 8,
  ...const [0x81, 0, 0],
  ...const [255, 0, 0, 0, 0, 255, 0, 128, 0, 255, 255, 255],
  ...const [0x21, 0xff, 11],
  ...'NETSCAPE2.0'.codeUnits,
  ...[3, 1, repeats, 0, 0],
  for (var i = 0; i < frames; i++) ...[
    ...const [0x21, 0xf9, 4, 0],
    const [10, 30, 10, 20][i % 4],
    ...const [0, 0, 0],
    ...const [0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0],
    ...[2, 2, 0x44 | ((i % 4) << 3), 1, 0],
  ],
  0x3b,
];

// Synthetic 8 x 4 solid-color fixtures. The WebP sequence has uneven delays.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAECAIAAAA8r+mnAAAACXBIWXMAAAABAAAAAQBPJcTWAAAAEklEQVR4nGP4y8CAFWEXJUsCAE2eH6EtU7PFAAAAAElFTkSuQmCC';
const _jpg =
    '/9j/4AAQSkZJRgABAgAAAQABAAD//gAPTGF2YzYxLjMuMTAwAP/bAEMACAQEBAQEBQUFBQUFBgYGBgYGBgYGBgYGBgcHBwgICAcHBwYGBwcICAgICQkJCAgICAkJCgoKDAwLCw4ODhERFP/EAEwAAQEAAAAAAAAAAAAAAAAAAAAGAQEBAAAAAAAAAAAAAAAAAAAGBxABAAAAAAAAAAAAAAAAAAAAABEBAAAAAAAAAAAAAAAAAAAAAP/AABEIAAQACAMBIgACEQADEQD/2gAMAwEAAhEDEQA/AIsAUX9//9k=';
const _webp =
    'UklGRuYAAABXRUJQVlA4WAoAAAACAAAABwAAAwAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAAcAAAMAAGQAAAJWUDhMDwAAAC8HwAAABxD9j/4HIqL/AQBBTk1GKAAAAAAAAAAAAAcAAAMAACwBAABWUDhMDwAAAC8HwAAABxDR//4HIqL/AQBBTk1GKAAAAAAAAAAAAAcAAAMAAGQAAABWUDhMDwAAAC8HwAAAB1DAiP4HIqL/AQBBTk1GKgAAAAAAAAAAAAcAAAMAAKYAAABWUDhMEQAAAC8HwAAAB9D//ve//4GI6H8AAA==';
