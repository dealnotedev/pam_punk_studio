import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_frame.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_library.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_pack.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_export.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/time_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/media/video_overlay.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

const _plan = ExportPlan(
  width: 640,
  height: 360,
  frameRate: 30,
  videoBitRate: 800000,
  audioBitRate: 96000,
);
const _start = Duration(seconds: 1);
const _end = Duration(seconds: 3);
const _layer = Caption(
  id: 1,
  text: 'Clip #1',
  start: Duration(milliseconds: 1200),
  end: Duration(milliseconds: 2800),
  color: Color(0xffffffff),
  background: Color(0xffffffff),
  shadow: false,
);

List<VideoOverlay> _overlays(List<Caption> layers, {ExportPlan plan = _plan}) =>
    captionOverlays(layers: layers, start: _start, end: _end, plan: plan);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font =
        'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-BoldItalic.ttf';
    await (FontLoader(
      Themes.fontFamily,
    )..addFont(rootBundle.load(font))).load();
  });

  test(
    'still text reuses one frame and ignores blank or out-of-trim layers',
    () async {
      final layer = _overlays([
        _layer,
        _layer.copyWith(text: '   '),
        _layer.copyWith(opacity: 0),
        _layer.copyWith(start: Duration.zero, end: _start),
        _layer.copyWith(start: _end, end: const Duration(seconds: 4)),
      ]).single;
      expect((layer.first, layer.end), (6, 54));
      expect(layer.frames, [6]);
      expect(layer.left.isEven && layer.top.isEven, isTrue);
      final png = await layer.render(layer.frames).single;
      final codec = await instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect(image.width.isEven && image.width < _plan.width, isTrue);
      expect(image.height.isEven && image.height < _plan.height, isTrue);
      image.dispose();
      codec.dispose();
    },
  );

  test('a cut through the entrance keeps the original animation phase', () {
    final layer = _overlays([
      _layer.copyWith(
        start: const Duration(milliseconds: 800),
        entrance: CaptionMotion.pop,
        exit: CaptionMotion.slide,
      ),
    ]).single;
    expect(layer.frames, [0, 1, 2, 3, for (var i = 45; i < 54; i++) i]);
  });

  test('fractional frame boundaries round trip and keep the end exclusive', () {
    const fps = 60000 / 1001;
    Duration tick(int i) =>
        _start + Duration(microseconds: (i * 1000000 / fps).round());
    final layer = _overlays(
      [_layer.copyWith(start: tick(20), end: tick(21))],
      plan: const ExportPlan(
        width: 640,
        height: 360,
        frameRate: fps,
        videoBitRate: 800000,
        audioBitRate: 0,
      ),
    ).single;
    expect((layer.first, layer.end), (20, 21));
  });

  test('a brief fade renders a visible pose on or between samples', () async {
    const plan = ExportPlan(
      width: 640,
      height: 360,
      frameRate: 60,
      videoBitRate: 800000,
      audioBitRate: 0,
    );
    final brief = _layer.copyWith(
      start: _start + const Duration(microseconds: 8333),
      end: _start + const Duration(microseconds: 16667),
      entrance: CaptionMotion.fade,
      exit: CaptionMotion.fade,
    );
    final layers = _overlays([
      brief.copyWith(start: _start),
      brief,
    ], plan: plan);
    expect(layers.map((l) => (l.first, l.end)), [(0, 1), (1, 2)]);
    for (final layer in layers) {
      final png = await layer.render(layer.frames).single;
      final codec = await instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      final pixels = await image.toByteData();
      final center = (image.height ~/ 2) * image.width + image.width ~/ 2;
      expect(pixels!.getUint32(4 * center), 0xffffffff);
      image.dispose();
      codec.dispose();
    }
  });

  test(
    'brief stickers stay in the trim and sample a valid animation phase',
    () {
      final source = stickerPack.firstWhere((s) => s.id == 'pam');
      final last = Caption(
        id: 2,
        text: source.label,
        stickerId: source.id,
        start: _end - const Duration(milliseconds: 3),
        end: _end + const Duration(milliseconds: 50),
      );
      final layer = captionOverlays(
        layers: [
          last,
          last.copyWith(start: _end),
          last.copyWith(opacity: 0),
        ],
        start: _start,
        end: _end,
        plan: _plan,
        stickers: {source.id: source},
      ).single;
      expect((layer.first, layer.end), (59, 60));
      expect(
        layer.loopFrame!(59),
        source.frameAt(const Duration(microseconds: 1500)),
      );
    },
  );

  test(
    'a frozen sticker exports frame zero even inside a trimmed loop',
    () async {
      final source = stickerPack.firstWhere((s) => s.id == 'pam');
      const moving = Caption(
        id: 1,
        stickerId: 'pam',
        text: 'Pam',
        start: Duration(milliseconds: 500),
        end: _end,
      );
      final frozen = moving.copyWith(id: 2, animateSticker: false);
      final overlays = captionOverlays(
        layers: [
          moving,
          frozen,
          frozen.copyWith(id: 3, exit: CaptionMotion.fade),
        ],
        stickers: {source.id: source},
        start: _start,
        end: _end,
        plan: _plan,
      );
      final loop = overlays[0];
      final still = overlays[1];
      final fading = overlays[2];
      expect(loop.loopFrame!(0), 6);
      expect(loop.loopFrame!(15), 0);
      expect(still.loopFrame, isNull);
      expect(still.frames, [0]);
      final first = await loop.render([15]).single;
      final wink = await loop.render([0]).single;
      expect(wink, isNot(first));
      expect(await still.render(still.frames).single, first);
      expect(fading.loopFrame, isNull);
      expect(fading.frames.length, greaterThan(1));
      expect(await fading.render([59]).single, isNot(first));
    },
  );

  test('only disjoint visible layers sharing an output sample conflict', () {
    List<VisualFrameAdjustment> adjustments(List<Caption> layers) =>
        visualFrameAdjustments(
          layers: layers,
          start: _start,
          end: _end,
          plan: _plan,
        );
    bool conflict(List<Caption> layers) =>
        adjustments(layers).any((change) => change.conflict);
    final label = _layer.copyWith(
      start: _start,
      end: _start + const Duration(milliseconds: 2),
    );
    final effect = label.copyWith(
      id: 2,
      effect: EffectKind.negative,
      start: label.end,
      end: _start + const Duration(milliseconds: 6),
    );
    expect(adjustments([label, effect]), [
      (
        start: Duration.zero,
        end: const Duration(microseconds: 33333),
        conflict: true,
      ),
    ]);
    expect(adjustments([effect.copyWith(bypassed: true)]), isEmpty);
    expect(conflict([label, effect]), isTrue);
    expect(conflict([label, effect.copyWith(start: _start)]), isFalse);
    expect(conflict([label.copyWith(opacity: 0), effect]), isFalse);
    expect(conflict([label, effect.copyWith(bypassed: true)]), isFalse);
    expect(conflict([label, effect.copyWith(intensity: 0)]), isFalse);
    expect(
      conflict([label, effect.copyWith(start: Duration.zero, end: _start)]),
      isFalse,
    );
    expect(
      conflict([
        label,
        effect.copyWith(
          start: _start + const Duration(milliseconds: 23),
          end: _start + const Duration(milliseconds: 24),
        ),
      ]),
      isFalse,
    );
  });

  test('color conversion depends on transfer and gamut, not bit depth', () {
    VideoInfo video({String? transfer, String? primaries, String? matrix}) =>
        VideoInfo(
          path: 'source',
          duration: _end,
          hasAudio: false,
          pixelFormat: 'yuv420p10le',
          colorTransfer: transfer,
          colorPrimaries: primaries,
          colorSpace: matrix,
        );
    expect(video().requiresColorConversion, isFalse);
    expect(
      video(transfer: 'bt709', primaries: 'bt709').requiresColorConversion,
      isFalse,
    );
    expect(video(transfer: 'smpte2084').requiresColorConversion, isTrue);
    expect(video(transfer: 'arib-std-b67').requiresColorConversion, isTrue);
    expect(
      video(transfer: 'bt709', primaries: 'bt2020').requiresColorConversion,
      isTrue,
    );
    expect(video(matrix: 'bt2020nc').requiresColorConversion, isTrue);
    expect(video(primaries: 'smpte432').requiresColorConversion, isTrue);
  });

  test('unsupported compositions fail before creating a workspace', () async {
    final dir = await Directory.systemTemp.createTemp('color-guard-');
    addTearDown(() => dir.delete(recursive: true));
    final engine = VideoEngine.withTools(
      ffmpeg: 'unused',
      ffprobe: 'unused',
      hardware: HardwareSupport.none,
    );
    const video = VideoInfo(
      path: 'source',
      duration: _end,
      hasAudio: false,
      colorTransfer: 'smpte2084',
    );
    for (final useEffect in [false, true]) {
      final task = engine.encode(
        video: video,
        start: _start,
        end: _end,
        outputPath: '${dir.path}/new/result.mp4',
        plan: _plan,
        overlays: useEffect ? [] : _overlays([_layer]),
        timing: useEffect
            ? TimePlan([
                const TimePass(
                  from: Duration.zero,
                  to: _start,
                  start: Duration.zero,
                  end: _start,
                ),
              ])
            : null,
        effects: useEffect
            ? EffectFrame.track([
                _layer.copyWith(
                  effect: EffectKind.negative,
                  start: Duration.zero,
                  end: _start,
                ),
              ], 1)
            : null,
      );
      await expectLater(
        task.result,
        throwsA(VideoFailure.unsupportedColorComposition),
      );
      expect(dir.listSync(), isEmpty);
    }
  });

  test(
    'copying an offset crop uses the preview origin at source resolution',
    () async {
      final recorder = PictureRecorder();
      Canvas(recorder)
        ..drawColor(const Color(0xff000000), BlendMode.src)
        ..drawRect(
          const Rect.fromLTWH(332, 4, 198, 352),
          Paint()..color = const Color(0xff00ff00),
        );
      final picture = recorder.endRecording();
      final image = await picture.toImage(640, 360);
      final png = (await image.toByteData(format: ImageByteFormat.png))!.buffer
          .asUint8List();
      image.dispose();
      picture.dispose();
      final bytes = await captionedFrame(
        frame: png,
        layers: const [],
        position: Duration.zero,
        canvasSize: const Size(360, 640),
        crop: VideoCrop.vertical.positioned(.75, 1),
      );
      final codec = await instantiateImageCodec(bytes);
      final output = (await codec.getNextFrame()).image;
      expect((output.width, output.height), (198, 352));
      final rgba = (await output.toByteData())!;
      expect(rgba.getUint32(0), 0x00ff00ff);
      expect(rgba.getUint32(rgba.lengthInBytes - 4), 0x00ff00ff);
      output.dispose();
      codec.dispose();
    },
  );

  test(
    'the copied frame uses the cropped canvas and paints in layer order',
    () async {
      final recorder = PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff000000), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(640, 360);
      final png = (await image.toByteData(format: ImageByteFormat.png))!.buffer
          .asUint8List();
      image.dispose();
      picture.dispose();
      final bytes = await captionedFrame(
        frame: png,
        layers: [
          _layer,
          _layer.copyWith(
            id: 2,
            color: const Color(0xffff0000),
            background: const Color(0xffff0000),
          ),
        ],
        position: const Duration(seconds: 2),
        canvasSize: const Size(360, 640),
        crop: VideoCrop.vertical,
      );
      final codec = await instantiateImageCodec(bytes);
      final output = (await codec.getNextFrame()).image;
      expect((output.width, output.height), (198, 352));
      final rgba = await output.toByteData();
      expect(rgba!.getUint32(4 * (176 * 198 + 99)), 0xff0000ff);
      output.dispose();
      codec.dispose();
    },
  );

  test(
    'hidden text and stickers stay out of exports and copied frames',
    () async {
      final hidden = _layer.copyWith(id: 2, bypassed: true);
      expect(_overlays([hidden]), isEmpty);
      expect(_overlays([_layer, hidden]), hasLength(1));
      expect(
        visualFrameAdjustments(
          layers: [hidden],
          start: _start,
          end: _end,
          plan: _plan,
        ),
        isEmpty,
      );
      final recorder = PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff000000), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(640, 360);
      final png = (await image.toByteData(format: ImageByteFormat.png))!.buffer
          .asUint8List();
      image.dispose();
      picture.dispose();
      final bytes = await captionedFrame(
        frame: png,
        layers: [
          hidden.copyWith(
            color: const Color(0xffff0000),
            background: const Color(0xffff0000),
          ),
        ],
        position: const Duration(seconds: 2),
        canvasSize: const Size(360, 640),
        crop: VideoCrop.vertical,
      );
      final codec = await instantiateImageCodec(bytes);
      final output = (await codec.getNextFrame()).image;
      final rgba = await output.toByteData();
      expect(rgba!.getUint32(4 * (176 * 198 + 99)), 0x000000ff);
      output.dispose();
      codec.dispose();
    },
  );

  test(
    'cancelling during rasterization removes temporary layer files',
    () async {
      final dir = await Directory.systemTemp.createTemp('cancel-text-');
      addTearDown(() => dir.delete(recursive: true));
      final engine = VideoEngine.withTools(
        ffmpeg: 'unused',
        ffprobe: 'unused',
        hardware: HardwareSupport.none,
      );
      late EncodeTask task;
      task = engine.encode(
        video: const VideoInfo(path: 'source', duration: _end, hasAudio: false),
        start: _start,
        end: _end,
        plan: _plan,
        outputPath: '${dir.path}/out.mp4',
        overlays: [
          VideoOverlay(
            left: 0,
            top: 0,
            first: 0,
            end: 10,
            stillStart: 0,
            stillEnd: 10,
            render: (frames) async* {
              task.cancel();
              yield Uint8List(1);
            },
          ),
        ],
      );
      await expectLater(task.result, throwsA(isA<EncodeCancelled>()));
      expect(dir.listSync(), isEmpty);
    },
  );

  test(
    'two animated loops reuse their 12 frames at fractional output rates',
    () async {
      final dir = await Directory.systemTemp.createTemp('sticker loop ');
      addTearDown(() => dir.delete(recursive: true));
      final source = stickerPack.firstWhere((s) => s.id == 'pam');
      const plan = ExportPlan(
        width: 640,
        height: 360,
        frameRate: 30000 / 1001,
        videoBitRate: 800000,
        audioBitRate: 0,
      );
      final layers = captionOverlays(
        layers: [
          Caption(
            id: 1,
            text: source.label,
            stickerId: source.id,
            start: _start,
            end: _end,
            width: .3,
          ),
        ],
        stickers: {source.id: source},
        start: _start,
        end: _end,
        plan: plan,
      );
      final args = await VideoOverlay.prepare(
        layers: layers,
        work: dir,
        baseFilter: 'null',
        rate: plan.frameRateArgument,
        frameRate: plan.frameRate,
        checkCancelled: () {},
      );
      expect(args, contains('concat'));
      final files = dir.listSync().whereType<File>();
      expect(files.where((f) => f.path.endsWith('.png')), hasLength(12));
      final lines = await files
          .singleWhere((f) => f.path.endsWith('.ffconcat'))
          .readAsLines();
      final names = lines.where((l) => l.startsWith('file ')).toList();
      expect(names, hasLength(24));
      expect(names.take(12), names.skip(12));
      final timestamps = lines
          .where((l) => l.startsWith('duration '))
          .map((l) => int.parse(l.substring(9, l.length - 2)));
      expect(timestamps.take(12).reduce((a, b) => a + b), 1001000);
    },
  );

  // Opt in after building the Windows runtime. A full ffmpeg on PATH creates
  // the fixture and reads pixels back. Only the app runtime encodes the MP4.
  if (const bool.fromEnvironment('PAM_TEST_CAPTION_EXPORT')) {
    test(
      '10-bit sources preserve plain export and guard unsupported compositions',
      _verifyColor,
    );
    test(
      'all profiles retain the chosen edge after SAR and rotation',
      _verifyCrop,
    );
    for (final vertical in [false, true]) {
      test(
        'Windows runtime composites PNG streams, vertical=$vertical',
        () => _exerciseRuntime(vertical),
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }
  if (const bool.fromEnvironment('PAM_TEST_EFFECT_EXPORT')) {
    test(
      'phone export composites effects, animated stickers and text',
      () => _exerciseRuntime(true, effects: true, phone: true),
      timeout: const Timeout(Duration(minutes: 2)),
    );
    for (final vertical in [false, true]) {
      test(
        'source effects precede animated stickers and text, vertical=$vertical',
        () => _exerciseRuntime(vertical, effects: true),
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }
}

Future<void> _verifyColor() async {
  final dir = await Directory.systemTemp.createTemp('video color ');
  addTearDown(() => dir.delete(recursive: true));
  final bin = Directory('build/windows/x64/ffmpeg-runtime/runtime/bin')
      .absolute
      .path;
  final engine = VideoEngine.withTools(
    ffmpeg: '$bin/ffmpeg.exe',
    ffprobe: '$bin/ffprobe.exe',
    hardware: HardwareSupport.none,
  );
  for (final (transfer, primaries, matrix, supported) in [
    ('smpte2084', 'bt2020', 'bt2020nc', false),
    ('arib-std-b67', 'bt2020', 'bt2020nc', false),
    ('bt709', 'bt709', 'bt709', true),
  ]) {
    final source = '${dir.path}/$transfer.mp4';
    final fixture = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=black:s=320x180:r=60:d=0.2,format=yuv420p10le',
      '-color_primaries',
      primaries,
      '-color_trc',
      transfer,
      '-colorspace',
      matrix,
      '-color_range',
      'tv',
      '-c:v',
      'libx264',
      source,
    ]);
    expect(fixture.exitCode, 0, reason: fixture.stderr.toString());
    final video = await engine.probe(source);
    expect(video.pixelFormat, 'yuv420p10le');
    expect(video.colorPrimaries, primaries);
    expect(video.colorTransfer, transfer);
    expect(video.colorSpace, matrix);
    expect(video.colorRange, 'tv');
    final plan = VideoEngine.planExport(video, video.duration)!;
    expect(plan.frameRate, 60);
    final brief = _layer.copyWith(
      start: const Duration(microseconds: 8333),
      end: const Duration(microseconds: 16667),
    );
    final output = '${dir.path}/$transfer-result.mp4';
    Future<File> encode(bool decorate) => engine
        .encode(
          video: video,
          start: Duration.zero,
          end: video.duration,
          outputPath: output,
          plan: plan,
          overlays: decorate
              ? captionOverlays(
                  layers: [brief],
                  start: Duration.zero,
                  end: video.duration,
                  plan: plan,
                )
              : const [],
          effects: EffectFrame.track([
            _layer.copyWith(
              effect: EffectKind.negative,
              start: decorate
                  ? const Duration(milliseconds: 199)
                  : video.duration,
              end: _end,
            ),
          ], plan.width / plan.height),
        )
        .result;
    if (!supported) {
      await expectLater(
        encode(true),
        throwsA(VideoFailure.unsupportedColorComposition),
      );
      expect(File(output).existsSync(), isFalse);
      // The only effect is entirely outside the trim in this case.
      expect(await (await encode(false)).length(), greaterThan(0));
      continue;
    }
    await encode(true);
    final pixels = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-i',
      output,
      '-vf',
      'extractplanes=y',
      '-f',
      'rawvideo',
      '-',
    ], stdoutEncoding: null);
    expect(pixels.exitCode, 0, reason: pixels.stderr.toString());
    final raw = pixels.stdout as List<int>;
    final stride = plan.width * plan.height;
    expect(raw.length, stride * 12);
    for (var frame = 0; frame < 12; frame++) {
      final center = raw[frame * stride + stride ~/ 2 + plan.width ~/ 2];
      expect(
        center,
        frame == 1 || frame == 11 ? greaterThan(215) : lessThan(30),
        reason: 'luma at frame $frame',
      );
    }
  }
}

