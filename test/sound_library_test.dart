import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/library_failure.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_library.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_pack.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';

void main() {
  late Directory root, cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('studio-sounds-');
    cache = Directory.fromUri(root.uri.resolve('library/'));
  });
  tearDown(() async => root.delete(recursive: true));
  File file(String name) => File.fromUri(root.uri.resolve(name));

  test(
    'waveform bins capture both channels, including full negative scale',
    () {
      final sound = SoundSource(
        id: 'test',
        label: 'Test',
        category: 'Test',
        samples: Int16List.fromList([0, -32768, 16384, 0, 0, 0]),
      );
      expect(sound.peaks, [1, .5, 0]);
      expect(() => sound.samples[0] = 7, throwsUnsupportedError);
      expect(
        () => SoundSource(
          id: 'bad',
          label: 'Bad',
          category: 'Test',
          samples: Int16List(3),
        ),
        throwsArgumentError,
      );
    },
  );

  test('all original cues are repeatable, distinct, stereo and click-free at the boundaries', () async {
    final library = SoundLibrary(directory: cache, ffmpeg: 'unused');
    await Future.wait([library.open(), library.open()]);
    final sounds = library.sources;
    expect(sounds, hasLength(43));
    expect(sounds.values.map((s) => s.category).toSet(), {
      'Impacts',
      'Moves',
      'Game',
      'Comedy',
      'Reactions',
      'Voices',
    });
    final hashes = <Digest>{};
    for (final cue in buildSoundPack()) {
      final loaded = sounds[cue.id]!;
      expect(cue.id, matches(RegExp(r'^[a-z]+$')));
      expect(loaded.imported, isFalse);
      expect(loaded.duration.inMilliseconds, inInclusiveRange(200, 3700));
      expect(loaded.samples.length, loaded.duration.inMilliseconds * 96);
      expect(loaded.peaks, hasLength(128));
      expect(loaded.peaks, contains(1));
      final digest = sha256.convert(Uint8List.sublistView(cue.samples));
      expect(
        digest,
        sha256.convert(Uint8List.sublistView(loaded.samples)),
        reason: cue.id,
      );
      expect(hashes.add(digest), isTrue, reason: cue.id);
      final samples = loaded.samples;
      expect(samples.take(2), [0, 0]);
      expect(samples.skip(samples.length - 2), [0, 0]);
      var peak = 0;
      var energy = 0.0;
      var stereo = false;
      for (var i = 0; i < samples.length; i++) {
        final value = samples[i];
        peak = math.max(peak, value.abs());
        energy += value * value;
        if (i.isOdd && value != samples[i - 1]) stereo = true;
      }
      expect(peak, inInclusiveRange(6000, 26801), reason: cue.id);
      expect(
        math.sqrt(energy / samples.length),
        greaterThan(500),
        reason: cue.id,
      );
      expect(stereo, isTrue, reason: cue.id);
    }
    expect(await cache.exists(), isFalse);
  });

  test('the pipe keeps bouncing while the short comedy burst trails off', () {
    final sounds = {for (final cue in buildSoundPack()) cue.id: cue};
    final pipe = sounds['metalpipe']!;
    final fart = sounds['fartreverb']!;
    expect((pipe.category, pipe.label), ('Impacts', 'Metal pipe falling'));
    expect((fart.category, fart.label), ('Comedy', 'Fart reverb'));

    // Compare normalized peaks in the same time windows for both cues.
    double peak(SoundSource cue, int fromMs, int toMs) {
      int bin(int ms) => ms * cue.peaks.length ~/ cue.duration.inMilliseconds;
      return cue.peaks.getRange(bin(fromMs), bin(toMs)).reduce(math.max);
    }

    expect(peak(pipe, 700, 1000), greaterThan(.5));
    expect(peak(pipe, 1600, 1800), greaterThan(peak(pipe, 1520, 1590)));
    expect(peak(pipe, 1600, 2000), inInclusiveRange(.1, .5));
    expect(peak(pipe, 2800, 3100), inInclusiveRange(.01, .07));
    expect(peak(pipe, 3300, 3600), lessThan(.01));
    expect(peak(fart, 0, 300), 1);
    expect(peak(fart, 700, 1000), inInclusiveRange(.05, .3));
    expect(peak(fart, 1600, 2000), inInclusiveRange(.001, .05));
    expect(peak(fart, 2500, 2800), inInclusiveRange(.0001, .005));

    // The dry burst is centered. The echo spreads out as it decays.
    double stereoWidth(int fromMs, int toMs) {
      const stride = SoundSource.sampleRate ~/ 1000 * SoundSource.channels;
      var mid = 0.0, side = 0.0;
      for (var i = fromMs * stride; i < toMs * stride; i += 2) {
        final left = fart.samples[i], right = fart.samples[i + 1];
        mid += (left + right) * (left + right);
        side += (left - right) * (left - right);
      }
      return math.sqrt(side / mid);
    }

    expect(stereoWidth(0, 120), lessThan(.12));
    expect(stereoWidth(500, 900), greaterThan(.5));
  });

  test('rejects mislabeled, unsupported and oversized files before invoking the decoder', () async {
    final library = SoundLibrary(directory: cache, ffmpeg: 'unused');
    final unsupported = await file('wrong.mp3').writeAsBytes(_wav(100));
    await expectLater(
      library.importFile(unsupported),
      throwsA(SoundImportFailure.format),
    );
    await expectLater(
      library.importFile(file('wrong.ogg')),
      throwsA(SoundImportFailure.format),
    );
    final huge = file('huge.wav');
    final handle = await huge.open(mode: FileMode.write);
    await handle.truncate(SoundLibrary.maxFileBytes + 1);
    await handle.close();
    await expectLater(
      library.importFile(huge),
      throwsA(SoundImportFailure.size),
    );
    expect(await cache.exists(), isFalse);
  });

  test(
    'a blocked import folder keeps built-ins playable and can be retried',
    () async {
      final blocker = await file('library').writeAsString('locked');
      final library = SoundLibrary(
        directory: Directory(blocker.path),
        ffmpeg: 'unused',
      );
      await expectLater(library.open(), throwsA(isA<FileSystemException>()));
      expect(library.sources['bass'], isNotNull);
      expect(await blocker.readAsString(), 'locked');
      await blocker.delete();
      await library.open();
      expect(library.sources['bass'], isNotNull);
    },
  );

  test(
    'a partially newer catalog keeps supported sounds usable through retry',
    () async {
      await cache.create();
      final valid = 'file-${"b" * 64}';
      final newer = 'file-${"a" * 64}';
      final future = await file('library/$newer.sfx')
          .writeAsBytes(_cachedSound(newer, version: 2));
      await file('library/$valid.sfx').writeAsBytes(_cachedSound(valid));
      final library = SoundLibrary(directory: cache, ffmpeg: 'unused');
      await expectLater(library.open(), throwsA(isA<NewerLibraryException>()));
      expect(library.sources, contains('bass'));
      expect(library.sources, contains(valid));
      expect(library.sources, isNot(contains(newer)));
      await library.removeImport(valid);
      expect(await future.readAsBytes(), _cachedSound(newer, version: 2));
      await future.writeAsBytes(_cachedSound(newer));
      await library.open();
      expect(library.sources, contains(newer));
      expect(library.sources, isNot(contains(valid)));
      expect(library.playable, contains(valid));
    },
  );

  test(
    'an archived sound from a newer editor does not block other references',
    () async {
      await Directory.fromUri(cache.uri.resolve('archive/'))
          .create(recursive: true);
      final valid = 'file-${"b" * 64}';
      final newer = 'file-${"a" * 64}';
      final future = await file('library/archive/$newer.sfx')
          .writeAsBytes(_cachedSound(newer, version: 2));
      await file('library/archive/$valid.sfx')
          .writeAsBytes(_cachedSound(valid));
      final library = SoundLibrary(directory: cache, ffmpeg: 'unused');
      await expectLater(
        library.restore({newer, valid}),
        throwsA(isA<NewerLibraryException>()),
      );
      expect(library.playable, contains(valid));
      expect(library.playable, isNot(contains(newer)));
      expect(library.sources, isNot(contains(valid)));
      await future.writeAsBytes(_cachedSound(newer));
      await library.restore({newer, valid});
      expect(library.playable, contains(newer));
      expect(library.sources, isNot(contains(newer)));
    },
  );

  test(
    'an old archive read cannot pin removed references after switching clips',
    () async {
      await Directory.fromUri(cache.uri.resolve('archive/'))
          .create(recursive: true);
      final keep = 'file-${"a" * 64}';
      final drop = 'file-${"b" * 64}';
      for (final id in [keep, drop]) {
        await file('library/archive/$id.sfx').writeAsBytes(_cachedSound(id));
      }
      final library = SoundLibrary(directory: cache, ffmpeg: 'unused');
      final restoring = library.restore({keep, drop});
      library.retainArchived({keep});
      await restoring;
      expect(library.playable, contains(keep));
      expect(library.playable, isNot(contains(drop)));
      await library.restore({drop});
      expect(library.playable, contains(drop));
      expect(library.sources, isNot(contains(drop)));
    },
  );

  test(
    'removing a damaged import keeps the last playable archived copy',
    () async {
      await Directory.fromUri(cache.uri.resolve('archive/'))
          .create(recursive: true);
      final id = 'file-${"d" * 64}';
      final archive = await file('library/archive/$id.sfx')
          .writeAsBytes(_cachedSound(id));
      final active = await file('library/$id.sfx')
          .writeAsBytes(_cachedSound(id));
      final library = SoundLibrary(directory: cache, ffmpeg: 'unused');
      await library.open();
      final damaged = _cachedSound(id);
      damaged.last ^= 1;
      await active.writeAsBytes(damaged);
      await expectLater(library.removeImport(id), throwsFormatException);
      expect(await archive.readAsBytes(), _cachedSound(id));
      expect(await active.readAsBytes(), damaged);
      expect(library.sources, contains(id));
    },
  );

  // Set this to either the staged Windows runtime or a compatible system binary.
  const ffmpeg = String.fromEnvironment('SOUND_TEST_FFMPEG');
  if (ffmpeg.isEmpty) return;

  test(
    'reimport and removal preserve a newer archive of the same sound',
    () async {
      final library = SoundLibrary(directory: cache, ffmpeg: ffmpeg);
      final original = await file('bell.wav').writeAsBytes(_wav(100));
      final id = (await library.importFile(original)).id;
      await library.removeImport(id);
      final archive = file('library/archive/$id.sfx');
      // Newer formats need not have our frame alignment.
      final futureBytes = [..._cachedSound(id, version: 2), 7];
      await archive.writeAsBytes(futureBytes);
      await library.importFile(original);
      final active = file('library/$id.sfx');
      final copy = await active.readAsBytes();
      await expectLater(
        library.removeImport(id),
        throwsA(isA<NewerLibraryException>()),
      );
      expect(await archive.readAsBytes(), futureBytes);
      expect(await active.readAsBytes(), copy);
      expect(library.sources, contains(id));
      await active.writeAsBytes(futureBytes);
      await expectLater(
        library.importFile(original),
        throwsA(isA<NewerLibraryException>()),
      );
      expect(await active.readAsBytes(), futureBytes);
    },
  );

  for (final files in [SoundLibrary.maxImports, 20]) {
    test(
      'the real ${files == 20 ? "five minute" : "128 file"} limit can be reclaimed after restart',
      () async {
        SoundLibrary library() =>
            SoundLibrary(directory: cache, ffmpeg: ffmpeg);
        final sounds = library();
        final original = file('source.wav');
        final bytes = _wav(files == 20 ? 15000 : 30);
        for (var i = 0; i < files; i++) {
          bytes[44] = i;
          await sounds.importFile(await original.writeAsBytes(bytes));
        }
        final imports = sounds.sources.values.where((s) => s.imported).toList();
        expect(imports, hasLength(files));
        final extra = await file('extra.wav').writeAsBytes(_wav(10));
        await expectLater(
          sounds.importFile(extra),
          throwsA(SoundImportFailure.capacity),
        );
        await sounds.removeImport(imports.last.id);
        final next = library();
        final replacement = await next.importFile(extra);
        expect(next.sources, contains(replacement.id));
        expect(next.sources, isNot(contains(imports.last.id)));
        expect(await original.readAsBytes(), bytes);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test('removal frees duration quota without breaking saved edits or deleting the source', () async {
    SoundLibrary openLibrary() => SoundLibrary(
      directory: cache,
      ffmpeg: ffmpeg,
      durationBudget: const Duration(milliseconds: 250),
    );
    final library = openLibrary();
    final bytes = _wav(200);
    final original = await file('first.wav').writeAsBytes(bytes);
    final first = await library.importFile(original);
    final second = await file('second.wav').writeAsBytes(_wav(201));
    await expectLater(
      library.importFile(second),
      throwsA(SoundImportFailure.capacity),
    );
    await library.removeImport(first.id);
    expect(library.sources, isNot(contains(first.id)));
    expect(await original.readAsBytes(), bytes);
    final reopened = openLibrary();
    final next = await reopened.importFile(second);
    expect(reopened.sources[next.id], isNotNull);
    await reopened.restore({first.id});
    expect(reopened.playable[first.id]!.samples, orderedEquals(first.samples));
    expect(reopened.sources, isNot(contains(first.id)));
    await expectLater(reopened.removeImport('bass'), throwsArgumentError);
    await expectLater(reopened.removeImport('../demo'), throwsArgumentError);
    await reopened.removeImport(next.id);
    expect((await reopened.importFile(original)).id, first.id);
    expect(reopened.sources, contains(first.id));
  });

  test('imports mono WAV at 24 kHz, reopens without the original and repairs by digest', () async {
    final library = SoundLibrary(directory: cache, ffmpeg: ffmpeg);
    final bytes = _wav(200);
    final original = await file('Magic bell.WAV').writeAsBytes(bytes);
    final source = await library.importFile(original);
    expect(source.imported, isTrue);
    expect(source.label, 'Magic bell');
    expect(source.duration, const Duration(milliseconds: 200));
    expect(source.id, 'file-${sha256.convert(bytes)}');
    expect(source.samples, hasLength(9600 * 2));
    await original.delete();
    final restored = SoundLibrary(directory: cache, ffmpeg: 'unused');
    await restored.open();
    expect(restored.sources[source.id]!.samples, orderedEquals(source.samples));
    final encoded = cache.listSync().single as File;
    final broken = await encoded.readAsBytes();
    broken.last ^= 1;
    await encoded.writeAsBytes(broken);
    final repaired = SoundLibrary(directory: cache, ffmpeg: ffmpeg);
    await expectLater(repaired.open(), throwsFormatException);
    expect(repaired.sources, isNot(contains(source.id)));
    final renamed = await file('Renamed.wav').writeAsBytes(bytes);
    expect((await repaired.importFile(renamed)).id, source.id);
    expect(cache.listSync(), hasLength(1));
  });

  test(
    'duration and concurrent import limits leave no partial entries',
    () async {
      final library = SoundLibrary(
        directory: cache,
        ffmpeg: ffmpeg,
        durationBudget: const Duration(milliseconds: 250),
      );
      final tooLong = await file('long.wav').writeAsBytes(_wav(15050));
      await expectLater(
        library.importFile(tooLong),
        throwsA(SoundImportFailure.duration),
      );
      final first = await file('first.wav').writeAsBytes(_wav(200));
      final second = await file('second.wav').writeAsBytes(_wav(201));
      final pending = library.importFile(first);
      await expectLater(
        library.importFile(second),
        throwsA(SoundImportFailure.capacity),
      );
      expect((await library.importFile(first)).id, (await pending).id);
      expect(cache.listSync(), hasLength(1));
      expect(library.sources.values.where((s) => s.imported), hasLength(1));
    },
  );

  // The app's runtime decodes MP3 but deliberately omits the encoder.
  const generator = String.fromEnvironment('SOUND_TEST_GENERATOR');
  if (generator.isEmpty) return;
  test('imports a real MP3 into the same stereo format', () async {
    final input = await file('tone.wav').writeAsBytes(_wav(330));
    final output = file('tone.mp3');
    final created = await Process.run(generator, [
      '-loglevel',
      'error',
      '-i',
      input.path,
      '-c:a',
      'libmp3lame',
      output.path,
    ]);
    expect(created.exitCode, 0, reason: created.stderr.toString());
    final library = SoundLibrary(directory: cache, ffmpeg: ffmpeg);
    final imported = await library.importFile(output);
    expect(imported.duration.inMilliseconds, closeTo(330, 1));
    expect(imported.peaks, contains(1));
  });
}

Uint8List _cachedSound(String id, {int version = 1}) {
  final pcm = Uint8List.fromList([1, 0, 1, 0]);
  final header = utf8.encode(
    jsonEncode({
      'version': version,
      'id': id,
      'label': 'Imported',
      'checksum': sha256.convert(pcm).toString(),
    }),
  );
  final offset = (header.length + 7) & ~3;
  final bytes = Uint8List(offset + pcm.length);
  ByteData.sublistView(bytes).setUint32(0, header.length);
  bytes.setRange(4, 4 + header.length, header);
  bytes.setAll(offset, pcm);
  return bytes;
}

/// A 24 kHz, single-channel PCM fixture independent of the decoding tool.
Uint8List _wav(int milliseconds) {
  const rate = 24000;
  final count = milliseconds * rate ~/ 1000;
  final bytes = ByteData(44 + count * 2);
  void tag(int offset, String label) =>
      bytes.buffer.asUint8List().setRange(offset, offset + 4, label.codeUnits);
  tag(0, 'RIFF');
  bytes.setUint32(4, 36 + count * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  bytes
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  bytes.setUint32(40, count * 2, Endian.little);
  for (var i = 0; i < count; i++) {
    bytes.setInt16(
      44 + i * 2,
      (16000 * math.sin(i * math.pi * 880 / rate)).round(),
      Endian.little,
    );
  }
  return bytes.buffer.asUint8List();
}
