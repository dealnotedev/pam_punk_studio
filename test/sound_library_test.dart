import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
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
    expect(sounds, hasLength(40));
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
      expect(loaded.duration.inMilliseconds, inInclusiveRange(200, 3000));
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

  // Set this to either the staged Windows runtime or a compatible system binary.
  const ffmpeg = String.fromEnvironment('SOUND_TEST_FFMPEG');
  if (ffmpeg.isEmpty) return;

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
    await repaired.open();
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
