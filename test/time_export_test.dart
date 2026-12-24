import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_frame.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_track.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/frame_interpolation.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/speed_curve.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'source_frame.dart';

// The bundled encoder only needs its own runtime. An independent, full
// FFmpeg installation generates the source and decodes the exported MP4.
const _encoder = String.fromEnvironment(
  'SOUND_TEST_FFMPEG',
  defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
);
const _generator = String.fromEnvironment(
  'SOUND_TEST_GENERATOR',
  defaultValue: 'ffmpeg',
);

String _probe(String ffmpeg) => ffmpeg.replaceFirst(
  RegExp(r'ffmpeg(?=(\.exe)?$)', caseSensitive: false),
  'ffprobe',
);

Duration _ms(int n) => Duration(milliseconds: n);

Caption _edit(TimeEdit edit, {int from = 1000, int to = 1800}) => Caption(
  id: from,
  text: edit.kind.label,
  start: _ms(from),
  end: _ms(to),
  timing: edit,
);

List<int> _range(int from, int to) => [for (var i = from; i < to; i++) i];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('pitch correction stays within the overlapping tempo range', () {
    for (final rate in [.125, .4, .5, 1.0, 1.5, 2.0, 3.25, 8.0]) {
      final filters = TimeFilters.tempoFilters(rate);
      var actual = 1.0;
      for (final filter in filters) {
        final stage = double.parse(filter.split('=').last);
        expect(stage, inInclusiveRange(.5, 2.0));
        actual *= stage;
      }
      expect(actual, closeTo(rate, 1e-9));
    }
  });
  test(
    'adjacent speed edits preserve pitch, silence and exact length',
    () async {
      const fast = TimeEdit(kind: TimeKind.speedUp, speed: 8);
      const slow = TimeEdit(kind: TimeKind.slowMotion, speed: .125);
      final map = TimeMap(
        layers: [
          _edit(fast, from: 0, to: 1600),
          _edit(slow, from: 1600, to: 1700),
          _edit(slow, from: 1700, to: 1800),
          _edit(slow, from: 1800, to: 2000),
        ],
        start: Duration.zero,
        end: _ms(1820),
        sourceFrame: testSourceFrame,
      );
      final work = await Directory.systemTemp.createTemp('pitch export ');
      addTearDown(() => work.delete(recursive: true));
      final source = File('${work.path}/tone.pcm');
      final tone = _stereoTone(milliseconds: 1820)
        ..fillRange(1740 * 96, 1800 * 96, 0);
      await source.writeAsBytes(Uint8List.sublistView(tone));
      final pcm = Int16List.sublistView(
        await _run(_encoder, [
          '-f',
          's16le',
          '-ar',
          '48000',
          '-ac',
          '2',
          '-i',
          source.path,
          '-filter_complex',
          TimeFilters(map.plan!).audio,
          '-f',
          's16le',
          '-',
        ]),
      );
      // 200 ms at 8x, two 800 ms passes, and 160 ms from the last 20 ms.
      expect(pcm, hasLength(1960 * 96));
      for (final ms in [50, 400, 700, 1050, 1850]) {
        _checkTone(pcm, ms, 1200, 6000 / 32768);
        _checkTone(pcm, ms, 1600, 6000 / 32768, channel: 1);
      }
      // Lookahead keeps a sustained note audible right to the cut, but
      // cannot reintroduce earlier sound when the last samples are silent.
      expect(pcm.sublist(980 * 96, 1000 * 96), contains(greaterThan(5000)));
      expect(pcm.sublist(1700 * 96, 1800 * 96), everyElement(0));
    },
    skip: !File(_encoder).existsSync(),
  );
  const testRife = bool.fromEnvironment('PAM_TEST_RIFE');
  for (final (name, mode) in const [
    ('RIFE Balanced', FrameInterpolation.rifeBalanced),
    ('RIFE Max Quality', FrameInterpolation.rifeMaxQuality),
  ]) {
    test(
      '$name generates motion at 0.25x and 0.125x and preserves timing',
      () => _verifyInterpolation(mode),
      skip: !testRife,
      timeout: const Timeout(Duration(minutes: 2)),
    );
    test(
      '$name follows both ends of a Slow Motion curve from 120 to 30 fps',
      () => _verifyCurvedInterpolation(mode),
      skip: !testRife,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
  test(
    'RIFE keeps static background brightness at a fractional frame rate',
    _verifyRifeBackground,
    skip: !testRife,
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'RIFE moves a colored patch at each timestep on a padded portrait frame',
    _verifyRifePortrait,
    skip: !testRife,
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'RIFE Max Quality averages both directions at the same instant',
    _verifyRifeDirections,
    skip: !testRife,
    timeout: const Timeout(Duration(minutes: 2)),
  );
  group(
    'Time export',
    _cases,
    skip: !const bool.fromEnvironment('PAM_TEST_TIME_EXPORT'),
  );
}

Future<String> _renderLosslessRife(
  String fixture, {
  required int inputFrames,
  required int outputFrames,
  String preset = 'balanced',
}) async {
  final work = await Directory.systemTemp.createTemp('rife color ');
  addTearDown(() => work.delete(recursive: true));
  final source = '${work.path}/source.mp4';
  final output = '${work.path}/slow.mp4';
  await _run(_generator, [
    '-f',
    'lavfi',
    '-i',
    fixture,
    '-colorspace',
    'bt709',
    '-c:v',
    'libx264',
    '-crf',
    '0',
    source,
  ]);
  await _run(_encoder, [
    '-i',
    source,
    '-vf',
    'pamrife=input_frames=$inputFrames:output_frames=$outputFrames:fps=60000/1001:preset=$preset',
    '-c:v',
    'libx265',
    '-x265-params',
    'lossless=1',
    output,
  ]);
  await _verifyStreams(output, outputFrames, audio: false, fps: 60000 / 1001);
  return output;
}

Future<void> _verifyRifeBackground() async {
  // A moving patch forces inference. Use unaligned dimensions to exercise
  // RGB row strides and model padding. The right half should stay constant.
  final output = await _renderLosslessRife(
    'nullsrc=size=318x178:rate=30:duration=0.2,'
    "geq=lum='if(between(X,12+8*N,67+8*N)*between(Y,54,125),224,110)'"
    // Tag the generated samples before encoding to avoid a matrix conversion.
    ':cb=118:cr=136,setparams=colorspace=bt709',
    inputFrames: 6,
    outputFrames: 23,
  );
  final pixels = await _run(_generator, [
    '-i',
    output,
    '-vf',
    'crop=64:2:180:88,extractplanes=y',
    '-fps_mode',
    'passthrough',
    '-f',
    'rawvideo',
    '-',
  ]);
  expect(pixels, hasLength(23 * 128));
  for (var i = 0; i < 23; i++) {
    final row = Uint8List.sublistView(pixels, i * 128, (i + 1) * 128);
    final mean = row.reduce((a, b) => a + b) / row.length;
    expect(mean, closeTo(110, .5), reason: 'Output frame $i');
  }
}

Future<void> _verifyRifePortrait() async {
  // Each dimension is two pixels past a multiple of 64. An orange patch
  // moves down 16 pixels per source frame against a blue background.
  const width = 194, height = 322;
  const patch = 'between(X/SW,102,173)*between(Y/SH,202+16*N,265+16*N)';
  final output = await _renderLosslessRife(
    'nullsrc=size=${width}x$height:rate=30:duration=0.1,'
    "geq=lum='if($patch,165,73)':cb='if($patch,78,174)':cr='if($patch,166,110)'",
    inputFrames: 3,
    outputFrames: 12,
    preset: 'max_quality',
  );
  final pixels = await _run(_generator, [
    '-i',
    output,
    '-fps_mode',
    'passthrough',
    '-pix_fmt',
    'yuv420p',
    '-f',
    'rawvideo',
    '-',
  ]);
  const luma = width * height;
  const frameSize = luma * 3 ~/ 2;
  expect(pixels, hasLength(12 * frameSize));
  for (var i = 0; i < 12; i++) {
    final start = i * frameSize;
    // The quarter and three-quarter positions distinguish a reversed pair
    // or a stale timestep from a correctly interpolated midpoint.
    final top = 202 + 4 * math.min(i, 8);
    var y = 0;
    while (y < height && pixels[start + y * width + 138] < 120) {
      y++;
    }
    expect(y, closeTo(top, 2), reason: 'Top edge at frame $i');

    // Inspect both chroma planes inside the patch and near the padded corner.
    for (final (x, row, cb, cr) in [
      (138, top + 32, 78, 166),
      (186, 314, 174, 110),
    ]) {
      final u = start + luma + (row ~/ 2) * (width ~/ 2) + x ~/ 2;
      final v = u + luma ~/ 4;
      expect(pixels[u], closeTo(cb, 8), reason: 'Cb at ($x, $row) in frame $i');
      expect(pixels[v], closeTo(cr, 8), reason: 'Cr at ($x, $row) in frame $i');
    }
  }
}

Future<void> _verifyRifeDirections() async {
  // A -> B -> A exposes both single-pass predictions in one render.
  // At 4x the corresponding samples are 1 and 7, 2 and 6, 3 and 5.
  const width = 192, height = 128, size = width * height;
  Future<Uint8List> render(String preset) async {
    final output = await _renderLosslessRife(
      'nullsrc=size=${width}x$height:rate=30:duration=0.1,'
      "geq=lum='if(between(X,48+20*eq(N,1),107+20*eq(N,1))*between(Y,31,96),"
      "200,64+mod(X+Y,48))':cb=128:cr=128",
      inputFrames: 3,
      outputFrames: 12,
      preset: preset,
    );
    return _run(_generator, [
      '-i',
      output,
      '-vf',
      'extractplanes=y',
      '-fps_mode',
      'passthrough',
      '-f',
      'rawvideo',
      '-',
    ]);
  }

  final single = await render('balanced');
  final both = await render('max_quality');
  expect(single, hasLength(12 * size));
  expect(both, hasLength(single.length));
  var asymmetric = 0;
  for (var frame = 1; frame <= 3; frame++) {
    var maxError = 0;
    for (var i = 0; i < size; i++) {
      final a = frame * size + i;
      final b = (8 - frame) * size + i;
      final mean = (single[a] + single[b] + 1) ~/ 2;
      if ((single[a] - single[b]).abs() > 6) asymmetric++;
      maxError = math.max(maxError, (both[a] - mean).abs());
      maxError = math.max(maxError, (both[b] - mean).abs());
    }
    // RIFE averages in RGB before swscale rounds the result to 8-bit luma.
    expect(maxError, lessThanOrEqualTo(2), reason: 'Frame $frame');
  }
  expect(asymmetric, greaterThan(0), reason: 'The two predictions must differ');
}

Future<void> _verifyCurvedInterpolation(FrameInterpolation mode) async {
  final work = await Directory.systemTemp.createTemp('rife curve ');
  addTearDown(() => work.delete(recursive: true));
  final source = '${work.path}/source.mp4';
  final output = '${work.path}/slow.mp4';
  await _run(_generator, [
    '-f',
    'lavfi',
    '-i',
    'nullsrc=size=320x180:rate=120:duration=0.25,'
        "geq=lum='if(between(X,12+8*N,67+8*N)*between(Y,54,125),224,32)':cb=128:cr=128",
    '-c:v',
    'libx264',
    '-crf',
    '0',
    source,
  ]);
  const edit = TimeEdit(
    kind: TimeKind.slowMotion,
    speed: .125,
    slowCurve: SlowMotionCurve.easeInOut,
  );
  final plan = TimeMap(
    layers: [_edit(edit, from: 0, to: 250)],
    start: Duration.zero,
    end: _ms(250),
    sourceFrame: framePeriod(120),
  ).plan!;
  // The transitions skip input frames, while the middle needs generated
  // pictures. The entire pass has fewer output frames than source frames.
  const count = 22;
  final graph = TimeFilters(
    plan,
    interpolation: mode,
  ).video('30', 30, pixels: 320 * 180, sourceFps: 120);
  await _run(_encoder, [
    '-i',
    source,
    '-vf',
    graph,
    '-c:v',
    'libx265',
    '-x265-params',
    'lossless=1',
    output,
  ]);
  await _verifyStreams(output, count, audio: false);
  final rows = await _frameRows(output);
  for (var i = 0; i < count; i++) {
    final row = Uint8List.sublistView(rows, i * 640, i * 640 + 320);
    final at = edit.sourceFraction(i / count) * 30;
    expect(
      row.indexWhere((p) => p > 128),
      closeTo(12 + 8 * at, 2),
      reason: 'Output frame $i at source position $at',
    );
  }
}

Future<void> _verifyInterpolation(FrameInterpolation mode) async {
  final work = await Directory.systemTemp.createTemp('${mode.name} export ');
  addTearDown(() => work.delete(recursive: true));
  final source = '${work.path}/source.mp4';
  final output = '${work.path}/slow.mp4';
  // Move a rectangle by eight pixels per frame. Invert the whole image
  // on frame 12 to simulate a hard cut during the second slow segment.
  await _run(_generator, [
    '-f',
    'lavfi',
    '-i',
    'nullsrc=size=320x180:rate=30:duration=1,'
        "geq=lum='if(between(X,12+8*N,67+8*N)*between(Y,54,125),"
        "if(lt(N,12),224,32),if(lt(N,12),32,224))':cb=128:cr=128",
    '-f',
    'lavfi',
    '-i',
    "aevalsrc='0.16*sin(2*PI*800*t)|0.13*sin(2*PI*400*t)':s=48000:d=1",
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-crf',
    '0',
    '-c:a',
    'aac',
    source,
  ]);
  final engine = VideoEngine.withTools(
    ffmpeg: File(_encoder).absolute.path,
    ffprobe: File(_probe(_encoder)).absolute.path,
    hardware: HardwareSupport.none,
  );
  final input = await engine.probe(source);
  final map = TimeMap(
    layers: [
      _edit(
        const TimeEdit(kind: TimeKind.slowMotion, speed: .25),
        from: 100,
        to: 300,
      ),
      _edit(
        const TimeEdit(kind: TimeKind.slowMotion, speed: .125),
        from: 300,
        to: 500,
      ),
    ],
    start: Duration.zero,
    end: _ms(1000),
    sourceFrame: testSourceFrame,
  );
  final task = engine.encode(
    video: input,
    start: map.start,
    end: map.end,
    outputPath: output,
    timing: map.plan,
    interpolation: mode,
    plan: ExportPlan.forClip(
      duration: map.duration,
      frameSize: input.frameSize,
      frameRate: input.averageFrameRate,
      hasAudio: true,
    )!,
  );
  try {
    await task.result;
  } on VideoEncodingFailure catch (e) {
    fail(e.diagnostics);
  }
  // Three normal frames, six at 4x length, six at 8x and fifteen normal.
  await _verifyStreams(output, 90, audio: true);
  final pcm = Int16List.sublistView(
    await _run(_generator, ['-i', output, '-map', '0:a:0', '-f', 's16le', '-']),
  );
  _checkTone(pcm, 400, 800, .16);
  _checkTone(pcm, 1400, 800, .16);
  _checkTone(pcm, 2700, 800, .16);
  final rows = await _frameRows(output);
  expect(rows, hasLength(90 * 640));
  void check(int frame, double at, {double tolerance = 1}) {
    final row = Uint8List.sublistView(rows, frame * 640, frame * 640 + 320);
    expect(
      row.first,
      closeTo(at < 12 ? 32 : 224, 12),
      reason: 'Background at frame $frame',
    );
    final x = row.indexWhere((p) => at < 12 ? p > 128 : p < 128);
    expect(x, closeTo(12 + 8 * at, tolerance), reason: 'Output frame $frame');
  }

  var frame = 0;
  for (var i = 0; i < 30; i++) {
    check(frame, i.toDouble());
    frame += i < 3 || i >= 15 ? 1 : (i < 9 ? 4 : 8);
  }
  // At both midpoints the edge must travel four pixels. Repeating either
  // source picture or blending their edges would leave it at an endpoint.
  check(5, 3.5, tolerance: 2);
  check(31, 9.5, tolerance: 2);
  // Each pass holds its own final picture until the next pass begins.
  for (var i = 24; i < 27; i++) {
    check(i, 8);
  }
  for (var i = 68; i < 75; i++) {
    check(i, 14);
  }
  // Both presets must hold the earlier picture at a hard cut.
  for (var i = 44; i < 51; i++) {
    check(i, 11);
  }
}

void _cases() {
  late Directory work;
  late VideoEngine engine;
  late VideoInfo source, silent, delayed;
  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('time export ');
    await _generate(work);
    engine = VideoEngine.withTools(
      ffmpeg: File(_encoder).absolute.path,
      ffprobe: File(_probe(_encoder)).absolute.path,
      hardware: HardwareSupport.none,
    );
    source = await engine.probe('${work.path}/source.mp4');
    silent = await engine.probe('${work.path}/silent.mp4');
    final delayedPath = '${work.path}/delayed.mp4';
    await _run(_generator, [
      '-itsoffset',
      '0.2',
      '-i',
      silent.path,
      '-i',
      source.path,
      '-map',
      '0:v',
      '-map',
      '1:a',
      '-c',
      'copy',
      delayedPath,
    ]);
    delayed = await engine.probe(delayedPath);
    expect(source.hasAudio, isTrue);
    expect(silent.hasAudio, isFalse);
  });
  tearDownAll(() => work.delete(recursive: true));

  // Frames 18..65 survive the trim. Most edits only touch frames 30..53.
  // Build the expected sequence without using the time map.
  void verify(
    String name,
    List<Caption> edits,
    List<int> middle, {
    bool bed = true,
    bool mix = false,
    bool phone = false,
    bool fullTrim = false,
    List<(int, int)> tones = const [],
  }) {
    test(name, () async {
      final input = bed ? source : silent;
      final output = '${work.path}/$name.mp4';
      final expected = [
        if (!fullTrim) ..._range(18, 30),
        ...middle,
        if (!fullTrim) ..._range(54, 66),
      ];
      final start = _ms(600), end = _ms(2200);
      final map = TimeMap(
        layers: edits,
        start: start,
        end: end,
        sourceFrame: testSourceFrame,
      );
      expect(map.duration, _ms(expected.length * 1000 ~/ 30));
      final clock = PlaybackClock(map, 30);
      expect(
        List.generate(expected.length, (i) => clock.sample(i).index),
        expected,
        reason: 'The live player must request the same source sequence as the export.',
      );
      final plan = (phone ? ExportPlan.forPhone : ExportPlan.forClip)(
        duration: map.duration,
        frameSize: input.frameSize,
        frameRate: input.averageFrameRate,
        hasAudio: bed || mix,
      )!;
      final task = engine.encode(
        video: input,
        start: start,
        end: end,
        outputPath: output,
        plan: plan,
        timing: map.plan,
        audio: mix ? _mix() : null,
      );
      try {
        await task.result;
      } on VideoEncodingFailure catch (e) {
        fail(e.diagnostics);
      }
      await _verifyStreams(output, expected.length, audio: bed || mix);
      final ramp = edits.first.timing!.kind == TimeKind.speedRamp;
      await _verifyFrames(output, expected, ramp: ramp);
      if (!bed && !mix) return;
      final pcm = Int16List.sublistView(
        await _run(_generator, [
          '-i',
          output,
          '-map',
          '0:a:0',
          '-f',
          's16le',
          '-',
        ]),
      );
      final count = expected.length * 1600;
      expect(pcm.length ~/ 2, inInclusiveRange(count, count + 1023));
      if (bed) {
        if (!fullTrim) {
          _checkTone(pcm, 150, 300, .16);
          _checkTone(pcm, map.duration.inMilliseconds - 200, 500, .16);
        }
        if (ramp) {
          // The two 100 ms windows have mean speeds .625 and 1.3125.
          expect(_cycles(pcm, 450), closeTo(300 * .625 * .1, 2));
          expect(_cycles(pcm, 1000), closeTo(500 * 1.3125 * .1, 2));
        }
        for (final (ms, hz) in tones) {
          if (hz == 0) {
            final samples = pcm.sublist(ms * 96, (ms + 100) * 96);
            expect(
              samples,
              everyElement(inInclusiveRange(-300, 300)),
              reason: 'Expected silence at $ms ms',
            );
          } else {
            _checkTone(pcm, ms, hz, .16);
          }
        }
      }
      if (mix) {
        // The cue starts beyond the original trim length. It should sound
        // once, unchanged, on the output clock, including the ducking.
        _checkTone(pcm, 550, 1200, 0);
        _checkTone(pcm, 1350, 1200, 0);
        _checkTone(pcm, 2150, 1200, 6000 / 32768);
        _checkTone(pcm, 2150, 1600, 6000 / 32768, channel: 1);
        _checkTone(pcm, 2150, 300, bed ? .08 : 0);
        _checkTone(pcm, 2500, 1200, 0);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  final forward = _range(30, 54);
  final backward = forward.reversed.toList();
  verify(
    'Reverse',
    [_edit(const TimeEdit(kind: TimeKind.reverse))],
    backward,
    tones: [(550, 500), (950, 300)],
  );
  verify(
    'Reverse clipped to the entire trim',
    [_edit(const TimeEdit(kind: TimeKind.reverse), from: 200, to: 2400)],
    _range(18, 66).reversed.toList(),
    tones: [(150, 500), (1350, 300)],
    fullTrim: true,
  );
  verify(
    'Boomerang with a stereo cue',
    [_edit(const TimeEdit(kind: TimeKind.boomerang))],
    [...forward, ...backward, ...forward],
    tones: [(550, 300), (1350, 500), (1750, 300), (2500, 500)],
    mix: true,
  );
  verify(
    'Replay',
    [_edit(const TimeEdit(kind: TimeKind.replay))],
    [...forward, ...forward],
    tones: [(950, 500), (1350, 300), (1750, 500)],
  );
  verify(
    'Stutter with muted source audio',
    [
      _edit(
        const TimeEdit(kind: TimeKind.stutter, repeats: 4, muteAudio: true),
        to: 1200,
      ),
    ],
    [for (var i = 0; i < 4; i++) ..._range(30, 36), ..._range(36, 54)],
    tones: [(450, 0), (1050, 0), (1250, 300)],
  );
  verify(
    'Freeze replaces the selected range',
    [_edit(TimeEdit(kind: TimeKind.freezeFrame, hold: _ms(600)))],
    List.filled(18, 30),
    tones: [(550, 0), (850, 0)],
  );
  verify(
    'Pause inserts a silent hold and resumes on the same frame',
    [_edit(TimeEdit(kind: TimeKind.pause, hold: _ms(600)))],
    [...List.filled(18, 30), ...forward],
    tones: [(450, 0), (850, 0), (1050, 300), (1250, 300), (1450, 500)],
  );
  verify(
    'Slow Motion starts 200 ms after Pause with no skipped footage',
    [
      _edit(TimeEdit(kind: TimeKind.pause, hold: _ms(600))),
      _edit(TimeEdit.defaults(TimeKind.slowMotion), from: 1200),
    ],
    [
      ...List.filled(18, 30),
      ..._range(30, 36),
      for (final frame in _range(36, 54)) ...[frame, frame],
    ],
    tones: [(850, 0), (1050, 300), (1350, 300), (1800, 500)],
  );
  for (final preserve in [true, false]) {
    final pitch = preserve ? 'preserves pitch' : 'changes pitch';
    verify(
      'Slow motion $pitch',
      [
        _edit(
          TimeEdit.defaults(TimeKind.slowMotion)
              .copyWith(preservePitch: preserve),
        ),
      ],
      [for (var i = 0; i < 48; i++) 30 + i ~/ 2],
      tones: preserve ? [(550, 300), (1450, 500)] : [(550, 150), (1450, 250)],
    );
    verify(
      'Speed up $pitch',
      [
        _edit(
          TimeEdit.defaults(TimeKind.speedUp).copyWith(preservePitch: preserve),
        ),
      ],
      [for (var i = 0; i < 12; i++) 30 + 2 * i],
      tones: preserve ? [(450, 300), (650, 500)] : [(450, 600), (650, 1000)],
    );
  }
  for (final phone in [false, true]) {
    verify(
      phone ? 'Phone export with linear speed ramp' : 'Linear speed ramp',
      [
        _edit(
          const TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 1.5),
        ),
      ],
      // Integral of the instantaneous speed .5 + t / 24, in frame units.
      [for (var i = 0; i < 24; i++) 30 + (.5 * i + i * i / 48).floor()],
      phone: phone,
    );
  }
  verify(
    'Adjacent slow and reverse edits on silent input',
    [
      _edit(const TimeEdit(kind: TimeKind.slowMotion, speed: .5), to: 1400),
      _edit(const TimeEdit(kind: TimeKind.reverse), from: 1400),
    ],
    [for (var i = 0; i < 24; i++) 30 + i ~/ 2, ..._range(42, 54).reversed],
    bed: false,
  );
  verify(
    'Cue on silent input',
    [_edit(const TimeEdit(kind: TimeKind.boomerang))],
    [...forward, ...backward, ...forward],
    bed: false,
    mix: true,
  );

  test(
    'a visual effect and sound can start and end inside one pause',
    () async {
      final layers = [
        _edit(TimeEdit.defaults(TimeKind.pause), to: 1001),
        Caption(
          id: 2,
          text: 'Negative',
          effect: EffectKind.negative,
          start: _ms(1200),
          end: _ms(1400),
          outputTime: true,
        ),
        Caption(
          id: 3,
          text: 'Tone',
          soundId: 'tone',
          soundDuration: _ms(300),
          start: _ms(1500),
          end: _ms(1800),
          outputTime: true,
        ),
      ];
      final map = TimeMap(
        layers: layers,
        start: _ms(600),
        end: _ms(2200),
        sourceFrame: testSourceFrame,
      );
      final projected = map.project(layers);
      final output = '${work.path}/layers-in-pause.mp4';
      final plan = ExportPlan.forClip(
        duration: map.duration,
        frameSize: source.frameSize,
        frameRate: source.averageFrameRate,
        hasAudio: true,
      )!;
      final tone = SoundSource(
        id: 'tone',
        label: 'Tone',
        category: 'Test',
        samples: _stereoTone(),
      );
      await engine
          .encode(
            video: source,
            start: map.start,
            end: map.end,
            outputPath: output,
            plan: plan,
            timing: map.plan,
            effects: EffectFrame.track(projected, plan.width / plan.height),
            audio: soundTrack(projected, {'tone': tone}),
          )
          .result;
      await _verifyStreams(output, 78, audio: true);
      await _verifyFrames(output, [
        ..._range(18, 30),
        ...List.filled(6, 30),
        ...List.filled(6, 225),
        ...List.filled(18, 30),
        ..._range(30, 66),
      ], ramp: false);
      final pcm = Int16List.sublistView(
        await _run(_generator, [
          '-i',
          output,
          '-map',
          '0:a:0',
          '-f',
          's16le',
          '-',
        ]),
      );
      _checkTone(pcm, 650, 1200, 0);
      _checkTone(pcm, 950, 1200, 6000 / 32768);
      _checkTone(pcm, 1250, 1200, 0);
      _checkTone(pcm, 1450, 300, .16);
    },
  );

  test('full length sound across Pause and Slow Motion', () async {
    final pause = _edit(TimeEdit(kind: TimeKind.pause, hold: _ms(2360)));
    final slow = _edit(TimeEdit.defaults(TimeKind.slowMotion)).copyWith(
      id: 2,
      start: const Duration(microseconds: 1000001),
      end: const Duration(microseconds: 1620001),
    );
    final map = TimeMap(
      layers: [pause, slow],
      start: Duration.zero,
      end: _ms(3000),
      sourceFrame: testSourceFrame,
    );
    final tone = SoundSource(
      id: 'tone',
      label: 'Tone',
      category: 'Test',
      samples: _stereoTone(milliseconds: 3200),
    );
    final range = map.insertionRange(_ms(1790), tone.duration);
    final cue = Caption(
      id: 3,
      text: tone.label,
      soundId: tone.id,
      soundDuration: tone.duration,
      start: range.start,
      end: range.end,
      outputTime: true,
    );
    final plan = ExportPlan.forClip(
      duration: map.duration,
      frameSize: source.frameSize,
      frameRate: source.averageFrameRate,
      hasAudio: true,
    )!;
    final output = '${work.path}/across-pause.mp4';
    await engine
        .encode(
          video: source,
          start: map.start,
          end: map.end,
          outputPath: output,
          plan: plan,
          timing: map.plan,
          audio: soundTrack(map.project([cue]), {tone.id: tone}),
        )
        .result;
    final pcm = Int16List.sublistView(
      await _run(_generator, [
        '-i',
        output,
        '-map',
        '0:a:0',
        '-f',
        's16le',
        '-',
      ]),
    );
    _checkTone(pcm, 1650, 1200, 0);
    for (final ms in [1850, 3300, 3500, 4550, 4850]) {
      _checkTone(pcm, ms, 1200, 6000 / 32768);
      _checkTone(pcm, ms, 1600, 6000 / 32768, channel: 1);
    }
    _checkTone(pcm, 5030, 1200, 0);
  });

  Future<void> verifyTiming(
    VideoInfo input,
    List<Caption> edits,
    List<int> expected, {
    required double fps,
    int endMs = 1000,
    bool checkDisk = false,
    String name = 'export',
    bool chosenRate = false,
  }) async {
    final map = TimeMap(
      layers: edits,
      start: Duration.zero,
      end: _ms(endMs),
      sourceFrame: testSourceFrame,
    );
    final output = '${input.path}-$endMs-$name.mp4';
    // The app halves only rates above 60 fps. A chosen rate takes the same
    // filter path at any ratio.
    final plan = chosenRate
        ? ExportPlan(
            width: input.frameSize!.width,
            height: input.frameSize!.height,
            frameRate: fps,
            videoBitRate: 4000000,
            audioBitRate: 0,
            crf: 18,
          )
        : ExportPlan.forClip(
            duration: map.duration,
            frameSize: input.frameSize,
            frameRate: input.averageFrameRate,
            hasAudio: input.hasAudio,
          )!;
    expect(plan.frameRate, fps);
    await engine
        .encode(
          video: input,
          start: map.start,
          end: map.end,
          outputPath: output,
          plan: plan,
          timing: map.plan,
        )
        .result;
    await _verifyStreams(
      output,
      expected.length,
      audio: input.hasAudio,
      fps: fps,
    );
    await _verifyFrames(output, expected, ramp: false);
    if (checkDisk) {
      final graph = TimeFilters(map.plan!).video(
        plan.frameRateArgument,
        fps,
        sourceFps: input.averageFrameRate,
        pixels: 3840 * 2160,
      );
      await _verifyGraph(work, graph, expected, input: input);
    }
  }

  test(
    'time edits between frames keep the footage around them on its frames',
    () async {
      Caption at(TimeKind kind, int microseconds) {
        final start = Duration(microseconds: microseconds);
        return Caption(
          id: 1,
          text: kind.label,
          start: start,
          end: start + kind.duration,
          timing: TimeEdit.defaults(kind),
        );
      }

      // Frame 30 is on screen from 1.000 s to 1.033 s. Footage before and
      // after each edit plays on time, up to the recording's last frame.
      for (final (name, edit, expected) in [
        (
          'pause-1001',
          at(TimeKind.pause, 1001000),
          [..._range(0, 30), ...List.filled(31, 30), ..._range(31, 90)],
        ),
        (
          'freeze-1007',
          at(TimeKind.freezeFrame, 1007300),
          [..._range(0, 31), ...List.filled(30, 30), ..._range(46, 90)],
        ),
        (
          'reverse-1007',
          at(TimeKind.reverse, 1007300),
          [..._range(0, 31), ..._range(30, 66).reversed, ..._range(67, 90)],
        ),
      ]) {
        final clock = PlaybackClock(
          TimeMap(
            layers: [edit],
            start: Duration.zero,
            end: _ms(3000),
            sourceFrame: testSourceFrame,
          ),
          30,
        );
        expect(
          [for (var i = 0; i < expected.length; i++) clock.sample(i).index],
          expected,
          reason: name,
        );
        await verifyTiming(
          silent,
          [edit],
          expected,
          fps: 30,
          endMs: 3000,
          name: name,
        );
      }
    },
  );

  test(
    'a Pause holds the last picture of a Reverse ending between frames',
    () async {
      await verifyTiming(
        silent,
        [
          _edit(TimeEdit.defaults(TimeKind.reverse), to: 2010),
          _edit(TimeEdit.defaults(TimeKind.pause), from: 2010, to: 2011),
        ],
        [
          ..._range(0, 30),
          59,
          ..._range(30, 60).reversed,
          ...List.filled(30, 30),
          ..._range(61, 90),
        ],
        fps: 30,
        endMs: 3000,
        name: 'reverse-pause',
      );
    },
  );

  test(
    'a Pause after Reverse uses the preview frame at the recording rate',
    () async {
      // Reverse shows frames 61 to 0 at 120 fps. The export drops every
      // second frame but still holds frame 0, as seen at 516 ms in preview.
      await verifyTiming(
        await _numberedVideo(engine, work, '120'),
        [
          _edit(TimeEdit.defaults(TimeKind.reverse), from: 0, to: 516),
          _edit(TimeEdit.defaults(TimeKind.pause), from: 516, to: 517),
        ],
        [
          for (var i = 61; i >= 1; i -= 2) i,
          ...List.filled(60, 0),
          for (var i = 62; i < 120; i += 2) i,
        ],
        fps: 60,
        name: 'reverse-pause-half-rate',
      );
    },
  );

  test('a half-rate export keeps a Reverse picture across two holds', () async {
    // No 120 fps picture fits between the Pause and Freeze & Skip. Both
    // holds show frame 0 even though the 60 fps Reverse ends on frame 1.
    await verifyTiming(
      await _numberedVideo(engine, work, '120'),
      [
        _edit(TimeEdit.defaults(TimeKind.reverse), from: 0, to: 514),
        _edit(TimeEdit.defaults(TimeKind.pause), from: 514, to: 515),
        _edit(TimeEdit.defaults(TimeKind.freezeFrame), from: 515, to: 600),
      ],
      [
        for (var i = 61; i >= 1; i -= 2) i,
        ...List.filled(120, 0),
        for (var i = 72; i < 120; i += 2) i,
      ],
      fps: 60,
      name: 'reverse-two-holds',
      checkDisk: true,
    );
  });

  // A pause between frames. Each output frame shows the recording frame on
  // screen at its time, so a recording at twice the export rate keeps its
  // even frames before, during and after the hold.
  for (final (source, fps) in [('60', 30.0), ('120', 60.0)]) {
    test(
      'a $source fps recording exported at ${fps.round()} fps keeps its even frames',
      () async {
        final half = (fps / 2).round();
        await verifyTiming(
          await _numberedVideo(engine, work, source),
          [_edit(TimeEdit.defaults(TimeKind.pause), from: 504, to: 505)],
          [
            for (var i = 0; i <= half; i++) 2 * i,
            ...List.filled(fps.round(), 2 * half),
            for (var i = 2 * half + 2; i < 4 * half; i += 2) i,
          ],
          fps: fps,
          name: 'pause',
          chosenRate: source == '60',
        );
      },
    );
  }

  // A Pause between two recording frames at a rate the export halves or
  // reduces by another ratio. The hold freezes the recording frame on
  // screen at its start, an odd one at 120 fps, and every output frame
  // shows the recording frame on screen at its time, as the preview clock
  // at the recording's rate does.
  for (final (source, at, held) in [('120', 510833, 61), ('100', 503000, 50)]) {
    test('a $source fps recording exported at 60 fps shows the frames of '
        'the preview', () async {
      final start = Duration(microseconds: at);
      final edit = Caption(
        id: 1,
        text: TimeKind.pause.label,
        start: start,
        end: start + TimeKind.pause.duration,
        timing: TimeEdit.defaults(TimeKind.pause),
      );
      final map = TimeMap(
        layers: [edit],
        start: Duration.zero,
        end: _ms(1000),
        sourceFrame: testSourceFrame,
      );
      final clock = PlaybackClock(map, double.parse(source));
      final expected = [
        for (
          var k = 0;
          k < (map.duration.inMicroseconds * 60 / 1e6).round();
          k++
        )
          clock.sample(clock.indexAt(frameTime(k, 60))).index,
      ];
      final hold = outputFrame(start, 60);
      expect(expected.sublist(hold, hold + 60), List.filled(60, held));
      await verifyTiming(
        await _numberedVideo(engine, work, source),
        [edit],
        expected,
        fps: 60,
        name: 'pause-$at',
      );
    });
  }

  for (final (source, rate, output, at, hold, frames) in [
    ('60', 60.0, 30.0, 10000, 66667, 4),
    ('120', 120.0, 60.0, 10000, 66667, 8),
    ('128', 128.0, 60.0, 1000, 54688, 7),
    ('240000/1001', 240000 / 1001, 60000 / 1001, 1000, 87588, 21),
    ('240000/1001', 240000 / 1001, 60000 / 1001, 10000, 87588, 21),
  ]) {
    test(
      'a whole-frame Pause at $at us and $source fps keeps preview and export in step',
      () async {
        final start = Duration(microseconds: at);
        final edit = Caption(
          id: 1,
          text: 'Pause',
          start: start,
          end: start + TimeKind.pause.duration,
          timing: TimeEdit(
            kind: TimeKind.pause,
            hold: Duration(microseconds: hold),
          ),
        );
        final map = TimeMap(
          layers: [edit],
          start: Duration.zero,
          end: _ms(1000),
          sourceFrame: framePeriod(rate),
        );
        final clock = PlaybackClock(map, rate);
        final expected = [
          for (
            var k = 0;
            k < (map.duration.inMicroseconds * output / 1e6).round();
            k++
          )
            clock.sample(clock.indexAt(frameTime(k, output))).index,
        ];
        // A whole-frame pause shifts all resumed footage by exactly that
        // many frames, also when the duration rounds up half a microsecond.
        expect(clock.sample(32).index, 32 - frames);
        await verifyTiming(
          await _numberedVideo(engine, work, source),
          [edit],
          expected,
          fps: output,
          name: 'pause-$at-$hold',
          chosenRate: true,
        );
      },
    );
  }

  test('half speed preserves all 120 source frames at 60 fps', () async {
    await verifyTiming(
      await _numberedVideo(engine, work, '120'),
      [
        _edit(
          const TimeEdit(kind: TimeKind.slowMotion, speed: .5),
          from: 0,
          to: 1000,
        ),
      ],
      _range(0, 120),
      fps: 60,
    );
  });

  test('119.88 fps slowed to half speed keeps the exact NTSC rate', () async {
    await verifyTiming(
      await _numberedVideo(engine, work, '120000/1001'),
      [
        _edit(
          const TimeEdit(kind: TimeKind.slowMotion, speed: .5),
          from: 0,
          to: 1001,
        ),
      ],
      _range(0, 120),
      fps: 60000 / 1001,
      endMs: 1001,
    );
  });

  for (final fps in [144, 240]) {
    test(
      '$fps fps boomerang keeps normal sections and reverse in order',
      () async {
        // Each block of five output frames covers 12 or 20 source frames.
        final quarter = fps ~/ 4;
        final offsets = fps == 144 ? [0, 2, 4, 7, 9] : [0, 4, 8, 12, 16];
        final samples = [
          for (var block = 0; block < 6; block++)
            for (final offset in offsets) block * (fps ~/ 12) + offset,
        ];
        final forward = samples.map((i) => quarter + i);
        await verifyTiming(
          await _numberedVideo(engine, work, '$fps'),
          [_edit(const TimeEdit(kind: TimeKind.boomerang), from: 250, to: 750)],
          [
            ...samples.take(15),
            ...forward,
            for (final i in samples) 3 * quarter - 1 - i,
            ...forward,
            for (final i in samples.take(15)) 3 * quarter + i,
          ],
          fps: 60,
          checkDisk: true,
        );
      },
    );
  }

  test('reverse respects video that starts after the audio', () async {
    await verifyTiming(
      delayed,
      [_edit(const TimeEdit(kind: TimeKind.reverse), from: 0, to: 1000)],
      [..._range(0, 24).reversed, ...List.filled(6, 0)],
      fps: 30,
    );
  });

  test('the full recording includes the last delayed picture', () async {
    expect(delayed.duration, _ms(3200));
    await verifyTiming(
      delayed,
      [_edit(const TimeEdit(kind: TimeKind.reverse), from: 0, to: 3200)],
      [..._range(0, 90).reversed, ...List.filled(6, 0)],
      fps: 30,
      endMs: delayed.duration.inMilliseconds,
    );
  });

  test(
    'a brief effect before the first picture appears on the held frame',
    () async {
      final output = '${work.path}/delayed-effect.mp4';
      final end = _ms(1000);
      final plan = ExportPlan.forClip(
        duration: end,
        frameSize: delayed.frameSize,
        frameRate: delayed.averageFrameRate,
        hasAudio: delayed.hasAudio,
      )!;
      await engine
          .encode(
            video: delayed,
            start: Duration.zero,
            end: end,
            outputPath: output,
            plan: plan,
            effects: EffectFrame.track([
              Caption(
                id: 1,
                text: 'Negative',
                effect: EffectKind.negative,
                start: _ms(1),
                end: _ms(6),
              ),
            ], plan.width / plan.height),
          )
          .result;
      // The first six frames hold picture zero. Only the first is inverted.
      await _verifyFrames(output, [
        255,
        ...List.filled(5, 0),
        ..._range(0, 24),
      ], ramp: false);
      await _verifyStreams(output, 30, audio: true);
    },
  );

  test(
    'three-frame software export keeps all presentation timestamps',
    () async {
      final output = '${work.path}/three-frames.mp4';
      const duration = Duration(milliseconds: 100);
      await engine
          .encode(
            video: silent,
            start: Duration.zero,
            end: duration,
            outputPath: output,
            plan: ExportPlan.forClip(
              duration: duration,
              frameSize: silent.frameSize,
              frameRate: silent.averageFrameRate,
              hasAudio: false,
            )!,
          )
          .result;
      await _verifyStreams(output, 3, audio: false);
      await _verifyFrames(output, [0, 1, 2], ramp: false);
    },
  );

  for (final (offset, length, held, count) in [
    (0, 1000, 6, 30),
    (100, 1000, 3, 30),
    (0, 100, 3, 3),
  ]) {
    test(
      'a ${length}ms plain export from ${offset}ms keeps the leading audio',
      () async {
        final output = '${work.path}/delayed-plain-$offset-$length.mp4';
        final start = _ms(offset);
        final duration = _ms(length);
        await engine
            .encode(
              video: delayed,
              start: start,
              end: start + duration,
              outputPath: output,
              plan: ExportPlan.forClip(
                duration: duration,
                frameSize: delayed.frameSize,
                frameRate: delayed.averageFrameRate,
                hasAudio: delayed.hasAudio,
              )!,
            )
            .result;
        await _verifyStreams(output, count, audio: true);
        await _verifyFrames(output, [
          ...List.filled(held, 0),
          ..._range(0, count - held),
        ], ramp: false);
        final pcm = await _run(_generator, [
          '-i',
          output,
          '-map',
          '0:a:0',
          '-f',
          's16le',
          '-',
        ]);
        _checkTone(Int16List.sublistView(pcm), 0, 300, .16);
      },
    );
  }

  for (final kind in [TimeKind.replay, TimeKind.boomerang]) {
    test(
      '${kind.label} rounds every 817 ms pass on the absolute output grid',
      () async {
        final map = TimeMap(
          layers: [_edit(TimeEdit(kind: kind, repeats: 3), from: 0, to: 817)],
          start: Duration.zero,
          end: _ms(817),
          sourceFrame: testSourceFrame,
        );
        // 24.51 frames per pass. Output frame 49 (1.633 s) still belongs
        // to the second pass, like layers on the same frame. Boundaries are
        // 0, 25, 50, 74.
        final expected = [
          ..._range(0, 25),
          if (kind == TimeKind.replay)
            ..._range(0, 25)
          else
            ..._range(0, 25).reversed,
          ..._range(0, 24),
        ];
        for (final pixels in [320 * 180, 3840 * 2160]) {
          final graph = TimeFilters(map.plan!).video('30', 30, pixels: pixels);
          await _verifyGraph(work, graph, expected);
        }
      },
    );

    test(
      '${kind.label} of 803 ms shows the preview frames in memory and on disk',
      () async {
        final map = TimeMap(
          layers: [_edit(TimeEdit(kind: kind, repeats: 3), from: 0, to: 803)],
          start: Duration.zero,
          end: _ms(803),
          sourceFrame: testSourceFrame,
        );
        // 24.09 frames per pass. The plays take 25, 24 and 23 frames, 72 in
        // all, like three plays of the 24 source frames.
        final clock = PlaybackClock(map, 30);
        final expected = [for (var i = 0; i < 72; i++) clock.sample(i).index];
        for (final pixels in [320 * 180, 3840 * 2160]) {
          final graph = TimeFilters(map.plan!).video('30', 30, pixels: pixels);
          await _verifyGraph(work, graph, expected);
        }
      },
    );
  }

  test(
    'disk backed reverse and repeats preserve every pass and clean up',
    () async {
      final edits = [
        _edit(const TimeEdit(kind: TimeKind.reverse), from: 0, to: 800),
        _edit(const TimeEdit(kind: TimeKind.boomerang), from: 800, to: 1600),
        _edit(const TimeEdit(kind: TimeKind.replay), from: 1600, to: 2400),
      ];
      final map = TimeMap(
        layers: edits,
        start: Duration.zero,
        end: _ms(3000),
        sourceFrame: testSourceFrame,
      );
      // Exercise the UHD routing decision with a small grayscale fixture.
      final graph = TimeFilters(map.plan!).video('30', 30, pixels: 3840 * 2160);
      expect('pamloop='.allMatches(graph), hasLength(3));
      await _verifyGraph(work, graph, [
        ..._range(0, 24).reversed,
        ..._range(24, 48),
        ..._range(24, 48).reversed,
        ..._range(24, 48),
        ..._range(48, 72),
        ..._range(48, 90),
      ]);
    },
  );
}

Future<void> _verifyGraph(
  Directory work,
  String graph,
  List<int> expected, {
  VideoInfo? input,
}) async {
  final file = '${work.path}/scratch-test.mp4';
  final job = await Process.run(File(_encoder).absolute.path, [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    '-i',
    input?.path ?? 'silent.mp4',
    '-filter_complex',
    '[0:v]fps=${input?.averageFrameRate ?? 30},$graph[out]',
    '-map',
    '[out]',
    '-c:v',
    'libx265',
    '-preset',
    'ultrafast',
    '-crf',
    '16',
    file,
  ], workingDirectory: work.path);
  expect(job.exitCode, 0, reason: job.stderr.toString());
  expect(work.listSync().where((f) => f.path.endsWith('.yuv')), isEmpty);
  await _verifyFrames(file, expected, ramp: false);
}

Future<Uint8List> _run(String tool, List<String> arguments) async {
  final result = await Process.run(tool, [
    '-v',
    'error',
    ...arguments,
  ], stdoutEncoding: null);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout as Uint8List;
}

Future<VideoInfo> _numberedVideo(
  VideoEngine engine,
  Directory work,
  String fps,
) async {
  final path = '${work.path}/${fps.replaceAll('/', '-')}.mp4';
  if (await File(path).exists()) return engine.probe(path);
  await _run(_generator, [
    '-f',
    'lavfi',
    '-i',
    'nullsrc=size=320x180:rate=$fps:duration=1,'
        "geq=lum='24+190*mod(floor(N/pow(2,floor(X/40))),2)':cb=128:cr=128",
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    path,
  ]);
  return engine.probe(path);
}

Future<void> _generate(Directory work) async {
  // Eight grayscale bars encode the source frame number in binary.
  // Switch tones exactly halfway through the edited section.
  final source = '${work.path}/source.mp4';
  await _run(_generator, [
    '-f',
    'lavfi',
    '-i',
    'nullsrc=size=320x180:rate=30:duration=3,'
        "geq=lum='24+190*mod(floor(N/pow(2,floor(X/40))),2)':cb=128:cr=128",
    '-f',
    'lavfi',
    '-i',
    "aevalsrc='0.16*sin(2*PI*if(lt(t,1.4),300,500)*t)|"
        "0.13*sin(2*PI*if(lt(t,1.4),400,600)*t)':s=48000:d=3",
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-g',
    '30',
    '-c:a',
    'aac',
    '-b:a',
    '192k',
    source,
  ]);
  await _run(_generator, [
    '-i',
    source,
    '-map',
    '0:v:0',
    '-c',
    'copy',
    '${work.path}/silent.mp4',
  ]);
}

Future<void> _verifyStreams(
  String output,
  int count, {
  required bool audio,
  double fps = 30,
}) async {
  final data = await _run(_probe(_generator), [
    '-show_entries',
    'stream=codec_name,start_time,duration,channels,sample_rate:'
        'frame=media_type,best_effort_timestamp_time',
    '-of',
    'json',
    output,
  ]);
  final probe = jsonDecode(utf8.decode(data));
  final streams = probe['streams'] as List;
  expect(streams.map((s) => s['codec_name']), ['hevc', if (audio) 'aac']);
  if (audio) {
    expect(streams[1]['channels'], 2);
    expect(streams[1]['sample_rate'], '48000');
  }
  for (final stream in streams) {
    expect(double.parse(stream['start_time']), closeTo(0, .001));
    expect(double.parse(stream['duration']), closeTo(count / fps, .002));
  }
  final frames = (probe['frames'] as List).where(
    (f) => f['media_type'] == 'video',
  );
  expect(frames, hasLength(count));
  for (final (i, frame) in frames.indexed) {
    expect(
      double.parse(frame['best_effort_timestamp_time']),
      closeTo(i / fps, .00001),
    );
  }
}

Future<Uint8List> _frameRows(String output) => _run(_generator, [
  '-i',
  output,
  '-vf',
  'crop=320:2:0:88,extractplanes=y',
  '-fps_mode',
  'passthrough',
  '-f',
  'rawvideo',
  '-',
]);

Future<void> _verifyFrames(
  String output,
  List<int> expected, {
  required bool ramp,
}) async {
  final rows = await _frameRows(output);
  expect(rows, hasLength(expected.length * 640));
  for (final (i, number) in expected.indexed) {
    var actual = 0;
    for (var bit = 0; bit < 8; bit++) {
      if (rows[i * 640 + bit * 40 + 20] > 128) actual |= 1 << bit;
    }
    final tolerance = ramp && i >= 12 && i < expected.length - 12 ? 1 : 0;
    expect(actual, closeTo(number, tolerance), reason: 'Output frame $i');
  }
}

Int16List _stereoTone({int milliseconds = 300}) {
  final pcm = Int16List(milliseconds * 96);
  for (var i = 0; i < pcm.length ~/ 2; i++) {
    final angle = 2 * math.pi * i / 48000;
    pcm[2 * i] = (6000 * math.sin(1200 * angle)).round();
    pcm[2 * i + 1] = (6000 * math.sin(1600 * angle)).round();
  }
  return pcm;
}

AudioMix _mix() {
  return AudioMix([
    SoundCue(
      samples: _stereoTone(),
      start: _ms(2100),
      end: _ms(2400),
      duck: .5,
    ),
  ]);
}

// A ramp changes pitch continuously, so count positive crossings instead
// of testing a single frequency. Hysteresis avoids counting small AAC noise.
int _cycles(Int16List pcm, int ms) {
  var armed = false, count = 0;
  for (var i = ms * 96; i < (ms + 100) * 96; i += 2) {
    if (pcm[i] < -1000) armed = true;
    if (armed && pcm[i] > 1000) {
      armed = false;
      count++;
    }
  }
  return count;
}

// Measure a single frequency over 100 ms, independent of phase and AAC delay.
void _checkTone(
  Int16List pcm,
  int ms,
  int hz,
  double expected, {
  int channel = 0,
}) {
  double re = 0, im = 0;
  for (var i = 0; i < 4800; i++) {
    final sample = pcm[2 * (ms * 48 + i) + channel] / 32768;
    final phase = 2 * math.pi * i * hz / 48000;
    re += sample * math.cos(phase);
    im += sample * math.sin(phase);
  }
  expect(
    math.sqrt(re * re + im * im) / 2400,
    closeTo(expected, .018),
    reason: '$hz Hz at $ms ms on channel $channel',
  );
}
