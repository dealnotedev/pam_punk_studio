// Offline demo fixture shared by the interactive editor and the export test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pam_punk_studio/src/export/encoding_plan.dart';

import 'flutter/art.dart';
import 'fun/preset.dart';
import 'fun/scene.dart' as source;
import 'timeline/scene.dart';

const _compact = 'build/windows/x64/runner/Release/ffmpeg/bin/ffmpeg.exe';
const _w = 720;
const _h = 1280;
const _tile = 624;

final _grid = FrameGrid('30');
const originalLayers = [
  Layer(
    'plan/caption',
    Kind.text,
    'I HAVE A PLAN',
    150000,
    2050000,
    .50,
    .145,
    .88,
    5,
    -.055,
  ),
  Layer(
    'plan/pop',
    Kind.sticker,
    'sticker.png',
    1400000,
    2600000,
    .71,
    .315,
    .43,
    1,
    .12,
  ),
];
// This fixture uses the generator's limited-range BT.601 planes. Production
// must decode the clip using its actual color metadata and display geometry.
Future<ui.Image> readFrame(RandomAccessFile file, int n) {
  const size = source.width * source.height;
  const stride = size * 3 ~/ 2;
  file.setPositionSync(n * stride);
  final yuv = file.readSync(stride);
  final rgba = Uint8List(size * 4);
  for (var i = 0; i < size; i++) {
    final p =
        (i ~/ (2 * source.width)) * (source.width ~/ 2) +
        (i % source.width) ~/ 2;
    final y = 298 * (yuv[i] - 16) + 128;
    final u = yuv[size + p] - 128;
    final v = yuv[size + size ~/ 4 + p] - 128;
    rgba[4 * i] = ((y + 409 * v) >> 8).clamp(0, 255);
    rgba[4 * i + 1] = ((y - 100 * u - 208 * v) >> 8).clamp(0, 255);
    rgba[4 * i + 2] = ((y + 516 * u) >> 8).clamp(0, 255);
    rgba[4 * i + 3] = 255;
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    source.width,
    source.height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}

const _raw = [
  '-f',
  'rawvideo',
  '-pixel_format',
  'rgba',
  '-framerate',
  '30',
  '-video_size',
];

class Take {
  Take(this.root, this.cue, List<Layer> layers) {
    final durationUs = _grid.ptsUs(cue.outputFrames);
    final plan = ExportPlan.forTikTok(
      duration: Duration(microseconds: durationUs),
      frameSize: (width: _w, height: _h),
      frameRate: 30,
      hasAudio: true,
      crop: TikTokCrop.vertical,
    )!;
    final scene = Scene(0, durationUs, plan.crop, layers);
    sampler = Sampler(
      Scene.load(scene.save()),
      CanvasBox.fit(plan, _w * 1.0, _h * 1.0),
      _grid,
    );
    for (final item in sampler.scene.layers) {
      art[item.id] = item.kind == Kind.text
          ? Caption(label: item.content)
          : Sticker();
    }
  }
  final String root;
  final Cue cue;
  late final Sampler sampler;
  final art = <String, Art>{};
  void dispose() {
    for (final a in art.values) {
      a.dispose();
    }
  }

  void prepare() {
    Directory(root).createSync(recursive: true);
    File('$root/layers.json').writeAsStringSync(sampler.scene.save());
    source.writeScene(File('$root/scene.yuv'));
    source.writeWav(
      File('$root/mix.wav'),
      cue.mix(
        source.tone(source.frames * source.stride, hit: false),
        source.tone(source.rate ~/ 3, hit: true),
      ),
    );
  }

  void paint(ui.Canvas c, int n, ui.Image? base) {
    if (base != null) {
      // Match the centered YUV crop. Source dimensions change in steps of
      // four, so each side grows by an even number of display pixels.
      double extent(int side) =>
          side + 4.0 * (side * (cue.zoom(n) - 1) / 4).round();
      c.drawImageRect(
        base,
        ui.Rect.fromLTWH(0, 0, base.width.toDouble(), base.height.toDouble()),
        ui.Rect.fromCenter(
          center: const ui.Offset(_w / 2, _h / 2),
          width: extent(_w),
          height: extent(_h),
        ),
        ui.Paint()..filterQuality = ui.FilterQuality.none,
      );
    }
    // The hold freezes the source, while the overlays use composition time.
    for (final d in sampler.frame(n)) {
      final a = art[d.layer.id]!;
      c.save();
      c.translate(d.x, d.y);
      c.rotate(d.angle);
      c.scale(d.width / a.size.width);
      c.translate(-a.size.width / 2, -a.size.height / 2);
      a.paint(c);
      c.restore();
    }
  }

  Future<Uint8List> _render(int n, RandomAccessFile? file) async {
    final base = file == null
        ? null
        : await readFrame(file, cue.sourceFrame(n));
    final recorder = ui.PictureRecorder();
    paint(ui.Canvas(recorder), n, base);
    base?.dispose();
    final p = recorder.endRecording();
    final image = await p.toImage(_w, file == null ? _tile : _h);
    final bytes = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    image.dispose();
    p.dispose();
    return bytes!.buffer.asUint8List();
  }

  // The fixed tile only covers the two default layers. The interactive
  // prototype always uses the full-frame path for freely dragged objects.
  Future<int> encode({
    bool tile = false,
    Map<int, Uint8List>? references,
    Set<int> picks = const {},
    String binary = _compact,
  }) async {
    final name = tile ? 'tile' : 'canvas';
    final input = File('$root/scene.yuv');

    final timer = Stopwatch()..start();
    final process = await Process.start(tile ? 'ffmpeg' : binary, [
      '-hide_banner',
      '-v',
      'error',
      '-y',
      if (tile) ...[
        '-f',
        'rawvideo',
        '-pixel_format',
        'yuv420p',
        '-video_size',
        '360x640',
        '-framerate',
        '30',
        '-i',
        input.path,
      ],
      ..._raw,
      '${_w}x${tile ? _tile : _h}',
      '-i',
      'pipe:0',
      '-i',
      '$root/mix.wav',
      if (tile) ...[
        '-filter_complex',
        '[0:v]scale=$_w:$_h:flags=neighbor,${cue.filterFor(_w, _h)}[base];'
            '[1:v]format=yuva420p[art];[base][art]overlay=shortest=1:alpha=straight[v]',
        '-map',
        '[v]',
        '-map',
        '2:a:0',
      ],
      '-pix_fmt',
      'yuv420p',
      '-c:v',
      'libx265',
      '-preset',
      'veryfast',
      '-x265-params',
      'log-level=error:pools=6',
      '-crf',
      '15',
      '-tag:v',
      'hvc1',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-movflags',
      '+faststart',
      '$root/$name.mp4',
    ]);
    final file = tile ? null : input.openSync();
    final errors = process.stderr.transform(utf8.decoder).join();
    final stdout = process.stdout.drain<void>();
    try {
      for (var i = 0; i < cue.outputFrames; i++) {
        final frame = await _render(i, file);
        if (!tile && picks.contains(i)) references?[i] = frame;
        process.stdin.add(frame);
        await process.stdin.flush();
      }
    } finally {
      file?.closeSync();
      try {
        await process.stdin.close();
      } finally {
        await stdout;
        if (await process.exitCode != 0) throw StateError(await errors);
        await errors;
      }
    }
    return timer.elapsedMilliseconds;
  }
}
