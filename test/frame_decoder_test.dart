import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/time/time_preview.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

// Use the full FFmpeg only to author the fixture. Read it through the same
// native library, isolate and cache used by the Windows editor.
const _generator = String.fromEnvironment(
  'SOUND_TEST_GENERATOR',
  defaultValue: 'ffmpeg',
);
const _ffmpeg = String.fromEnvironment(
  'SOUND_TEST_FFMPEG',
  defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
);
const _count = 240;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group(
    'Live Windows frame decoder',
    _cases,
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('PAM_TEST_TIME_EXPORT'),
  );
}

Future<void> _generate(List<String> arguments) async {
  final result = await Process.run(_generator, ['-v', 'error', ...arguments]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

void _cases() {
  late Directory work;
  late VideoInfo source;
  final engine = VideoEngine.withTools(
    ffmpeg: File(_ffmpeg).absolute.path,
    ffprobe: File(_ffmpeg).absolute.parent.uri
        .resolve('ffprobe.exe')
        .toFilePath(),
    hardware: HardwareSupport.none,
  );
  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('live decoder ');
    final file = '${work.path}/café bars.mp4';
    // Each frame encodes its presentation index in eight grayscale stripes.
    // A red corner distinguishes BGRA from RGBA and all four orientations.
    // Forced B frames and a positive timestamp offset exercise both delayed
    // decoder output and conversion back to the editor's zero-based clock.
    await _generate([
      '-f',
      'lavfi',
      '-i',
      'nullsrc=size=160x96:rate=30,'
          "geq=lum='24+190*mod(floor(N/pow(2,floor(X/20))),2)':cb=128:cr=128,"
          'drawbox=x=0:y=0:w=16:h=16:c=red:t=fill',
      '-frames:v',
      '$_count',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-g',
      '30',
      '-bf',
      '3',
      '-x264-params',
      'b-adapt=0:scenecut=0',
      '-output_ts_offset',
      '2',
      file,
    ]);
    source = await engine.probe(file);
    expect(source.averageFrameRate, 30);
  });
  tearDownAll(() => work.delete(recursive: true));

  FrameDecoder open(VideoInfo video) {
    final decoder = FrameDecoder(video: video, ffmpeg: _ffmpeg);
    addTearDown(decoder.close);
    return decoder;
  }

  test(
    'warm-up, seeks, replay and skipped frames retain presentation order',
    () async {
      final decoder = open(source);
      expect(decoder.format.width, 160);
      expect(decoder.format.height, 96);
      decoder.warm(const Duration(seconds: 2));
      for (final i in [60, 61, 62, 148, 156, 164, 9, 10, 9, 10, 10, 239, 0]) {
        await _verifyFrame(decoder, i);
      }
      decoder.warm(const Duration(seconds: 6));
      decoder.warm(Duration.zero);
      for (var i = 0; i < _count; i++) {
        await _verifyFrame(decoder, i);
      }
    },
  );

  test(
    'reverse crosses the cache limit and drains the last B frames',
    () async {
      final decoder = open(source);
      expect(decoder.format.capacity, lessThan(_count));
      for (var i = _count - 1; i >= 0; i--) {
        await _verifyFrame(decoder, i, reverse: true);
      }
      await _verifyFrame(decoder, 239);
      await _verifyFrame(decoder, 238, reverse: true);
    },
  );

  test('live preview coalesces scrubbing, reuses the source and releases displayed pixels', () async {
    var errors = 0;
    final preview = TimePreview(
      onChanged: () {},
      onError: () => errors++,
      onAudioError: () => errors++,
    );
    addTearDown(preview.dispose);
    const start = Duration(seconds: 1);
    const end = Duration(seconds: 3);
    void show(TimeKind kind, {bool adjust = false}) {
      final layers = [
        Caption(
          id: 1,
          text: 'Timing',
          start: start,
          end: end,
          timing: TimeEdit.defaults(kind),
        ),
        const Caption(id: 2, text: 'Title', start: start, end: end),
      ];
      preview.show(
        video: source,
        ffmpeg: _ffmpeg,
        map: TimeMap(layers: layers, start: start, end: end),
        layers: layers,
        sources: const {},
        position: Duration.zero,
        rate: 1,
        volume: 0,
        adjust: adjust,
      );
    }

    Future<void> expectImage(int expected) async {
      if (preview.image.value == null) {
        final first = Completer<void>();
        void ready() {
          if (!first.isCompleted && preview.image.value != null) {
            first.complete();
          }
        }

        preview.image.addListener(ready);
        await first.future.timeout(const Duration(seconds: 5));
        preview.image.removeListener(ready);
      }
      final frame = preview.image.value!;
      final bytes = (await frame.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      var number = 0;
      for (var bit = 0; bit < 8; bit++) {
        if (bytes.getUint8(4 * (48 * 160 + 10 + 20 * bit) + 1) > 128) {
          number |= 1 << bit;
        }
      }
      expect(number, expected);
    }

    preview.prepare(video: source, ffmpeg: _ffmpeg, position: start);
    show(TimeKind.reverse);
    preview.toggle();
    expect(preview.playing, isFalse);
    for (var i = 0; i <= 30; i++) {
      preview.seek(Duration(milliseconds: i * 50));
    }
    await expectImage(44);
    expect(preview.layers.single.text, 'Title');
    expect(await preview.screenshot(), isNotEmpty);
    preview.hide();
    expect(preview.image.value, isNull);
    show(TimeKind.slowMotion);
    preview.toggle();
    preview.seek(const Duration(seconds: 2));
    await expectImage(60);
    show(TimeKind.speedUp, adjust: true);
    expect(preview.position, const Duration(milliseconds: 500));
    expect(preview.playing, isFalse);
    expect(preview.layers.single.end, const Duration(seconds: 1));
    preview.hide();
    show(TimeKind.boomerang);
    preview.seek(const Duration(seconds: 2));
    await preview.clear();
    expect(preview.active, isFalse);
    expect(preview.image.value, isNull);
    expect(errors, 0);
  });

  test(
    'seeking into a variable-rate gap holds its actual preceding frame',
    () async {
      final file = '${work.path}/variable.mp4';
      await _generate([
        '-i',
        source.path,
        '-vf',
        "select='not(between(n,40,54))'",
        '-fps_mode',
        'vfr',
        '-c:v',
        'libx264',
        '-preset',
        'ultrafast',
        '-g',
        '30',
        file,
      ]);
      final decoder = open(await engine.probe(file));
      await _verifyFrame(decoder, 1);
      // Scrub across an intentional half-second hold after a distant read.
      for (final ms in [1550, 1640, 1720, 1510, 1420]) {
        await _verifyFrame(
          decoder,
          decoder.format.index(Duration(milliseconds: ms)),
          expected: 39,
          reverse: ms < 1550,
        );
      }
    },
  );

  for (final rotation in [90, 180, 270]) {
    test(
      'honors a $rotation degree display matrix and returns opaque BGRA',
      () async {
        final file = '${work.path}/rotation-$rotation.mp4';
        await _generate([
          '-display_rotation:v:0',
          '$rotation',
          '-i',
          source.path,
          '-c',
          'copy',
          file,
        ]);
        final video = await engine.probe(file);
        expect(video.rotation, rotation);
        final decoder = open(video);
        expect(decoder.format.width, rotation == 180 ? 160 : 96);
        expect(decoder.format.height, rotation == 180 ? 96 : 160);
        await _verifyFrame(decoder, 137, rotation: rotation);
      },
    );
  }

  test(
    'closing during startup settles pending reads and releases the worker',
    () async {
      final decoder = open(source);
      decoder.warm(const Duration(seconds: 1));
      final read = expectLater(
        decoder.frame(31, reverse: true),
        throwsStateError,
      );
      await decoder.close().timeout(const Duration(seconds: 5));
      await read;
      await decoder.close();
      await expectLater(decoder.frame(32, reverse: false), throwsStateError);
    },
  );

  test(
    'closing with a pending warm-up allows the file to be removed',
    () async {
      final copy = await File(source.path).copy('${work.path}/closing.mp4');
      final decoder = open(await engine.probe(copy.path));
      await _verifyFrame(decoder, 5);
      decoder.warm(const Duration(seconds: 5));
      await decoder.close().timeout(const Duration(seconds: 5));
      await copy.delete();
      expect(copy.existsSync(), isFalse);
    },
  );
}

Future<void> _verifyFrame(
  FrameDecoder decoder,
  int index, {
  bool reverse = false,
  int rotation = 0,
  int? expected,
}) async {
  final data = await decoder.frame(index, reverse: reverse);
  final pixels = data.materialize().asUint8List();
  final width = decoder.format.width;
  expect(pixels.length, width * decoder.format.height * 4);
  Uint8List pixel(int x, int y) {
    final (col, row) = switch (rotation) {
      90 => (y, 159 - x),
      180 => (159 - x, 95 - y),
      270 => (95 - y, x),
      _ => (x, y),
    };
    final offset = 4 * (row * width + col);
    return Uint8List.sublistView(pixels, offset, offset + 4);
  }

  final red = pixel(8, 8);
  expect(red[0], lessThan(40));
  expect(red[1], lessThan(40));
  expect(red[2], greaterThan(200));
  expect(red[3], 255);
  var number = 0;
  for (var bit = 0; bit < 8; bit++) {
    if (pixel(10 + bit * 20, 48)[1] > 128) number |= 1 << bit;
  }
  expect(
    number,
    expected ?? index,
    reason: 'Read frame $index with reverse=$reverse',
  );
}