Future<void> _verifyCrop() async {
  final dir = await Directory.systemTemp.createTemp('video crop ');
  addTearDown(() => dir.delete(recursive: true));
  final bin = Directory('build/windows/x64/ffmpeg-runtime/runtime/bin')
      .absolute
      .path;
  final engine = VideoEngine.withTools(
    ffmpeg: '$bin/ffmpeg.exe',
    ffprobe: '$bin/ffprobe.exe',
    hardware: HardwareSupport.none,
  );
  final source = '${dir.path}/source.mp4';
  final rotated = '${dir.path}/rotated.mp4';
  // Only the rightmost 200 display pixels are white, with black stripes
  // above and below. An off-center rounding margin exposes a stripe.
  // After rotation the white band is at the top of the frame.
  final fixture = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=black:s=720x360:r=30:d=0.3,drawbox=x=570:y=4:w=150:h=352:c=white:t=fill,setsar=4/3',
    '-c:v',
    'libx264',
    source,
  ]);
  expect(fixture.exitCode, 0, reason: fixture.stderr.toString());
  final rotation = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-display_rotation',
    '90',
    '-i',
    source,
    '-c',
    'copy',
    rotated,
  ]);
  expect(rotation.exitCode, 0, reason: rotation.stderr.toString());
  for (final (path, crop, luma) in [
    (source, VideoCrop.vertical.positioned(1, 1), 235),
    (rotated, VideoCrop.wide.positioned(0, 0), 235),
    (rotated, VideoCrop.wide, 16),
  ]) {
    final video = await engine.probe(path);
    expect(
      video.frameSize,
      path == source ? (width: 960, height: 360) : (width: 360, height: 960),
    );
    for (final plan in [
      VideoEngine.planExport(video, video.duration, crop: crop)!,
      VideoEngine.planPhoneExport(video, video.duration, crop: crop)!,
      VideoEngine.planTikTokExport(
        video: video,
        duration: video.duration,
        crop: crop,
      )!,
    ]) {
      final output = '$path-${plan.destination.name}-$luma.mp4';
      await engine
          .encode(
            video: video,
            start: Duration.zero,
            end: video.duration,
            outputPath: output,
            plan: plan,
          )
          .result;
      final info = await engine.probe(output);
      expect(info.frameSize, (width: plan.width, height: plan.height));
      final pixels = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-i',
        output,
        '-frames:v',
        '1',
        '-vf',
        'extractplanes=y',
        '-f',
        'rawvideo',
        '-',
      ], stdoutEncoding: null);
      expect(pixels.exitCode, 0, reason: pixels.stderr.toString());
      final raw = pixels.stdout as List<int>;
      expect(raw.length, plan.width * plan.height);
      for (final index in [
        0,
        raw.length ~/ 2 + plan.width ~/ 2,
        raw.length - 1,
      ]) {
        expect(raw[index], closeTo(luma, 10), reason: '$output pixel $index');
      }
    }
  }
}

Future<void> _exerciseRuntime(
  bool vertical, {
  bool effects = false,
  bool phone = false,
}) async {
  final dir = await Directory.systemTemp.createTemp('text export ');
  addTearDown(() => dir.delete(recursive: true));
  final source = '${dir.path}/source.mp4';
  final output = '${dir.path}/result.mp4';
  final fixture = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=black:s=640x360:r=30:d=4',
    '-f',
    'lavfi',
    '-i',
    'sine=duration=4',
    '-c:v',
    'libx264',
    '-c:a',
    'aac',
    source,
  ]);
  expect(fixture.exitCode, 0, reason: fixture.stderr.toString());
  final bin = Directory('build/windows/x64/ffmpeg-runtime/runtime/bin')
      .absolute
      .path;
  final engine = VideoEngine.withTools(
    ffmpeg: '$bin/ffmpeg.exe',
    ffprobe: '$bin/ffprobe.exe',
    hardware: vertical ? null : HardwareSupport.none,
  );
  final video = await engine.probe(source);
  final encoder = vertical
      ? (await engine.hardware).encoder ?? HevcEncoder.x265
      : HevcEncoder.x265;
  final plan = vertical
      ? (phone ? ExportPlan.forPhone : ExportPlan.forTikTok)(
          duration: _end - _start,
          frameSize: video.frameSize,
          frameRate: 30000 / 1001,
          hasAudio: true,
          crop: VideoCrop.vertical,
          encoder: encoder,
        )!
      : _plan;
  // A real two-frame GIF with unequal delays. The cut starts in the red
  // frame, then the sticker loops between white (100 ms) and red (200 ms).
  final library = StickerLibrary(
    directory: Directory('${dir.path}/images'),
    builtIns: [],
  );
  addTearDown(library.dispose);
  final gif = await File('${dir.path}/test.gif').writeAsBytes([
    ...'GIF89a'.codeUnits,
    1,
    0,
    1,
    0,
    0x80,
    0,
    0,
    255,
    255,
    255,
    255,
    0,
    0,
    0x21,
    0xff,
    11,
    ...'NETSCAPE2.0'.codeUnits,
    3,
    1,
    0,
    0,
    0,
    for (var i = 0; i < 2; i++) ...[
      0x21,
      0xf9,
      4,
      0,
      10 + i * 10,
      0,
      0,
      0,
      0x2c,
      0,
      0,
      0,
      0,
      1,
      0,
      1,
      0,
      0,
      2,
      2,
      0x44 | (i << 3),
      1,
      0,
    ],
    0x3b,
  ]);
  final imported = await library.importFile(gif);
  expect(imported.period, const Duration(milliseconds: 300));
  final layers = captionOverlays(
    start: _start,
    end: _end,
    stickers: library.sources,
    layers: [
      Caption(
        id: 3,
        text: imported.label,
        stickerId: imported.id,
        width: .18,
        y: .24,
        start: const Duration(milliseconds: 850),
        end: const Duration(milliseconds: 2550),
      ),
      _layer.copyWith(entrance: CaptionMotion.fade, exit: CaptionMotion.fade),
      _layer.copyWith(
        id: 2,
        y: .75,
        start: const Duration(milliseconds: 2100),
        end: const Duration(milliseconds: 2400),
      ),
    ],
    plan: plan,
  );
  final passes = <int>{};
  final encoders = <HevcEncoder?>{};
  final task = engine.encode(
    video: video,
    start: _start,
    end: _end,
    outputPath: output,
    plan: plan,
    effects: effects
        ? EffectFrame.track([
            const Caption(
              id: 4,
              text: 'Negative',
              effect: EffectKind.negative,
              start: Duration(milliseconds: 2100),
              end: Duration(milliseconds: 2400),
            ),
          ], plan.width / plan.height)
        : null,
    overlays: layers,
    onProgress: (p) {
      passes.add(p.pass);
      encoders.add(p.plan?.encoder);
    },
  );
  try {
    await task.result;
  } on VideoEncodingFailure catch (error) {
    fail(error.diagnostics);
  }
  final info = await engine.probe(output);
  expect(info.hasAudio, isTrue);
  expect(info.duration.inMilliseconds, closeTo(2000, 35));
  expect(info.frameSize, (width: plan.width, height: plan.height));
  expect(encoders, {encoder});
  if (!vertical) expect(passes, {1, 2});
  final pixels = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-i',
    output,
    '-vf',
    'extractplanes=y',
    '-f',
    'rawvideo',
    '-',
  ], stdoutEncoding: null);
  expect(pixels.exitCode, 0, reason: pixels.stderr.toString());
  final raw = pixels.stdout as List<int>;
  final stride = plan.width * plan.height;
  expect(raw.length, stride * 60);
  int at(int i, [double y = .5]) =>
      raw[i * stride +
          plan.width * (y * plan.height).round() +
          plan.width ~/ 2];
  for (var i = 0; i < 60; i++) {
    final t = (i * 1000000 / plan.frameRate).round();
    expect(
      at(i, .1),
      closeTo(effects && i >= 33 && i < 42 ? 235 : 16, 12),
      reason: 'Background at frame $i',
    );
    final expected = t >= 1550000
        ? 16
        : ((t + 150000) % 300000 < 100000 ? 235 : 81);
    expect(at(i, .24), closeTo(expected, 12), reason: 'GIF at frame $i');
  }
  expect(at(6), lessThan(30));
  expect(at(9), inInclusiveRange(100, 180));
  expect(at(15), greaterThan(215));
  expect(at(44), greaterThan(215));
  expect(at(51), inInclusiveRange(100, 180));
  expect(at(54), lessThan(30));
  expect(at(32, .75), lessThan(30));
  expect(at(33, .75), greaterThan(215));
  expect(at(41, .75), greaterThan(215));
  expect(at(42, .75), lessThan(30));
  expect(
    dir.listSync().whereType<Directory>().map(
      (d) => d.uri.pathSegments.reversed.elementAt(1),
    ),
    ['images'],
  );
}
